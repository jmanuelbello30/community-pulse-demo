require "test_helper"
require_relative "../../support/admin_complaint_setup"

class GraphqlAdminHideRestoreComplaintTest < ActionDispatch::IntegrationTest
  include AdminComplaintSetup

  setup do
    build_admin_world
    @complaint = open_complaint
    Complaint.support!(complaint_id: @complaint.id, by: @supporter)
  end

  def payload(body, name)
    assert_response :ok
    assert_nil body["errors"], body["errors"].inspect
    body.dig("data", name, "complaint")
  end

  test "hiding stores the three hiding fields together and keeps status, supports and history" do
    update_status(@complaint, "IN_REVIEW")

    result = payload(hide(@complaint, "  Duplicate of another report  "), "hideComplaint")

    assert_equal true, result["hidden"]
    assert_equal "Duplicate of another report", result["hiddenReason"]
    assert_equal({ "name" => "Ada Admin" }, result["hiddenBy"])
    assert_not_nil result["hiddenAt"]
    assert_equal "IN_REVIEW", result["status"]
    assert_equal 1, result["supportsCount"]
    complaint = @complaint.reload
    assert_equal [ @admin.id, "Duplicate of another report" ], [ complaint.hidden_by_id, complaint.hidden_reason ]
    assert_not_nil complaint.hidden_at
    assert_equal [ @supporter.id ], complaint.complaint_supports.pluck(:user_id)
    assert_equal 1, complaint.status_changes.count
  end

  test "the actor of a hide is the authenticated administrator" do
    hide(@complaint, as: @admin_two)

    assert_equal @admin_two.id, @complaint.reload.hidden_by_id
  end

  test "hiding an already hidden complaint succeeds and keeps reason, actor, date and updated_at" do
    hide(@complaint, "Original reason", as: @admin)
    @complaint.update_columns(updated_at: 5.days.ago)
    before = complaint_state

    result = payload(hide(@complaint, "Another reason", as: @admin_two), "hideComplaint")

    assert_equal "Original reason", result["hiddenReason"]
    assert_equal({ "name" => "Ada Admin" }, result["hiddenBy"])
    assert_equal before, complaint_state
  end

  test "an empty, blank or oversized reason is a validation error and writes nothing" do
    before = complaint_state

    [ [ "", "blank" ], [ "   \n\t ", "blank" ], [ "r" * 501, "too_long" ], [ "  #{'r' * 501}  ", "too_long" ] ].each do |reason, type|
      assert_validation_error hide(@complaint, reason), { "reason" => [ type ] }
    end
    assert_equal before, complaint_state
  end

  test "a reason of exactly 500 characters is accepted, spaces around it are not counted" do
    result = payload(hide(@complaint, "  #{'r' * 500}  "), "hideComplaint")

    assert_equal 500, result["hiddenReason"].length
  end

  test "an invalid reason fails even for an already hidden complaint" do
    hide(@complaint, "Original")
    before = complaint_state

    assert_validation_error hide(@complaint, " "), { "reason" => [ "blank" ] }
    assert_validation_error hide(@complaint, "r" * 501), { "reason" => [ "too_long" ] }
    assert_equal before, complaint_state
  end

  test "a missing reason is rejected by the schema" do
    body = gql("mutation($id: ID!) { hideComplaint(complaintId: $id) { complaint { id } } }", { id: @complaint.id.to_s })

    assert_nil body["data"]
    assert_not_empty body["errors"]
    assert_nil @complaint.reload.hidden_at
  end

  test "restoring clears the three hiding fields together" do
    hide(@complaint)

    result = payload(restore(@complaint, as: @admin_two), "restoreComplaint")

    assert_equal false, result["hidden"]
    assert_nil result["hiddenAt"]
    assert_nil result["hiddenReason"]
    assert_nil result["hiddenBy"]
    complaint = @complaint.reload
    assert_equal [ nil, nil, nil ], [ complaint.hidden_at, complaint.hidden_by_id, complaint.hidden_reason ]
    assert_equal 1, complaint.supports_count
  end

  test "restoring a visible complaint succeeds without changes" do
    @complaint.update_columns(updated_at: 5.days.ago)
    before = complaint_state

    result = payload(restore(@complaint), "restoreComplaint")

    assert_equal false, result["hidden"]
    assert_equal before, complaint_state
  end

  test "restoring twice only changes the first time" do
    hide(@complaint)
    restore(@complaint)
    @complaint.update_columns(updated_at: 5.days.ago)
    before = complaint_state

    payload(restore(@complaint), "restoreComplaint")

    assert_equal before, complaint_state
  end

  test "a hidden complaint can be hidden again after a restore, with the new reason and actor" do
    hide(@complaint, "First", as: @admin)
    restore(@complaint)

    result = payload(hide(@complaint, "Second", as: @admin_two), "hideComplaint")

    assert_equal "Second", result["hiddenReason"]
    assert_equal({ "name" => "Bruno Admin" }, result["hiddenBy"])
  end

  test "the new operations never write supports_count" do
    hide(@complaint)
    restore(@complaint)
    assert_nil update_status(@complaint, "RESOLVED", note: "Fixed")["errors"]

    assert_equal 1, @complaint.reload.supports_count
    assert_equal @complaint.complaint_supports.count, @complaint.supports_count
  end
end
