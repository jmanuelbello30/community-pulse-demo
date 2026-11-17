require "test_helper"
require_relative "../../support/admin_complaint_setup"

# Notes and hiding reasons are free text written by people. Both the request
# parameters and the SQL statements (with their bound values) must stay out of
# the log. The log is captured through a broadcast that is always detached.
class GraphqlAdminComplaintLoggingTest < ActionDispatch::IntegrationTest
  include AdminComplaintSetup

  NOTE = "private-note-7f3a91".freeze
  REASON = "private-reason-5c2b84".freeze

  setup do
    build_admin_world
    @complaint = open_complaint
    @log = StringIO.new
    @test_logger = ActiveSupport::Logger.new(@log)
    Rails.logger.broadcast_to(@test_logger)
  end

  teardown do
    Rails.logger.stop_broadcasting_to(@test_logger)
  end

  def assert_logged_request
    assert_includes @log.string, "Processing by GraphqlController#execute"
    parameter_lines = @log.string.lines.grep(/Parameters:/)
    assert_not_empty parameter_lines
    parameter_lines.each { |line| assert_includes line, "[FILTERED]" }
  end

  def assert_sql_was_logged(pattern)
    assert_match(pattern, @log.string, "the SQL of the write must be in the captured log, or the check proves nothing")
  end

  test "a note and a reason sent as variables are not logged, neither as parameters nor in SQL" do
    update_status(@complaint, "IN_REVIEW", note: NOTE)
    hide(@complaint, REASON)

    assert_logged_request
    assert_sql_was_logged(/FOR UPDATE/)
    assert_sql_was_logged(/Category Load/)
    assert_not_includes @log.string, NOTE
    assert_not_includes @log.string, REASON
    assert_equal NOTE, StatusChange.sole.note
    assert_equal REASON, @complaint.reload.hidden_reason
  end

  test "a note and a reason written as literals in the query are not logged" do
    gql("mutation { updateComplaintStatus(complaintId: \"#{@complaint.id}\", status: RESOLVED, note: \"#{NOTE}\") { complaint { id } } }")
    gql("mutation { hideComplaint(complaintId: \"#{@complaint.id}\", reason: \"#{REASON}\") { complaint { id } } }")

    assert_logged_request
    assert_not_includes @log.string, NOTE
    assert_not_includes @log.string, REASON
  end

  test "SQL logging is restored when a protected write fails" do
    level = ActiveRecord::Base.logger.level
    singleton = StatusChange.singleton_class
    singleton.define_method(:create!) { |*, **| raise ActiveRecord::StatementInvalid, "forced history failure" }

    assert_raises(ActiveRecord::StatementInvalid) { update_status(@complaint, "IN_REVIEW", note: NOTE) }
  ensure
    singleton&.remove_method(:create!)
    assert_equal level, ActiveRecord::Base.logger.level
    assert_predicate ActiveRecord::Base.logger, :debug?
    Complaint.count
    assert_match(/SELECT COUNT\(\*\) FROM "complaints"/, @log.string)
    assert_not_includes @log.string, NOTE
  end

  test "SQL logging is restored when the hide write itself fails" do
    level = ActiveRecord::Base.logger.level
    @complaint.update_columns(title: "") # makes the validation inside the protected update fail

    assert_raises(ActiveRecord::RecordInvalid) { Complaint.hide!(complaint_id: @complaint.id, reason: REASON, by: @admin) }

    assert_equal level, ActiveRecord::Base.logger.level
    assert_not_includes @log.string, REASON
    assert_nil @complaint.reload.hidden_at
    Complaint.where(id: @complaint.id).load
    assert_match(/Complaint Load/, @log.string.lines.last(3).join)
  end

  test "a protected write does not silence the requests that follow it" do
    hide(@complaint, REASON)
    @log.truncate(0)
    @log.rewind

    body = gql(GraphqlHelpers::ADMIN_COMPLAINTS_QUERY)

    assert_nil body["errors"]
    assert_match(/Complaint Load/, @log.string)
    assert_match(/Category Load|User Load/, @log.string)
    assert_not_includes @log.string, REASON
  end

  test "rejected input is not echoed in the response or the log" do
    body = hide(@complaint, "#{REASON}#{'x' * 500}")

    assert_equal [ "VALIDATION_ERROR" ], error_codes(body)
    assert_not_includes body.to_json, REASON
    assert_not_includes @log.string, REASON
  end
end
