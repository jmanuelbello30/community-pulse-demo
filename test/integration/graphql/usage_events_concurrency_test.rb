require "test_helper"

# Events under real concurrency: one per action that really changed something.
# Real concurrency needs committed rows and one connection per thread, so this
# class opts out of the per-test transaction and removes what it creates in
# teardown. Every wait is bounded by WAIT_SECONDS; threads are coordinated with
# queues and a thread that must be seen waiting is polled in pg_stat_activity
# until a deadline. A stuck thread fails the test.
class GraphqlUsageEventsConcurrencyTest < ActionDispatch::IntegrationTest
  self.use_transactional_tests = false

  WAIT_SECONDS = 20
  SANTIAGO = ReportPeriod.zone
  RACERS = 5

  setup do
    @building = create_building(name: "Usage Concurrency Tower")
    @category = create_category
    @owner = create_user(building: @building)
    @admin = create_user(building: @building, role: :admin)
    @author = create_user(building: @building)
    @residents = Array.new(RACERS) { create_user(building: @building) }
    @users = [ @owner, @admin, @author ] + @residents
    @tokens = @users.to_h { |user| [ user.id, issue_session(user).last ] }
    @target = create_published_complaint(user: @owner, category: @category, title: "Contended")
    # Loads the constants used by a request before any thread starts.
    post_as(@residents.first, GraphqlHelpers::SUPPORT_COMPLAINT_MUTATION, { complaintId: @target.id.to_s })
    ComplaintSupport.where(user_id: @residents.first.id).delete_all
    UsageEvent.where(user_id: @residents.first.id).delete_all
    Complaint.where(id: @target.id).update_all(supports_count: 1)
  end

  teardown do
    user_ids = @users.map(&:id)
    complaint_ids = Complaint.where(user_id: user_ids).pluck(:id)
    StatusChange.where(complaint_id: complaint_ids).delete_all
    ComplaintSupport.where(complaint_id: complaint_ids).delete_all
    UsageEvent.where(user_id: user_ids).delete_all
    Complaint.where(id: complaint_ids).delete_all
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

  def support_request(user, session = self)
    post_as(user, GraphqlHelpers::SUPPORT_COMPLAINT_MUTATION, { complaintId: @target.id.to_s }, session)
  end

  def create_request(user, session = self)
    post_as(user, GraphqlHelpers::CREATE_COMPLAINT_MUTATION,
      { title: "Fuga de agua", description: "Hay un charco", categoryId: @category.id.to_s }, session)
  end

  def committed(&block)
    ActiveRecord::Base.uncached(&block)
  end

  def event_count(type, user_ids = @users.map(&:id))
    committed { UsageEvent.where(event_type: type, user_id: user_ids).count }
  end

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

  # Holds the locks taken by the block inside an open transaction until released.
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

  test "concurrent supports of different residents record one event each" do
    bodies = run_in_threads(RACERS) { |index, session| support_request(@residents[index], session) }

    bodies.each { |body| assert_nil body["errors"], body["errors"].inspect }
    assert_equal RACERS, event_count(UsageEvent::COMPLAINT_SUPPORTED)
    assert_equal RACERS, committed { ComplaintSupport.where(user_id: @residents.map(&:id)).count }
    assert_equal 1 + RACERS, committed { Complaint.find(@target.id).supports_count }
    assert_equal @residents.map(&:id).sort, committed { UsageEvent.where(event_type: UsageEvent::COMPLAINT_SUPPORTED).pluck(:user_id).sort }
  end

  test "the same resident supporting concurrently records a single event" do
    bodies = run_in_threads(4) { |_, session| support_request(@residents.first, session) }

    bodies.each { |body| assert_nil body["errors"], body["errors"].inspect }
    assert_equal 1, event_count(UsageEvent::COMPLAINT_SUPPORTED)
    assert_equal 1, committed { ComplaintSupport.where(user_id: @residents.first.id).count }
    assert_equal 2, committed { Complaint.find(@target.id).supports_count }
  end

  test "supports racing a hide keep one event per support that was really stored" do
    bodies = run_in_threads(RACERS + 1) do |index, session|
      if index < RACERS
        support_request(@residents[index], session)
      else
        post_as(@admin, GraphqlHelpers::HIDE_COMPLAINT_MUTATION, { complaintId: @target.id.to_s, reason: "Raced" }, session)
      end
    end

    stored = committed { ComplaintSupport.where(user_id: @residents.map(&:id)).count }
    succeeded = bodies.first(RACERS).count { |body| body["errors"].nil? }
    assert_equal succeeded, stored
    assert_equal stored, event_count(UsageEvent::COMPLAINT_SUPPORTED)
    assert_equal 0, event_count(UsageEvent::COMPLAINT_SUPPORTED, [ @admin.id ])
    assert_equal 1 + stored, committed { Complaint.find(@target.id).supports_count }
  end

  test "concurrent status changes record no events" do
    statuses = %w[IN_REVIEW IN_PROGRESS RESOLVED IN_REVIEW]

    bodies = run_in_threads(statuses.size) do |index, session|
      post_as(@admin, GraphqlHelpers::UPDATE_COMPLAINT_STATUS_MUTATION, { complaintId: @target.id.to_s, status: statuses[index] }, session)
    end

    bodies.each { |body| assert_nil body["errors"], body["errors"].inspect }
    assert_operator committed { StatusChange.where(complaint_id: @target.id).count }, :>=, 1
    assert_equal 0, committed { UsageEvent.count }
  end

  test "concurrent publications record one event per complaint created and never exceed the daily limit" do
    bodies = run_in_threads(6) { |_, session| create_request(@author, session) }

    created = bodies.count { |body| body["errors"].nil? }
    assert_equal Complaint::DAILY_LIMIT, created
    assert_equal created, event_count(UsageEvent::COMPLAINT_CREATED, [ @author.id ])
    assert_equal created, committed { Complaint.where(user_id: @author.id).count }
    assert_equal 0, event_count(UsageEvent::COMPLAINT_SUPPORTED, [ @author.id ]), "the first support is not an event"
  end

  test "a support that waits for the complaint lock across midnight records the day it really ran" do
    day_one = SANTIAGO.local(2026, 6, 10, 23, 59, 50)
    day_two = SANTIAGO.local(2026, 6, 11, 0, 0, 5)
    travel_to day_one
    hold_locks { Complaint.lock.find(@target.id) }
    thread, pid = start_request_thread { |session| support_request(@residents.first, session) }
    wait_until_blocked_on_a_lock(pid)

    travel_to day_two # the day changes while the request waits
    @release.call
    assert thread.join(WAIT_SECONDS), "the waiting support did not finish"

    assert_nil thread.value["errors"], thread.value["errors"].inspect
    event = committed { UsageEvent.sole }
    assert_equal SANTIAGO.local(2026, 6, 11), event.created_at
  end

  test "a publication that waits for the user lock across midnight records the day it really ran" do
    day_one = SANTIAGO.local(2026, 6, 10, 23, 59, 50)
    day_two = SANTIAGO.local(2026, 6, 11, 0, 0, 5)
    travel_to day_one
    hold_locks { User.lock("FOR NO KEY UPDATE").find(@author.id) }
    thread, pid = start_request_thread { |session| create_request(@author, session) }
    wait_until_blocked_on_a_lock(pid)

    travel_to day_two
    @release.call
    assert thread.join(WAIT_SECONDS), "the waiting publication did not finish"

    assert_nil thread.value["errors"], thread.value["errors"].inspect
    complaint = committed { Complaint.where(user_id: @author.id).sole }
    event = committed { UsageEvent.sole }
    assert_equal day_two, complaint.created_at, "the complaint carries the single time of the action"
    assert_equal SANTIAGO.local(2026, 6, 11), event.created_at
  end
end
