require "test_helper"

# Real concurrency needs committed rows and one connection per thread, so this
# class opts out of the per-test transaction and removes what it creates in
# teardown. Every wait is bounded by WAIT_SECONDS and a stuck thread fails the
# test instead of hanging the suite.
class GraphqlComplaintConcurrencyTest < ActionDispatch::IntegrationTest
  self.use_transactional_tests = false

  WAIT_SECONDS = 20
  RESIDENTS = 8

  setup do
    @building = create_building(name: "Concurrency Tower")
    @category = create_category
    @author = create_user(building: @building)
    @residents = Array.new(RESIDENTS) { create_user(building: @building) }
    @tokens = ([ @author ] + @residents).to_h { |user| [ user.id, issue_session(user).last ] }
    @complaint = Complaint.open_for!(author: @author, category: @category, title: "Concurrent leak", description: "Water everywhere")

    # The main thread keeps one connection; each worker thread needs its own.
    @workers = [ ActiveRecord::Base.connection_pool.size - 1, 1 ].max
    # The rejected self-support loads constants before the threads start.
    support_via_graphql(@author)
  end

  teardown do
    user_ids = ([ @author ] + @residents).map(&:id)
    ComplaintSupport.where(complaint_id: @complaint.id).delete_all
    Complaint.where(id: @complaint.id).delete_all
    UsageEvent.where(user_id: user_ids).delete_all
    AuthToken.where(user_id: user_ids).delete_all
    User.where(id: user_ids).delete_all
    @category.delete
    @building.delete
  end

  def support_via_graphql(user, session = self)
    session.post "/graphql", params: { query: GraphqlHelpers::SUPPORT_COMPLAINT_MUTATION,
                                       variables: { complaintId: @complaint.id.to_s } },
                             headers: { "Authorization" => "Bearer #{@tokens[user.id]}" }, as: :json
    JSON.parse(session.response.body)
  end

  # Runs one supportComplaint request per entry of +users+ on at most @workers
  # threads that start together. Returns the parsed responses, or the
  # exception a request raised.
  def run_concurrently(users)
    pending = Thread::Queue.new
    users.each { |user| pending << user }
    results = Thread::Queue.new
    start_gate = Thread::Queue.new

    threads = Array.new([ @workers, users.size ].min) do
      Thread.new do
        session = open_session
        start_gate.pop # blocks until the gate is closed, so requests overlap
        ActiveRecord::Base.connection_pool.with_connection do
          while (user = pending.pop(timeout: 0))
            results << begin
              support_via_graphql(user, session)
            rescue StandardError => e
              e
            end
          end
        end
      end
    end

    start_gate.close
    stuck = threads.reject { |thread| thread.join(WAIT_SECONDS) }
    stuck.each(&:kill)
    flunk "#{stuck.size} thread(s) did not finish within #{WAIT_SECONDS}s" if stuck.any?

    Array.new(results.size) { results.pop }
  end

  def assert_all_succeeded(outcomes)
    outcomes.each do |outcome|
      assert_kind_of Hash, outcome, "request raised #{outcome.inspect}"
      assert_nil outcome["errors"], outcome["errors"].inspect
      # An error page rendered by the app (for example a 422) has no GraphQL
      # envelope, so success is asserted positively.
      assert_kind_of Integer, outcome.dig("data", "supportComplaint", "complaint", "supportsCount"), outcome.inspect
    end
  end

  # Reads bypass the query cache: the test case runs inside an executor that
  # enables it, and the writes under test happen on other threads' connections,
  # which never invalidate this thread's cache.
  def committed_supporter_ids
    ActiveRecord::Base.uncached { ComplaintSupport.where(complaint_id: @complaint.id).pluck(:user_id).sort }
  end

  def assert_consistent(expected_supporters)
    supporter_ids = committed_supporter_ids
    supports_count = ActiveRecord::Base.uncached { Complaint.where(id: @complaint.id).pick(:supports_count) }

    assert_equal expected_supporters.map(&:id).sort, supporter_ids
    assert_equal expected_supporters.size, supports_count
    assert_equal supporter_ids.size, supports_count
  end

  test "distinct residents supporting at the same time are each counted once" do
    outcomes = run_concurrently(@residents)

    assert_equal RESIDENTS, outcomes.size
    assert_all_succeeded outcomes
    assert_consistent(@residents)
  end

  test "one resident retrying many times at the same time is counted once" do
    outcomes = run_concurrently(Array.new(RESIDENTS * 2) { @residents.first })

    assert_equal RESIDENTS * 2, outcomes.size
    assert_all_succeeded outcomes
    assert_consistent([ @residents.first ])
  end

  test "repeated, distinct and rejected supports mixed together stay consistent" do
    supporters = @residents.first(4)
    outcomes = run_concurrently((supporters * 4).shuffle + [ @author ] * 3)

    assert_equal 19, outcomes.size
    successes, rejections = outcomes.partition { |outcome| outcome.is_a?(Hash) && outcome["errors"].nil? }
    assert_equal 16, successes.size
    assert_all_succeeded successes
    rejections.each do |body|
      assert_nil body["data"]
      assert_equal [ "OWN_COMPLAINT" ], error_codes(body)
    end
    assert_consistent(supporters)
  end

  # Repeating a support writes nothing. It can only block if support! itself takes
  # the row lock; a write-time wait (foreign key or counter update) would not
  # make this test pass without the lock.
  test "support! takes the lock on the complaint row before deciding anything" do
    resident = @residents.first
    Complaint.support!(complaint_id: @complaint.id, by: resident)
    holding = Thread::Queue.new
    release = Thread::Queue.new
    holder = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        Complaint.transaction do
          Complaint.lock.find(@complaint.id)
          holding << true
          release.pop(timeout: WAIT_SECONDS)
        end
      end
    end
    assert holding.pop(timeout: WAIT_SECONDS), "the lock holder did not start"

    supporter = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        Complaint.support!(complaint_id: @complaint.id, by: resident)
      end
    end

    # If support! did not lock the row it would finish well within a second.
    assert_nil supporter.join(1), "support! finished while another transaction held the row lock"

    release << true
    assert supporter.join(WAIT_SECONDS), "support! did not resume after the lock was released"
    assert holder.join(WAIT_SECONDS)
    assert_consistent([ resident ])
  ensure
    release&.close
    [ holder, supporter ].compact.each { |thread| thread.kill unless thread.join(1) }
  end

  test "add_support_from! refuses to run outside a transaction" do
    error = assert_raises(RuntimeError) { Complaint.send(:add_support_from!, @complaint, @residents.first) }

    assert_match(/inside a transaction/, error.message)
    assert_consistent([])
  end
end
