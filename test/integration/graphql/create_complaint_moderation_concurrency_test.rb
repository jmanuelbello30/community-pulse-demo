require "test_helper"

# Real concurrency needs committed rows and one connection per thread, so this
# class opts out of the per-test transaction and removes what it creates in
# teardown. Every wait is bounded by WAIT_SECONDS: threads are coordinated with
# queues (signals) and, where a thread must be seen waiting on a lock, by
# polling pg_stat_activity until a deadline. A stuck thread fails the test.
class GraphqlCreateComplaintModerationConcurrencyTest < ActionDispatch::IntegrationTest
  self.use_transactional_tests = false

  WAIT_SECONDS = 20
  OFFENSIVE = "El vecino es un idiota".freeze

  setup do
    @building = create_building(name: "Moderation Concurrency Tower")
    @category = create_category
    @admin = create_user(building: @building, role: :admin)
    @author = create_user(building: @building)
    @warmup = create_user(building: @building)
    @users = [ @author, @warmup, @admin ]
    @tokens = @users.to_h { |user| [ user.id, issue_session(user).last ] }
    # Loads the constants used by a request before any thread starts.
    create_in(self, @warmup)
    create_in(self, @warmup, description: OFFENSIVE)
  end

  teardown do
    user_ids = @users.map(&:id)
    complaint_ids = Complaint.where(user_id: user_ids).pluck(:id)
    StatusChange.where(complaint_id: complaint_ids).delete_all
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

  def create_in(session, user, **variables)
    session.post "/graphql",
      params: { query: GraphqlHelpers::CREATE_COMPLAINT_MUTATION,
                variables: { title: "Fuga de agua", description: "Hay un charco", categoryId: @category.id.to_s }.merge(variables) },
      headers: { "Authorization" => "Bearer #{@tokens[user.id]}" }, as: :json
    JSON.parse(session.response.body)
  end

  def committed(&block)
    ActiveRecord::Base.uncached(&block)
  end

  # Runs +count+ blocks on separate threads, each with its own connection and
  # integration session, released together. Returns the results in order.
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

  def existing_today(user, count)
    count.times do |index|
      complaint = create_complaint(user: user, category: @category, title: "Existing #{index}")
      ComplaintSupport.create!(complaint: complaint, user: user)
      Complaint.update_counters(complaint.id, supports_count: 1)
    end
  end

  def wait_until_blocked_on_a_lock(pid)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + WAIT_SECONDS
    loop do
      waiting = committed { ActiveRecord::Base.connection.select_value("SELECT wait_event_type FROM pg_stat_activity WHERE pid = #{pid.to_i}") }
      return if waiting == "Lock"

      flunk "the request never waited on the author's lock" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      Thread.pass
      sleep 0.01
    end
  end

  test "two complaints already published and two concurrent requests allow exactly one more" do
    existing_today(@author, 2)

    bodies = run_in_threads(2) { |_, session| create_in(session, @author) }

    assert_equal [ nil, "DAILY_LIMIT_REACHED" ], bodies.map { |body| body["errors"]&.first&.dig("extensions", "code") }.sort_by(&:to_s)
    assert_equal 3, committed { Complaint.where(user_id: @author.id).count }
    assert_equal 3, committed { ComplaintSupport.where(user_id: @author.id).count }
  end

  test "many concurrent requests never exceed the limit" do
    bodies = run_in_threads(8) { |_, session| create_in(session, @author) }

    successes = bodies.count { |body| body["errors"].nil? }
    assert_equal Complaint::DAILY_LIMIT, successes
    assert_equal Complaint::DAILY_LIMIT, committed { Complaint.where(user_id: @author.id).count }
    assert_equal [ "DAILY_LIMIT_REACHED" ], bodies.filter_map { |body| body["errors"]&.first&.dig("extensions", "code") }.uniq
  end

  test "concurrent rejections record incidents until the third, which sanctions; the rest are blocked" do
    bodies = run_in_threads(4) { |_, session| create_in(session, @author, description: OFFENSIVE) }

    codes = bodies.map { |body| body["errors"].first.dig("extensions", "code") }
    assert_equal [ "INAPPROPRIATE_LANGUAGE" ] * 3 + [ "USER_SANCTIONED" ], codes.sort
    assert_equal 3, committed { ModerationIncident.where(user_id: @author.id).count }
    assert_equal 1, committed { UserSanction.where(user_id: @author.id).count }
    assert_equal 1, bodies.count { |body| body["errors"].first.dig("extensions", "sanction") }, "only the third rejection reports the activation"
    assert_equal 0, committed { Complaint.where(user_id: @author.id).count }
  end

  test "two concurrent rejections use no quota" do
    bodies = run_in_threads(2) { |_, session| create_in(session, @author, description: OFFENSIVE) }

    assert_equal [ "INAPPROPRIATE_LANGUAGE" ], bodies.map { |body| body["errors"].first.dig("extensions", "code") }.uniq
    assert_equal 2, committed { ModerationIncident.where(user_id: @author.id).count }
    assert_equal 0, committed { Complaint.where(user_id: @author.id).count }
    Complaint::DAILY_LIMIT.times { assert_nil create_in(self, @author)["errors"] }
  end

  test "the incident is committed and visible to other connections when the rejection is reported" do
    body = create_in(self, @author, description: OFFENSIVE)
    seen = Thread.new { ActiveRecord::Base.connection_pool.with_connection { ModerationIncident.where(user_id: @author.id).pluck(:context, :content) } }

    assert_equal [ "INAPPROPRIATE_LANGUAGE" ], body["errors"].map { |error| error.dig("extensions", "code") }
    assert seen.join(WAIT_SECONDS), "the reader thread did not finish"
    assert_equal [ [ "complaint_description", OFFENSIVE ] ], seen.value
  end

  test "the day is read after the lock, so a wait that crosses midnight uses the new day" do
    zone = ReportPeriod.zone
    day_one = zone.local(2026, 6, 10, 23, 59, 50)
    day_two = zone.local(2026, 6, 11, 0, 0, 5)
    travel_to day_one
    existing_today_at = zone.local(2026, 6, 10, 22, 59)
    Complaint::DAILY_LIMIT.times do |index|
      complaint = create_complaint(user: @author, category: @category, title: "Day one #{index}", created_at: existing_today_at)
      ComplaintSupport.create!(complaint: complaint, user: @author)
    end

    holder_has_lock = Thread::Queue.new
    release_lock = Thread::Queue.new
    worker_pid = Thread::Queue.new
    holder = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        User.transaction do
          User.lock("FOR NO KEY UPDATE").find(@author.id)
          holder_has_lock << true
          release_lock.pop(timeout: WAIT_SECONDS)
        end
      end
    end
    assert holder_has_lock.pop(timeout: WAIT_SECONDS), "the lock holder did not start"

    worker = Thread.new do
      session = open_session
      ActiveRecord::Base.connection_pool.with_connection do
        worker_pid << ActiveRecord::Base.connection.select_value("SELECT pg_backend_pid()")
        create_in(session, @author)
      end
    end
    wait_until_blocked_on_a_lock(worker_pid.pop(timeout: WAIT_SECONDS))

    travel_to day_two # the day changes while the request waits
    release_lock << true
    assert holder.join(WAIT_SECONDS), "the lock holder did not finish"
    assert worker.join(WAIT_SECONDS), "the waiting request did not finish"

    body = worker.value
    assert_nil body["errors"], body["errors"].inspect
    created = committed { Complaint.where(user_id: @author.id).order(:id).last }
    assert_operator created.created_at, :>=, day_two
  end

  test "creations do not deadlock with supports and administrative hides" do
    owner = create_user(building: @building)
    @users << owner
    target = create_complaint(user: owner, category: @category, title: "Contested")
    residents = Array.new(6) { create_user(building: @building).tap { |user| @users << user } }
    residents.each { |user| @tokens[user.id] = issue_session(user).last }

    outcomes = run_in_threads(residents.size + 1) do |index, session|
      if index == residents.size
        10.times do
          Complaint.hide!(complaint_id: target.id, reason: "Contested", by: @admin)
          Complaint.restore!(complaint_id: target.id, by: @admin)
        end
        :admin_done
      else
        user = residents[index]
        begin
          Complaint.support!(complaint_id: target.id, by: user)
        rescue ActiveRecord::RecordNotFound
          nil # hidden at that instant
        end
        create_in(session, user)
      end
    end

    assert_equal :admin_done, outcomes.last
    outcomes.first(residents.size).each { |body| assert_nil body["errors"], body["errors"].inspect }
    residents.each { |user| assert_equal 1, committed { Complaint.where(user_id: user.id).count } }
  end
end
