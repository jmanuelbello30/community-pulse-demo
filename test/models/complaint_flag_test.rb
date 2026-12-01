require "test_helper"

class ComplaintFlagTest < ActiveSupport::TestCase
  setup do
    @building = create_building
    @author = create_user(building: @building)
    @reporter = create_user(building: @building)
    @reviewer = create_user(building: @building, role: :admin)
    @complaint = create_complaint(user: @author)
  end

  test "foreign reporters and reviewers and the author cannot be attached to a report" do
    foreign = create_user(building: create_building)
    flag = @complaint.complaint_flags.build(reporter: foreign, reason: :misuse)
    assert_not flag.valid?
    assert flag.errors.of_kind?(:reporter, :different_community)
    flag.reporter = @author
    assert_not flag.valid?
    assert flag.errors.of_kind?(:reporter, :own_complaint)
    flag.assign_attributes(reporter: @reporter, reviewer: foreign, status: :dismissed, resolved_at: Time.current)
    assert_not flag.valid?
    assert flag.errors.of_kind?(:reviewer, :different_community)
  end

  test "database enforces lifetime uniqueness and consistent review metadata" do
    flag = ComplaintFlag.create!(complaint: @complaint, reporter: @reporter, reason: :misuse)
    flag.update!(status: :dismissed, resolved_at: Time.current, reviewer: @reviewer)

    assert_database_error(ActiveRecord::RecordNotUnique) do
      ComplaintFlag.create!(complaint: @complaint, reporter: @reporter, reason: :inappropriate_language)
    end
    assert_database_error { flag.update_columns(resolved_at: nil) }
    assert_database_error { flag.update_columns(status: :pending) }
    assert_database_error { flag.update_columns(reason: 99) }
    assert_predicate flag.reload, :dismissed?
  end

  test "a database failure after hiding rolls back both the report and the complaint" do
    Complaint.report!(complaint_id: @complaint.id, reason: :misuse, by: @reporter)
    report = @complaint.complaint_flags.sole
    original_complaint = @complaint.attributes
    original_report = report.attributes

    # The test transaction rolls back this constraint. Only the second write fails.
    ComplaintFlag.lease_connection.add_check_constraint(:complaint_flags, "status <> 2", name: "test_fail_uphold")
    error = assert_raises(ComplaintFlag::PersistenceError) do
      Complaint.resolve_report!(report_id: report.id, decision: :uphold_and_hide, by: @reviewer)
    end
    assert_equal "Could not save complaint report", error.message
    assert_nil error.cause
    assert_equal original_complaint, @complaint.reload.attributes
    assert_equal original_report, report.reload.attributes
  end
end
