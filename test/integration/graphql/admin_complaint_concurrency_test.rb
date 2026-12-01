require "test_helper"
require_relative "../../support/admin_complaint_setup"

# Supports, reports, hides and status changes of one complaint compete for the same row
# lock. Real concurrency needs committed rows and one connection per thread, so
# this class opts out of the per-test transaction and removes what it creates.
# Every wait is bounded and a stuck thread fails the test instead of hanging it.
#
# The ordering tests use one thread to keep the row lock
# inside an open transaction, the other request must block until it commits.
class GraphqlAdminComplaintConcurrencyTest < ActionDispatch::IntegrationTest
  include AdminComplaintSetup

  self.use_transactional_tests = false

  WAIT_SECONDS = 20
  RACERS = 6

  setup do
    build_admin_world
    @racers = Array.new(RACERS) { create_user(building: @building) }
    @racers.each { |user| @tokens[user.id] = issue_session(user).last }
    @complaint = open_complaint(title: "Contended complaint")
    @workers = [ ActiveRecord::Base.connection_pool.size - 1, 1 ].max
  end

  teardown do
    complaint_ids = Complaint.where(building_id: [ @building.id, @other_building.id ]).pluck(:id)
    users = User.where(building_id: [ @building.id, @other_building.id ])
    StatusChange.where(complaint_id: complaint_ids).delete_all
    ComplaintSupport.where(complaint_id: complaint_ids).delete_all
    ComplaintFlag.where(complaint_id: complaint_ids).delete_all
    Complaint.where(id: complaint_ids).delete_all
    UsageEvent.where(user_id: users.select(:id)).delete_all
    AuthToken.where(user_id: users.select(:id)).delete_all
    users.delete_all
    Category.where(id: [ @category.id, @other_category.id ]).delete_all
    Building.where(id: [ @building.id, @other_building.id ]).delete_all
  end

  def post_as(user, query, variables, session = self)
    session.post "/graphql", params: { query: query, variables: variables },
                             headers: { "Authorization" => "Bearer #{token_for(user)}" }, as: :json
    JSON.parse(session.response.body)
  end

  def support_request(user)
    [ user, GraphqlHelpers::SUPPORT_COMPLAINT_MUTATION, { complaintId: @complaint.id.to_s } ]
  end

  def hide_request(user, reason = "Raced")
    [ user, GraphqlHelpers::HIDE_COMPLAINT_MUTATION, { complaintId: @complaint.id.to_s, reason: reason } ]
  end

  def status_request(user, status, note: nil)
    [ user, GraphqlHelpers::UPDATE_COMPLAINT_STATUS_MUTATION, { complaintId: @complaint.id.to_s, status: status, note: note }.compact ]
  end

  # Runs the requests on at most @workers threads that start together and
  # returns the parsed responses in request order (or the exception raised).
  def run_concurrently(requests)
    pending = Thread::Queue.new
    requests.each_with_index { |request, index| pending << [ index, request ] }
    results = Array.new(requests.size)
    start_gate = Thread::Queue.new

    threads = Array.new([ @workers, requests.size ].min) do
      Thread.new do
        session = open_session
        start_gate.pop
        ActiveRecord::Base.connection_pool.with_connection do
          while (job = pending.pop(timeout: 0))
            index, (user, query, variables) = job
            results[index] = begin
              post_as(user, query, variables, session)
            rescue StandardError => e
              e
            end
          end
        end
      end
    end

    start_gate.close
    join_all(threads)
    results
  end

  def join_all(threads)
    stuck = threads.reject { |thread| thread.join(WAIT_SECONDS) }
    stuck.each(&:kill)
    flunk "#{stuck.size} thread(s) did not finish within #{WAIT_SECONDS}s" if stuck.any?
  end

  # Holds the row lock inside an open transaction running +block+ until released.
  def hold_lock(action)
    holding = Thread::Queue.new
    release = Thread::Queue.new
    holder = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        Complaint.transaction do
          action.call
          holding << true
          release.pop(timeout: WAIT_SECONDS)
        end
      end
    end
    assert holding.pop(timeout: WAIT_SECONDS), "the lock holder did not start"
    yield_release = -> { release << true; join_all([ holder ]) }
    yield yield_release
  ensure
    release&.close
    holder&.kill unless holder&.join(1)
  end

  def committed(&block)
    ActiveRecord::Base.uncached(&block)
  end

  def committed_complaint
    committed { Complaint.find(@complaint.id) }
  end

  def committed_supporter_ids
    committed { ComplaintSupport.where(complaint_id: @complaint.id).pluck(:user_id).sort }
  end

  def request_waiting_on_lock(*request, commit:)
    backend = Thread::Queue.new
    worker = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do |connection|
        backend << connection.select_value("SELECT pg_backend_pid()")
        post_as(*request, open_session)
      end
    end
    pid = backend.pop(timeout: WAIT_SECONDS)
    assert pid, "the waiting request did not get a connection"
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + WAIT_SECONDS
    loop do
      blocked = committed { Complaint.lease_connection.select_value("SELECT cardinality(pg_blocking_pids(#{pid.to_i})) > 0") }
      break if blocked

      flunk "the request did not wait for the complaint lock" if !worker.alive? || Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
      sleep 0.01
    end
    commit.call
    join_all([ worker ])
    worker.value
  ensure
    worker&.kill if worker&.alive?
  end

  test "a pending report that commits first rejects the waiting support" do
    hold_lock(-> { Complaint.report!(complaint_id: @complaint.id, reason: :misuse, by: @supporter) }) do |commit|
      body = request_waiting_on_lock(*support_request(@supporter), commit: commit)
      assert_nil body["data"]
      assert_equal [ "PENDING_OWN_REPORT" ], error_codes(body)
    end

    assert_equal 0, committed_complaint.supports_count
    assert_empty committed_supporter_ids
    assert_equal [ @supporter.id ], committed { @complaint.complaint_flags.pending.pluck(:reporter_id) }
    assert_equal 0, committed { UsageEvent.where(user_id: @supporter.id, event_type: UsageEvent::COMPLAINT_SUPPORTED).count }
  end

  %i[support report].each do |interaction|
    test "a resolution that commits first rejects the waiting #{interaction}" do
      request = if interaction == :support
        support_request(@supporter)
      else
        [ @supporter, GraphqlHelpers::REPORT_COMPLAINT_MUTATION, { complaintId: @complaint.id.to_s, reason: "MISUSE" } ]
      end

      hold_lock(-> { Complaint.change_status!(complaint_id: @complaint.id, to: "resolved", by: @admin, note: "Fixed under lock") }) do |commit|
        body = request_waiting_on_lock(*request, commit: commit)
        assert_nil body["data"]
        assert_equal [ "COMPLAINT_RESOLVED" ], error_codes(body)
      end

      assert_predicate committed_complaint, :status_resolved?
      assert_equal 0, committed_complaint.supports_count
      assert_empty committed_supporter_ids
      assert_equal 0, committed { @complaint.complaint_flags.count }
      assert_equal 0, committed { UsageEvent.where(user_id: @supporter.id, event_type: UsageEvent::COMPLAINT_SUPPORTED).count }
    end
  end

  test "a support that commits first is kept when the waiting report is filed" do
    hold_lock(-> { Complaint.support!(complaint_id: @complaint.id, by: @supporter) }) do |commit|
      body = request_waiting_on_lock(@supporter, GraphqlHelpers::REPORT_COMPLAINT_MUTATION,
        { complaintId: @complaint.id.to_s, reason: "MISUSE" }, commit: commit)
      assert_nil body["errors"], body.inspect
      node = body.dig("data", "reportComplaint", "complaint")
      assert_equal [ 1, true, true ], node.values_at("supportsCount", "viewerHasSupported", "viewerHasPendingReport")
    end

    assert_equal 1, committed_complaint.supports_count
    assert_equal [ @supporter.id ], committed_supporter_ids
    assert_equal [ @supporter.id ], committed { @complaint.complaint_flags.pending.pluck(:reporter_id) }
    assert_equal 1, committed { UsageEvent.where(user_id: @supporter.id, event_type: UsageEvent::COMPLAINT_SUPPORTED).count }
  end

  test "parallel report retries create one row and parallel reviews decide it once" do
    requests = %w[MISUSE INAPPROPRIATE_LANGUAGE].map do |reason|
      [ @supporter, GraphqlHelpers::REPORT_COMPLAINT_MUTATION, { complaintId: @complaint.id.to_s, reason: reason } ]
    end
    run_concurrently(requests).each do |body|
      raise body if body.is_a?(Exception)

      assert_nil body["errors"], body.inspect
      assert_equal true, body.dig("data", "reportComplaint", "complaint", "viewerHasReported")
    end
    flag = committed { @complaint.complaint_flags.sole }

    reviews = [ @admin, @admin_two ].map do |admin|
      [ admin, GraphqlHelpers::RESOLVE_COMPLAINT_REPORT_MUTATION, { reportId: flag.id.to_s, decision: "UPHOLD_AND_HIDE" } ]
    end
    bodies = run_concurrently(reviews)
    bodies.each { |body| raise body if body.is_a?(Exception) }
    success = bodies.select { |body| body["data"] }.sole
    conflict = bodies.select { |body| body["errors"] }.sole
    assert_equal [ "REPORT_ALREADY_RESOLVED" ], error_codes(conflict)
    assert_equal "UPHELD", success.dig("data", "resolveComplaintReport", "report", "status")
    assert_equal true, success.dig("data", "resolveComplaintReport", "complaint", "hidden")
    assert_equal committed { flag.reload.reviewer_id }, committed_complaint.hidden_by_id
  end

  test "a waiting report cannot create a row after a hide commits" do
    hold_lock(-> { Complaint.hide!(complaint_id: @complaint.id, reason: "Hidden first", by: @admin) }) do |commit|
      reporter = Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          post_as(@supporter, GraphqlHelpers::REPORT_COMPLAINT_MUTATION, { complaintId: @complaint.id.to_s, reason: "MISUSE" }, open_session)
        end
      end
      assert_nil reporter.join(1), "the report must wait for the complaint lock"
      commit.call
      join_all([ reporter ])
      body = reporter.value
      assert_nil body["data"]
      assert_equal [ "NOT_FOUND" ], error_codes(body)
    end
    assert_empty committed { @complaint.complaint_flags.to_a }
  end

  test "a support that completes first is kept when the hide waits for it" do
    hold_lock(-> { Complaint.support!(complaint_id: @complaint.id, by: @supporter) }) do |commit|
      hider = Thread.new { ActiveRecord::Base.connection_pool.with_connection { post_as(@admin, GraphqlHelpers::HIDE_COMPLAINT_MUTATION, { complaintId: @complaint.id.to_s, reason: "After the support" }, open_session) } }

      assert_nil hider.join(1), "the hide must wait for the transaction that holds the row lock"
      commit.call
      body = hider.value

      assert_nil body["errors"], body["errors"].inspect
      assert_equal true, body.dig("data", "hideComplaint", "complaint", "hidden")
      assert_equal 1, body.dig("data", "hideComplaint", "complaint", "supportsCount")
    end

    complaint = committed_complaint
    assert_equal [ @supporter.id ], committed_supporter_ids
    assert_equal 1, complaint.supports_count
    assert_not_nil complaint.hidden_at
    assert_equal "After the support", complaint.hidden_reason
  end

  test "a hide that completes first rejects the waiting support as not found" do
    hold_lock(-> { Complaint.hide!(complaint_id: @complaint.id, reason: "Hidden first", by: @admin) }) do |commit|
      supporter = Thread.new { ActiveRecord::Base.connection_pool.with_connection { post_as(@supporter, GraphqlHelpers::SUPPORT_COMPLAINT_MUTATION, { complaintId: @complaint.id.to_s }, open_session) } }

      assert_nil supporter.join(1), "the support must wait for the transaction that holds the row lock"
      commit.call
      body = supporter.value

      assert_nil body["data"]
      assert_equal [ "NOT_FOUND" ], error_codes(body)
    end

    complaint = committed_complaint
    assert_empty committed_supporter_ids
    assert_equal 0, complaint.supports_count, "the rejected support did not move the counter"
    assert_equal "Hidden first", complaint.hidden_reason
  end

  test "supports racing a hide end consistent and every success was really counted" do
    requests = @racers.map { |user| support_request(user) } + [ hide_request(@admin) ]

    responses = run_concurrently(requests)
    support_responses = responses.first(RACERS)
    hide_response = responses.last

    assert_kind_of Hash, hide_response, hide_response.inspect
    assert_nil hide_response["errors"]
    support_responses.each { |response| assert_kind_of Hash, response, response.inspect }
    succeeded = @racers.zip(support_responses).select { |_, response| response["errors"].nil? }.map { |user, _| user.id }
    rejected = @racers.zip(support_responses).select { |_, response| response["errors"] }
    rejected.each { |_, response| assert_equal [ "NOT_FOUND" ], error_codes(response) }

    complaint = committed_complaint
    supporter_ids = committed_supporter_ids
    assert_not_nil complaint.hidden_at
    assert_equal supporter_ids.size, complaint.supports_count
    assert_equal succeeded.sort, supporter_ids
    assert_equal RACERS, succeeded.size + rejected.size
  end

  test "hide, restore and status change take the row lock before deciding anything" do
    Complaint.hide!(complaint_id: @complaint.id, reason: "Hidden for the restore case", by: @admin)
    operations = {
      "hide!" => -> { Complaint.hide!(complaint_id: @complaint.id, reason: "Again", by: @admin_two) },
      "restore!" => -> { Complaint.restore!(complaint_id: @complaint.id, by: @admin_two) },
      "change_status!" => -> { Complaint.change_status!(complaint_id: @complaint.id, to: "new", by: @admin_two) }
    }

    operations.each do |name, operation|
      hold_lock(-> { Complaint.lock.find(@complaint.id) }) do |commit|
        worker = Thread.new { ActiveRecord::Base.connection_pool.with_connection { operation.call } }

        # change_status! to the current status writes nothing, so it can only
        # block if the method itself takes the lock.
        assert_nil worker.join(1), "#{name} finished while another transaction held the row lock"
        commit.call
        assert worker.join(WAIT_SECONDS), "#{name} did not resume after the lock was released"
      end
    end
  ensure
    committed { Complaint.where(id: @complaint.id).update_all(hidden_at: nil, hidden_by_id: nil, hidden_reason: nil) }
  end

  test "concurrent status changes leave a consistent history ending in one public resolution" do
    statuses = %w[IN_REVIEW IN_PROGRESS RESOLVED NEW IN_REVIEW RESOLVED IN_PROGRESS NEW]
    requests = statuses.each_with_index.map do |status, index|
      status_request([ @admin, @admin_two ][index % 2], status, note: ("Fix #{index}" if status == "RESOLVED"))
    end

    responses = run_concurrently(requests)

    responses.each { |response| assert_kind_of Hash, response, response.inspect }
    resolutions = []
    statuses.zip(responses).each do |status, response|
      if response["errors"]
        assert_not_equal "RESOLVED", status
        assert_nil response["data"]
        assert_equal [ "COMPLAINT_RESOLVED" ], error_codes(response)
      else
        result = response.dig("data", "updateComplaintStatus")
        assert_equal status, result.dig("complaint", "status")
        resolutions << result["statusChange"] if status == "RESOLVED" && result["statusChange"]
      end
    end
    changes = committed { @complaint.status_changes.order(:id).to_a }
    complaint = committed_complaint
    assert_equal "new", changes.first.from_status
    changes.each_cons(2) { |previous, current| assert_equal previous.to_status, current.from_status }
    assert_predicate complaint, :status_resolved?
    resolution = changes.select(&:public_resolution?).sole
    assert_equal changes.last, resolution
    assert_equal "resolved", resolution.to_status
    assert_equal resolution.created_at, complaint.resolved_at
    assert_equal resolution.note, resolutions.sole.fetch("note")
  end
end
