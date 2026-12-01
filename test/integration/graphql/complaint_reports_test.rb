require "test_helper"
require_relative "../../support/admin_complaint_setup"

class GraphqlComplaintReportsTest < ActionDispatch::IntegrationTest
  include AdminComplaintSetup

  DETAIL_WITH_REPORT_PRESENCE = "query($id: ID!) { complaint(id: $id) { hasPendingReports viewerHasReported viewerHasPendingReport author { name unit } } }".freeze

  setup do
    build_admin_world
    @complaint = open_complaint(anonymous: true)
  end

  test "a sanctioned resident can report without supporting or creating usage or moderation events" do
    create_user_sanction(user: @supporter)
    assert_no_difference [ "ComplaintSupport.count", "UsageEvent.count", "ModerationIncident.count", "UserSanction.count" ] do
      assert_difference("ComplaintFlag.count", 1) do
        body = report(@complaint.id)
        node = result(body, "reportComplaint").fetch("complaint")
        assert_equal [ true, true, false, 0, nil ], node.values_at("hasPendingReports", "viewerHasReported", "viewerHasSupported", "supportsCount", "author")
        assert_not_includes body.to_json, @supporter.name
      end
    end
    assert_equal [ true, false, nil ], resident_detail(@resident).values_at("hasPendingReports", "viewerHasReported", "author")
    assert_equal [ true, true, nil ], resident_detail(@supporter).values_at("hasPendingReports", "viewerHasReported", "author")
    assert_equal 0, @complaint.reload.supports_count
  end

  test "the first submission wins permanently even after dismissal" do
    flag = file_report
    before = flag.attributes
    assert_no_difference("ComplaintFlag.count") { result(report(@complaint.id, reason: "MISUSE"), "reportComplaint") }
    assert_equal before, flag.reload.attributes

    dismissed = result(review(flag.id, "DISMISS"), "resolveComplaintReport")
    assert_equal [ "DISMISSED", "INAPPROPRIATE_LANGUAGE" ], dismissed.fetch("report").values_at("status", "reason")
    assert_not_nil dismissed.dig("report", "resolvedAt")
    assert_equal [ false, nil, nil, nil, false ], dismissed.fetch("complaint").values_at("hidden", "hiddenAt", "hiddenBy", "hiddenReason", "hasPendingReports")
    assert_equal @admin.id, flag.reload.reviewer_id
    resolved = flag.attributes
    node = result(report(@complaint.id, reason: "MISUSE"), "reportComplaint").fetch("complaint")
    assert_equal [ false, true ], node.values_at("hasPendingReports", "viewerHasReported")
    assert_equal resolved, flag.reload.attributes
    assert_error "REPORT_ALREADY_RESOLVED", review(flag.id, "UPHOLD_AND_HIDE")
    assert_nil @complaint.reload.hidden_at
  end

  test "an own pending report blocks a new support without writing and preserves sanction and visibility precedence" do
    flag = file_report
    before = flag.attributes
    assert_no_difference [ "ComplaintSupport.count", "UsageEvent.count", "ComplaintFlag.count" ] do
      assert_error "PENDING_OWN_REPORT", support
      hide(@complaint)
      assert_not_found support
      create_user_sanction(user: @supporter)
      assert_error "USER_SANCTIONED", support
      restore(@complaint)
      assert_error "USER_SANCTIONED", support
    end
    assert_equal 0, @complaint.reload.supports_count
    assert_equal before, flag.reload.attributes
  end

  test "another resident's pending report does not block support or disclose their identity" do
    other = create_user(building: @building, name: "Private Reporter")
    @tokens[other.id] = issue_session(other).last
    Complaint.report!(complaint_id: @complaint.id, reason: :misuse, by: other)
    assert_equal [ true, true, true, nil ], resident_detail(other).values_at("hasPendingReports", "viewerHasReported", "viewerHasPendingReport", "author")

    [ @supporter, @resident, @admin ].each do |viewer|
      assert_equal [ true, false, false, nil ], resident_detail(viewer).values_at("hasPendingReports", "viewerHasReported", "viewerHasPendingReport", "author")
    end
    admin_query = "query($id: ID!) { adminComplaint(id: $id) { hasPendingReports viewerHasPendingReport } }"
    assert_equal [ true, false ], result(gql(admin_query, { id: @complaint.id.to_s }), "adminComplaint").values_at("hasPendingReports", "viewerHasPendingReport")
    assert_equal 0, flag_queries {
      assert_unauthenticated graphql_post(DETAIL_WITH_REPORT_PRESENCE, variables: { id: @complaint.id.to_s })
      assert_not_found gql(DETAIL_WITH_REPORT_PRESENCE, { id: @complaint.id.to_s }, as: @foreign_resident)
    }

    assert_difference [ "ComplaintSupport.count", "UsageEvent.count" ], 1 do
      body = support
      node = result(body, "supportComplaint").fetch("complaint")
      assert_equal [ 1, true, false, nil ], node.values_at("supportsCount", "viewerHasSupported", "viewerHasPendingReport", "author")
      assert_not_includes body.to_json, other.name
    end
    assert_equal 1, @complaint.reload.supports_count
  end

  test "a dismissed own report allows a new support even if another report remains pending" do
    own = file_report
    other = create_user(building: @building)
    Complaint.report!(complaint_id: @complaint.id, reason: :misuse, by: other)
    result(review(own.id, "DISMISS"), "resolveComplaintReport")

    assert_equal [ true, true, false ], resident_detail(@supporter).values_at("hasPendingReports", "viewerHasReported", "viewerHasPendingReport")
    assert_difference [ "ComplaintSupport.count", "UsageEvent.count" ], 1 do
      node = result(support, "supportComplaint").fetch("complaint")
      assert_equal [ 1, true, false ], node.values_at("supportsCount", "viewerHasSupported", "viewerHasPendingReport")
    end
    assert_equal 1, @complaint.reload.supports_count
    assert_equal [ other.id ], @complaint.complaint_flags.pending.pluck(:reporter_id)
  end

  test "an existing support is idempotent before reporting, while pending and after dismissal" do
    assert_difference [ "ComplaintSupport.count", "UsageEvent.count" ], 1 do
      result(support, "supportComplaint")
    end
    assert_idempotent_support(pending: false)

    node = result(report(@complaint.id), "reportComplaint").fetch("complaint")
    assert_equal [ 1, true, true ], node.values_at("supportsCount", "viewerHasSupported", "viewerHasPendingReport")
    assert_idempotent_support(pending: true)

    result(review(@complaint.complaint_flags.sole.id, "DISMISS"), "resolveComplaintReport")
    assert_idempotent_support(pending: false)
    assert_equal 1, @complaint.reload.supports_count
  end

  test "closing blocks new supports and reports but preserves existing replays and pending moderation" do
    result(support, "supportComplaint")
    flag = file_report
    original_report = flag.attributes
    other = create_user(building: @building)
    @tokens[other.id] = issue_session(other).last
    closed = result(update_status(@complaint, "RESOLVED", note: "Fixed"), "updateComplaintStatus").fetch("complaint")
    assert_equal [ "RESOLVED", false, 1 ], closed.values_at("status", "hidden", "supportsCount")
    assert_equal original_report, flag.reload.attributes
    before = complaint_state

    assert_no_difference [ "ComplaintSupport.count", "ComplaintFlag.count", "UsageEvent.count" ] do
      assert_error "COMPLAINT_RESOLVED", gql(GraphqlHelpers::SUPPORT_COMPLAINT_MUTATION, { complaintId: @complaint.id.to_s }, as: other)
      assert_error "COMPLAINT_RESOLVED", report(@complaint.id, as: other)
      assert_idempotent_support(pending: true)
      replay = result(report(@complaint.id, reason: "MISUSE"), "reportComplaint").fetch("complaint")
      assert_equal [ "RESOLVED", true, true ], replay.values_at("status", "viewerHasReported", "viewerHasPendingReport")
    end
    assert_equal before, complaint_state
    assert_equal original_report, flag.reload.attributes

    reviewed = result(review(flag.id, "UPHOLD_AND_HIDE"), "resolveComplaintReport")
    assert_equal "UPHELD", reviewed.dig("report", "status")
    assert_equal [ "RESOLVED", true, false, 1 ], reviewed.fetch("complaint").values_at("status", "hidden", "hasPendingReports", "supportsCount")
    assert_equal @complaint.status_changes.sole.created_at, @complaint.reload.resolved_at
    assert_equal "Fixed", @complaint.status_changes.sole.note
    assert_not_found support
    assert_not_found report(@complaint.id)

    result(restore(@complaint), "restoreComplaint")
    reviewed_report = flag.reload.attributes
    replay = result(report(@complaint.id, reason: "MISUSE"), "reportComplaint").fetch("complaint")
    assert_equal [ "RESOLVED", true, false ], replay.values_at("status", "viewerHasReported", "viewerHasPendingReport")
    assert_equal reviewed_report, flag.reload.attributes
  end

  test "upholding hides atomically without resolving other reports or re-hiding on retry" do
    Complaint.support!(complaint_id: @complaint.id, by: @supporter)
    flag = file_report
    other = ComplaintFlag.create!(complaint: @complaint, reporter: create_user(building: @building), reason: :misuse)
    result(update_status(@complaint, "IN_REVIEW"), "updateComplaintStatus")

    payload = result(review(flag.id, "UPHOLD_AND_HIDE", as: @admin_two), "resolveComplaintReport")
    node = payload.fetch("complaint")
    assert_equal [ true, true, nil, nil, "IN_REVIEW", 1 ], node.values_at("hidden", "hasPendingReports", "author", "hiddenBy", "status", "supportsCount")
    assert_equal "Denuncia de residente confirmada.", node.fetch("hiddenReason")
    assert_equal [ "UPHELD", node.fetch("hiddenAt") ], payload.fetch("report").values_at("status", "resolvedAt")
    assert_equal @admin_two.id, flag.reload.reviewer_id
    assert_equal @admin_two.id, @complaint.reload.hidden_by_id
    assert_predicate other.reload, :pending?
    assert_equal 1, @complaint.status_changes.count
    assert_not_found report(@complaint.id)
    assert_not_found gql(GraphqlHelpers::COMPLAINT_QUERY, { id: @complaint.id.to_s }, as: @supporter)

    result(restore(@complaint), "restoreComplaint")
    assert_error "REPORT_ALREADY_RESOLVED", review(flag.id, "UPHOLD_AND_HIDE")
    assert_nil @complaint.reload.hidden_at
    assert_predicate other.reload, :pending?
  end

  test "upholding an already hidden complaint preserves the original hiding metadata" do
    flag = file_report
    result(hide(@complaint, "  Original reason  "), "hideComplaint")
    original = @complaint.reload.attributes
    node = result(review(flag.id, "UPHOLD_AND_HIDE", as: @admin_two), "resolveComplaintReport").fetch("complaint")
    assert_equal [ true, "Original reason", false ], node.values_at("hidden", "hiddenReason", "hasPendingReports")
    assert_equal original, @complaint.reload.attributes
    assert_equal @admin_two.id, flag.reload.reviewer_id
  end

  test "a failed review cannot commit the hide or expose the failed report row" do
    flag = file_report
    ComplaintFlag.lease_connection.add_check_constraint(:complaint_flags, "status <> 2", name: "test_fail_report_review")
    error = assert_raises(ComplaintFlag::PersistenceError) { review(flag.id, "UPHOLD_AND_HIDE") }
    assert_nil error.cause
    assert_predicate flag.reload, :pending?
    assert_nil flag.reviewer_id
    assert_nil @complaint.reload.hidden_at
  end

  test "role and visibility checks reject writes and do not reveal foreign report state" do
    foreign = open_complaint(author: @foreign_resident)
    hidden = open_complaint
    hide(hidden)
    flag = file_report
    review(flag.id, "DISMISS")
    before = [ flag.reload.attributes, @complaint.reload.attributes ]

    assert_no_difference("ComplaintFlag.count") do
      assert_unauthenticated graphql_post(GraphqlHelpers::REPORT_COMPLAINT_MUTATION, variables: { complaintId: @complaint.id.to_s, reason: "MISUSE" })
      assert_unauthenticated graphql_post(GraphqlHelpers::RESOLVE_COMPLAINT_REPORT_MUTATION, variables: { reportId: flag.id.to_s, decision: "DISMISS" })
      assert_error "FORBIDDEN", report("bad", as: @admin)
      assert_error "OWN_COMPLAINT", report(@complaint.id, as: @resident)
      [ foreign.id, hidden.id, Complaint.maximum(:id) + 1, "bad" ].each { |id| assert_not_found report(id) }
      assert_error "FORBIDDEN", review(flag.id, "DISMISS", as: @supporter)
      missing_errors = assert_error("NOT_FOUND", review("bad", "DISMISS"))
      assert_equal missing_errors, assert_error("NOT_FOUND", review(flag.id, "UPHOLD_AND_HIDE", as: @foreign_admin))
      assert_equal missing_errors, assert_error("NOT_FOUND", review(flag.id + 1, "DISMISS"))
    end
    assert_equal before, [ flag.reload.attributes, @complaint.reload.attributes ]
    assert_error "FORBIDDEN", details(as: @supporter)
    assert_not_found details(as: @foreign_admin)
  end

  test "admin filter matches both exact booleans and composes with visibility" do
    pending = file_report
    without = open_complaint
    reviewed = open_complaint
    dismissed = file_report(reviewed)
    review(dismissed.id, "DISMISS")
    foreign = open_complaint(author: @foreign_resident)
    Complaint.report!(complaint_id: foreign.id, reason: :misuse, by: create_user(building: @other_building))
    hide(@complaint)

    assert_equal [ [ @complaint.id.to_s, true ] ], filtered(true)
    assert_equal [ [ reviewed.id.to_s, false ], [ without.id.to_s, false ] ], filtered(false)
    assert_equal [ [ reviewed.id.to_s, false ], [ without.id.to_s, false ], [ @complaint.id.to_s, true ] ], filtered(nil)
    assert_equal [], filtered(true, visibility: "VISIBLE")
    review(pending.id, "DISMISS")
    assert_equal [ [ @complaint.id.to_s, false ] ], filtered(false, visibility: "HIDDEN")
  end

  test "report detail paginates in both directions and only exposes public row fields" do
    first = file_report
    second = ComplaintFlag.create!(complaint: @complaint, reporter: create_user(building: @building), reason: :misuse, created_at: first.created_at)
    result(review(first.id, "DISMISS"), "resolveComplaintReport")
    page = result(details(first: 1), "adminComplaint").fetch("reports")
    node = page.fetch("nodes").sole
    assert_equal %w[createdAt id reason resolvedAt status], node.keys.sort
    assert_equal [ first.id.to_s, "DISMISSED" ], node.values_at("id", "status")
    assert_not_nil node["resolvedAt"]
    assert_equal true, page.dig("pageInfo", "hasNextPage")
    next_page = result(details(first: 1, after: page.dig("pageInfo", "endCursor")), "adminComplaint").fetch("reports")
    assert_equal [ second.id.to_s, "MISUSE", "PENDING", nil ], next_page.fetch("nodes").sole.values_at("id", "reason", "status", "resolvedAt")
    previous_page = result(details(last: 1, before: next_page.dig("pageInfo", "startCursor")), "adminComplaint").fetch("reports")
    assert_equal [ node ], previous_page.fetch("nodes")
    assert_error "INVALID_PAGINATION", details(first: -1)
  end

  test "report flags do not reorder rankings or count as supports and ranking lookups are batched" do
    lower = open_complaint
    Complaint.support!(complaint_id: @complaint.id, by: @supporter)
    overview = <<~GRAPHQL
      query { complaintStats { totalComplaints supportsSum topComplaints { id affectedCount hasPendingReports } }
              assemblyReport { prioritizedComplaints { id affectedCount hasPendingReports } } }
    GRAPHQL
    before = gql(overview)
    file_report(lower)
    after = nil
    assert_equal 1, flag_queries { after = gql(overview) }
    assert_nil after["errors"]
    stats = after.dig("data", "complaintStats")
    ranked = stats.fetch("topComplaints")
    assert_equal [ [ @complaint.id.to_s, 1, false ], [ lower.id.to_s, 0, true ] ], ranked.map { |row| row.values_at("id", "affectedCount", "hasPendingReports") }
    assert_equal ranked, after.dig("data", "assemblyReport", "prioritizedComplaints")
    assert_equal before.dig("data", "complaintStats").except("topComplaints"), stats.except("topComplaints")
  end

  test "resident view batches report presence by field and admin filters do not query each node" do
    7.times do
      complaint = create_complaint(user: @resident, category: @category)
      file_report(complaint)
    end
    assert_equal 0, flag_queries { gql("query { complaints { nodes { id } } }") }
    assert_equal 3, flag_queries {
      nodes = result(gql("query { complaints { nodes { hasPendingReports viewerHasReported viewerHasPendingReport } } }", as: @supporter), "complaints").fetch("nodes")
      assert_equal 7, nodes.count { |node| node.values_at("hasPendingReports", "viewerHasReported", "viewerHasPendingReport") == [ true, true, true ] }
    }
    assert_equal 2, flag_queries { assert_equal 7, filtered(true).length }
    assert_equal 2, flag_queries { assert_equal [ [ @complaint.id.to_s, false ] ], filtered(false) }
  end

  test "report reads and writes do not log the reporter link" do
    log = StringIO.new
    logger = ActiveSupport::Logger.new(log)
    Rails.logger.broadcast_to(logger)
    level = ActiveRecord::Base.logger.level
    flag = file_report
    assert_error "PENDING_OWN_REPORT", support
    resident_detail(@supporter)
    result(details, "adminComplaint")
    result(review(flag.id, "DISMISS"), "resolveComplaintReport")
    assert_match(/Parameters:.*\[FILTERED\]/, log.string)
    assert_match(/FOR UPDATE/, log.string)
    assert_match(/SELECT .*complaint_flags/, log.string)
    assert_not_includes log.string, "reporter_id"
    assert_not_includes log.string, "reviewer_id"
    assert_equal level, ActiveRecord::Base.logger.level
  ensure
    Rails.logger.stop_broadcasting_to(logger)
  end

  private

  def support
    gql(GraphqlHelpers::SUPPORT_COMPLAINT_MUTATION, { complaintId: @complaint.id.to_s }, as: @supporter)
  end

  def assert_idempotent_support(pending:)
    assert_no_difference [ "ComplaintSupport.count", "UsageEvent.count", "ComplaintFlag.count" ] do
      node = result(support, "supportComplaint").fetch("complaint")
      assert_equal [ 1, true, pending ], node.values_at("supportsCount", "viewerHasSupported", "viewerHasPendingReport")
    end
  end

  def report(id, reason: "INAPPROPRIATE_LANGUAGE", as: @supporter)
    gql(GraphqlHelpers::REPORT_COMPLAINT_MUTATION, { complaintId: id.to_s, reason: reason }, as: as)
  end

  def file_report(complaint = @complaint)
    result(report(complaint.id), "reportComplaint")
    complaint.complaint_flags.sole
  end

  def review(id, decision, as: @admin)
    gql(GraphqlHelpers::RESOLVE_COMPLAINT_REPORT_MUTATION, { reportId: id.to_s, decision: decision }, as: as)
  end

  def resident_detail(viewer)
    result(gql(DETAIL_WITH_REPORT_PRESENCE, { id: @complaint.id.to_s }, as: viewer), "complaint")
  end

  def details(as: @admin, **pagination)
    query = <<~GRAPHQL
      query($id: ID!, $first: Int, $after: String, $last: Int, $before: String) {
        adminComplaint(id: $id) {
          reports(first: $first, after: $after, last: $last, before: $before) {
            nodes { #{GraphqlHelpers::REPORT_FIELDS} }
            pageInfo { hasNextPage startCursor endCursor }
          }
        }
      }
    GRAPHQL
    gql(query, { id: @complaint.id.to_s, **pagination }, as: as)
  end

  def filtered(pending, visibility: nil)
    query = <<~GRAPHQL
      query($pending: Boolean, $visibility: ComplaintVisibility) {
        adminComplaints(hasPendingReports: $pending, visibility: $visibility) { nodes { id hasPendingReports } }
      }
    GRAPHQL
    result(gql(query, { pending: pending, visibility: visibility }), "adminComplaints").fetch("nodes").map { |node| node.values_at("id", "hasPendingReports") }
  end

  def result(body, field)
    assert_response :ok
    assert_nil body["errors"], body["errors"].inspect
    body.fetch("data").fetch(field)
  end

  def assert_error(code, body)
    assert_response :ok
    assert_nil body["data"]
    assert_equal [ code ], error_codes(body).uniq
    body.fetch("errors")
  end

  def flag_queries(&block)
    count_queries(matching: /\bSELECT\b.*"complaint_flags"/i, &block)
  end
end
