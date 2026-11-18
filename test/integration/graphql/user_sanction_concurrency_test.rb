require "test_helper"

# Sanctions racing supports and other rejections. Real concurrency needs
# committed rows and one connection per thread, so this class opts out of the
# per-test transaction and removes what it creates in teardown. Every wait is
# bounded by WAIT_SECONDS: threads are coordinated with queues, and a thread
# that must be seen waiting on a lock is polled in pg_stat_activity until a
# deadline. A stuck thread fails the test.
class GraphqlUserSanctionConcurrencyTest < ActionDispatch::IntegrationTest
  self.use_transactional_tests = false

  WAIT_SECONDS = 20
  OFFENSIVE = "El vecino es un idiota".freeze

  setup do
    @building = create_building(name: "Sanction Concurrency Tower")
    @category = create_category
    @owner = create_user(building: @building)
    @author = create_user(building: @building)
    @supporter = create_user(building: @building)
    @users = [ @owner, @author, @supporter ]
    @tokens = @users.to_h { |user| [ user.id, issue_session(user).last ] }
    @target = create_published_complaint(user: @owner, category: @category, title: "Contended")
    # Loads the constants used by a request before any thread starts.
    post_as(@supporter, GraphqlHelpers::SUPPORT_COMPLAINT_MUTATION, { complaintId: @target.id.to_s })
    ComplaintSupport.where(user_id: @supporter.id).delete_all
    UsageEvent.where(user_id: @supporter.id).delete_all
    Complaint.where(id: @target.id).update_all(supports_count: 1)
  end

  teardown do
    user_ids = @users.map(&:id)
    complaint_ids = Complaint.where(user_id: user_ids).pluck(:id)
    ComplaintSupport.where(complaint_id: complaint_ids).delete_all
    ModerationIncident.where(user_id: user_ids).delete_all
    UserSanction.where(user_id: user_ids).delete_all
    Complaint.where(id: complaint_ids).delete_all
    UsageEvent.where(user_id: user_ids).delete_all
    AuthToken.where(user_id: user_ids).delete_all
    User.where(id: user_ids).delete_all
    @category.delete
    @building.delete
  end

  def post_as(user, query, variables, session = self)
    session.post "/graphql", params: { query: query, variables: variables },
                             headers: { "Authorization" => "Bearer #{@tokens[user.id]}" }, as: :json
    JSON.parse(session.response.body)
  end

  def reject_request(session)
    post_as(@author, GraphqlHelpers::CREATE_COMPLAINT_MUTATION,
      { title: "Aviso", description: OFFENSIVE, categoryId: @category.id.to_s }, session)
  end

  def support_request(session)
    post_as(@supporter, GraphqlHelpers::SUPPORT_COMPLAINT_MUTATION, { complaintId: @target.id.to_s }, session)
  end

  def committed(&block)
    ActiveRecord::Base.uncached(&block)
  end

  def codes(body)
    Array(body["errors"]).map { |error| error.dig("extensions", "code") }
  end

  def two_incidents_already
    2.times { create_moderation_incident(user: @author, created_at: 1.hour.ago) }
  end

  # Runs +count+ blocks on separate threads, released together.
  def run_in_threads(count)
    gate = Thread::Queue.new
    threads = Array.new(count) do |index|
      Thread.new do
        session = open_session
        gate.pop
        ActiveRecord::Base.connection_pool.with_connection { yield(index, session) }
      end
    end
    gate.close
    threads.map do |thread|
      flunk "a request did not finish within #{WAIT_SECONDS} seconds" unless thread.join(WAIT_SECONDS)
      thread.value
    end
  end

  # Starts +block+ on its own thread and connection and returns [thread, pid].
  def start_request_thread
    pid = Thread::Queue.new
    thread = Thread.new do
      session = open_session
      ActiveRecord::Base.connection_pool.with_connection do
        pid << ActiveRecord::Base.connection.select_value("SELECT pg_backend_pid()")
        yield(session)
      end
    end
    [ thread, pid.pop(timeout: WAIT_SECONDS) ]
  end

  def wait_until_blocked_on_a_lock(pid)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + WAIT_SECONDS
    loop do
      waiting = committed { ActiveRecord::Base.connection.select_value("SELECT wait_event_type FROM pg_stat_activity WHERE pid = #{pid.to_i}") }
      return if waiting == "Lock"

      flunk "the request never waited on a lock" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      Thread.pass
      sleep 0.01
    end
  end

  # Holds +block+'s locks inside an open transaction until released.
  def hold_locks
    holding = Thread::Queue.new
    release = Thread::Queue.new
    holder = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        ActiveRecord::Base.transaction do
          yield
          holding << true
          release.pop(timeout: WAIT_SECONDS)
        end
      end
    end
    assert holding.pop(timeout: WAIT_SECONDS), "the lock holder did not start"
    @release = -> { release << true; assert holder.join(WAIT_SECONDS), "the lock holder did not finish" }
  end

  test "concurrent rejections that reach the threshold create a single sanction" do
    two_incidents_already

    bodies = run_in_threads(3) { |_, session| reject_request(session) }

    assert_equal [ "INAPPROPRIATE_LANGUAGE", "USER_SANCTIONED", "USER_SANCTIONED" ], bodies.flat_map { |body| codes(body) }.sort
    assert_equal 3, committed { ModerationIncident.where(user_id: @author.id).count }, "the blocked attempts recorded nothing"
    sanctions = committed { UserSanction.where(user_id: @author.id).to_a }
    assert_equal 1, sanctions.size
    assert_equal 72.hours, sanctions.first.ends_at - sanctions.first.starts_at
    activating = bodies.find { |body| codes(body) == [ "INAPPROPRIATE_LANGUAGE" ] }
    assert_not_nil activating.dig("errors", 0, "extensions", "sanction", "endsAt")
  end

  test "a support that waits for the user lock is rejected when the sanction commits first" do
    sanction = nil
    hold_locks do
      User.lock("FOR NO KEY UPDATE").find(@supporter.id)
      sanction = UserSanction.create!(
        building: @building, user: @supporter, starts_at: Time.current, ends_at: 3.days.from_now, reason: UserSanction::AUTOMATIC_REASON
      )
    end
    thread, pid = start_request_thread { |session| support_request(session) }
    wait_until_blocked_on_a_lock(pid)

    @release.call
    assert thread.join(WAIT_SECONDS), "the waiting support did not finish"
    body = thread.value

    assert_equal [ "USER_SANCTIONED" ], codes(body)
    assert_equal 0, committed { ComplaintSupport.where(user_id: @supporter.id).count }
    assert_equal 1, committed { Complaint.find(@target.id).supports_count }, "the rejected support did not move the counter"
    assert_equal 1, committed { UserSanction.where(user_id: @supporter.id).count }
    assert_not_nil sanction
  end

  test "a support that holds the user lock first is kept and the sanction follows it" do
    two_incidents_already
    hold_locks { Complaint.lock.find(@target.id) } # the support below will wait for the complaint, holding the user lock
    supporter_thread, supporter_pid = start_request_thread do |session|
      post_as(@author, GraphqlHelpers::SUPPORT_COMPLAINT_MUTATION, { complaintId: @target.id.to_s }, session)
    end
    wait_until_blocked_on_a_lock(supporter_pid)
    rejecter_thread, rejecter_pid = start_request_thread { |session| reject_request(session) }
    wait_until_blocked_on_a_lock(rejecter_pid) # waits for the user lock held by the support

    @release.call
    [ supporter_thread, rejecter_thread ].each { |thread| assert thread.join(WAIT_SECONDS), "a request did not finish" }

    assert_nil supporter_thread.value["errors"], supporter_thread.value["errors"].inspect
    assert_equal [ "INAPPROPRIATE_LANGUAGE" ], codes(rejecter_thread.value)
    assert_equal 1, committed { ComplaintSupport.where(user_id: @author.id, complaint_id: @target.id).count }, "the support finished before the sanction"
    assert_equal 2, committed { Complaint.find(@target.id).supports_count }
    assert_equal 1, committed { UserSanction.where(user_id: @author.id).count }
    assert_equal 3, committed { ModerationIncident.where(user_id: @author.id).count }
  end

  test "supports of many users racing rejections and an administrative lock end consistent without deadlocks" do
    two_incidents_already
    residents = Array.new(4) { create_user(building: @building).tap { |user| @users << user } }
    residents.each { |user| @tokens[user.id] = issue_session(user).last }

    outcomes = run_in_threads(residents.size + 3) do |index, session|
      if index < residents.size
        post_as(residents[index], GraphqlHelpers::SUPPORT_COMPLAINT_MUTATION, { complaintId: @target.id.to_s }, session)
      else
        reject_request(session)
      end
    end

    outcomes.first(residents.size).each { |body| assert_nil body["errors"], body["errors"].inspect }
    assert_equal 1 + residents.size, committed { Complaint.find(@target.id).supports_count }
    assert_equal committed { Complaint.find(@target.id).supports_count }, committed { ComplaintSupport.where(complaint_id: @target.id).count }
    assert_equal 1, committed { UserSanction.where(user_id: @author.id).count }
  end
end
