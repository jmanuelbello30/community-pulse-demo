require "test_helper"
require_relative "../../support/admin_complaint_setup"

class GraphqlAdminUpdateComplaintStatusTest < ActionDispatch::IntegrationTest
  include AdminComplaintSetup

  setup do
    build_admin_world
    @complaint = open_complaint
  end

  def payload(body)
    assert_response :ok
    assert_nil body["errors"], body["errors"].inspect
    body.dig("data", "updateComplaintStatus")
  end

  # Overrides StatusChange.create! for the block and always removes the
  # override, so the original method is back even when the block raises.
  # Local on purpose: it is not a generic mocking tool.
  def with_failing_history
    singleton = StatusChange.singleton_class
    singleton.define_method(:create!) { |*, **| raise ActiveRecord::StatementInvalid, "forced history failure" }
    yield
  ensure
    singleton.remove_method(:create!)
  end

  test "a real change updates the complaint and records who changed what" do
    result = payload(update_status(@complaint, "IN_REVIEW", note: "  Checking with the plumber  "))

    assert_equal "IN_REVIEW", result.dig("complaint", "status")
    assert_nil result.dig("complaint", "resolvedAt")
    assert_equal({ "fromStatus" => "NEW", "toStatus" => "IN_REVIEW", "note" => "Checking with the plumber",
                   "changedBy" => { "name" => "Ada Admin" } }, result["statusChange"].slice("fromStatus", "toStatus", "note", "changedBy"))
    change = StatusChange.sole
    assert_equal [ @complaint.id, @admin.id, "new", "in_review", "Checking with the plumber" ],
                 [ change.complaint_id, change.changed_by_id, change.from_status, change.to_status, change.note ]
    assert_equal "in_review", @complaint.reload.status
  end

  test "the actor is the authenticated administrator and never client input" do
    update_status(@complaint, "IN_REVIEW", as: @admin_two)

    assert_equal @admin_two.id, StatusChange.sole.changed_by_id
  end

  test "any transition is allowed, including resolving directly" do
    Complaint::STATUSES.each_key do |from|
      Complaint::STATUSES.each_key do |to|
        next if from == to

        complaint = create_published_complaint(user: @resident, category: @category, title: "#{from} to #{to}", description: "Water everywhere")
        complaint.update!(status: from)
        result = payload(update_status(complaint, to.to_s.upcase))

        assert_equal to.to_s.upcase, result.dig("complaint", "status")
        assert_equal [ from.to_s, to.to_s ], complaint.status_changes.pick(:from_status, :to_status)
      end
    end
  end

  test "resolving sets resolved_at to the moment of the change" do
    payload(update_status(@complaint, "RESOLVED"))

    complaint = @complaint.reload
    assert_not_nil complaint.resolved_at
    assert_equal StatusChange.sole.created_at, complaint.resolved_at
    assert_in_delta Time.current.to_f, complaint.resolved_at.to_f, 5
  end

  test "reopening clears resolved_at, keeps earlier resolutions and a new resolution gets a new date" do
    payload(update_status(@complaint, "RESOLVED", note: "First fix"))
    first_resolved_at = @complaint.reload.resolved_at
    payload(update_status(@complaint, "IN_PROGRESS", note: "Came back"))

    assert_nil @complaint.reload.resolved_at
    travel 2.hours do
      payload(update_status(@complaint, "RESOLVED", note: "Second fix"))
    end

    complaint = @complaint.reload
    assert_operator complaint.resolved_at, :>, first_resolved_at
    assert_equal [ [ "new", "resolved", "First fix" ], [ "resolved", "in_progress", "Came back" ], [ "in_progress", "resolved", "Second fix" ] ],
                 complaint.status_changes.order(:id).pluck(:from_status, :to_status, :note)
  end

  test "changing to the current status succeeds without history or date changes" do
    payload(update_status(@complaint, "RESOLVED"))
    @complaint.update_columns(updated_at: 3.days.ago, resolved_at: 2.days.ago)
    before = complaint_state

    result = payload(update_status(@complaint, "RESOLVED", note: "Nothing to do"))

    assert_equal "RESOLVED", result.dig("complaint", "status")
    assert_nil result["statusChange"]
    assert_equal before, complaint_state
  end

  test "a blank note is stored as nil and a 500 character note is accepted after strip" do
    payload(update_status(@complaint, "IN_REVIEW", note: "   "))
    assert_nil StatusChange.last.note

    result = payload(update_status(@complaint, "IN_PROGRESS", note: " #{'n' * 500} "))
    assert_equal 500, result.dig("statusChange", "note").length
  end

  test "a note over 500 characters is a validation error and writes nothing" do
    before = complaint_state

    assert_validation_error update_status(@complaint, "IN_REVIEW", note: "n" * 501), { "note" => [ "too_long" ] }
    assert_equal before, complaint_state
  end

  test "an invalid note fails even when the status would not change" do
    before = complaint_state

    assert_validation_error update_status(@complaint, "NEW", note: "n" * 501), { "note" => [ "too_long" ] }
    assert_equal before, complaint_state
  end

  test "a missing complaint is reported before an invalid note" do
    body = gql(GraphqlHelpers::UPDATE_COMPLAINT_STATUS_MUTATION, { complaintId: "999999", status: "NEW", note: "n" * 501 })

    assert_not_found body
  end

  test "an unknown status is rejected by the schema and writes nothing" do
    before = complaint_state

    body = gql(GraphqlHelpers::UPDATE_COMPLAINT_STATUS_MUTATION, { complaintId: @complaint.id.to_s, status: "BOGUS" })

    assert_nil body["data"]
    assert_not_empty body["errors"]
    assert_equal before, complaint_state
  end

  test "hidden complaints can change status and stay hidden" do
    hide(@complaint)

    result = payload(update_status(@complaint, "RESOLVED"))

    assert_equal "RESOLVED", result.dig("complaint", "status")
    assert_equal true, result.dig("complaint", "hidden")
    assert_equal 1, StatusChange.count
  end

  test "supports and the counter are untouched" do
    Complaint.support!(complaint_id: @complaint.id, by: @supporter)

    payload(update_status(@complaint, "RESOLVED"))

    assert_equal 1, @complaint.reload.supports_count
    assert_equal [ @supporter.id ], @complaint.complaint_supports.pluck(:user_id)
  end

  test "a failing history write rolls the complaint back too" do
    @complaint.update!(status: :resolved, resolved_at: 1.day.ago)
    before = complaint_state

    with_failing_history do
      assert_raises(ActiveRecord::StatementInvalid) do
        Complaint.change_status!(complaint_id: @complaint.id, to: "in_progress", by: @admin, note: "x")
      end
      assert_raises(ActiveRecord::StatementInvalid) { update_status(@complaint, "IN_REVIEW") }
    end

    assert_equal before, complaint_state
    assert_equal "resolved", @complaint.reload.status
    assert_not_nil @complaint.resolved_at
    assert_not_includes StatusChange.singleton_class.instance_methods(false), :create!, "the injected override was removed"
  end
end
