require "test_helper"

class StatusChangeTest < ActiveSupport::TestCase
  setup do
    @building = create_building(name: "Torres del Sol")
    @other_building = create_building(name: "Edificio Los Andes")
    @resident = create_user(building: @building)
    @admin = create_user(building: @building, role: :admin)
    @outsider = create_user(building: @other_building, role: :admin)
    @complaint = create_complaint(user: @resident)
  end

  def build_status_change(**attrs)
    StatusChange.new({
      complaint: @complaint,
      changed_by: @admin,
      from_status: :new,
      to_status: :in_review
    }.merge(attrs))
  end

  test "helper-built status change is valid" do
    assert create_status_change(complaint: @complaint, changed_by: @admin).valid?
  end

  test "requires complaint and changed_by" do
    change = StatusChange.new(from_status: :new, to_status: :resolved)

    assert_not change.valid?
    assert_includes change.errors[:complaint], "must exist"
    assert_includes change.errors[:changed_by], "must exist"
  end

  test "requires from_status and to_status" do
    change = build_status_change(from_status: nil, to_status: nil)

    assert_not change.valid?
    assert_includes change.errors[:from_status], "can't be blank"
    assert_includes change.errors[:to_status], "can't be blank"
  end

  test "status values are explicit and prefixed" do
    expected = { "new" => 0, "in_review" => 1, "in_progress" => 2, "resolved" => 3 }

    assert_equal expected, StatusChange.from_statuses
    assert_equal expected, StatusChange.to_statuses
    assert_equal Complaint.statuses, StatusChange.from_statuses
  end

  test "enum predicates and scopes use from and to prefixes" do
    change = create_status_change(complaint: @complaint, changed_by: @admin, from_status: :in_review, to_status: :resolved)

    assert change.from_in_review?
    assert change.to_resolved?
    assert_includes StatusChange.from_in_review, change
    assert_includes StatusChange.to_resolved, change
    assert_not_includes StatusChange.from_new, change
  end

  test "statuses are stored as integers" do
    change = create_status_change(complaint: @complaint, changed_by: @admin, from_status: :in_progress, to_status: :resolved)
    row = StatusChange.connection.select_one("SELECT from_status, to_status FROM status_changes WHERE id = #{change.id.to_i}")

    assert_equal [ 2, 3 ], [ row["from_status"], row["to_status"] ]
  end

  test "rejects invalid statuses" do
    change = build_status_change(from_status: "archived", to_status: "deleted")

    assert_not change.valid?
    assert change.errors.of_kind?(:from_status, :inclusion)
    assert change.errors.of_kind?(:to_status, :inclusion)
  end

  test "note is optional" do
    change = create_status_change(complaint: @complaint, changed_by: @admin)

    assert_nil change.reload.note
    assert_equal "Plumber scheduled", create_status_change(complaint: @complaint, changed_by: @admin, note: "Plumber scheduled").note
  end

  test "public resolution requires a nonblank note and a transition to resolved" do
    [ nil, " \t\n " ].each do |note|
      change = build_status_change(to_status: :resolved, note: note, public_resolution: true)
      assert_not change.valid?
      assert change.errors.of_kind?(:note, :blank)
      assert_database_error(ActiveRecord::CheckViolation) { change.save!(validate: false) }
    end

    change = build_status_change(note: "Still investigating", public_resolution: true)
    assert_not change.valid?
    assert change.errors.of_kind?(:to_status, :inclusion)
    assert_database_error(ActiveRecord::CheckViolation) { change.save!(validate: false) }
  end

  test "changed_by must belong to the complaint's community" do
    change = build_status_change(changed_by: @outsider)

    assert_not change.valid?
    assert change.errors.of_kind?(:changed_by, :different_community)
  end

  test "associations" do
    change = create_status_change(complaint: @complaint, changed_by: @admin)

    assert_equal @complaint, change.complaint
    assert_equal @admin, change.changed_by
    assert_includes @complaint.status_changes, change
    assert_includes @admin.status_changes_made, change
    assert_empty @resident.status_changes_made
  end

  test "database rejects NULL from_status and to_status" do
    assert_database_error(ActiveRecord::NotNullViolation) do
      build_status_change(from_status: nil).save!(validate: false)
    end
    assert_database_error(ActiveRecord::NotNullViolation) do
      build_status_change(to_status: nil).save!(validate: false)
    end
  end

  test "database rejects out-of-range statuses" do
    change = create_status_change(complaint: @complaint, changed_by: @admin)

    assert_database_error(ActiveRecord::CheckViolation) do
      StatusChange.connection.execute("UPDATE status_changes SET from_status = 9 WHERE id = #{change.id}")
    end
    assert_database_error(ActiveRecord::CheckViolation) do
      StatusChange.connection.execute("UPDATE status_changes SET to_status = -1 WHERE id = #{change.id}")
    end
    assert change.reload.from_new?
    assert change.to_in_review?
  end

  test "database rejects missing complaint and changed_by" do
    assert_database_error(ActiveRecord::InvalidForeignKey) do
      build_status_change(complaint: nil).tap { |change| change.complaint_id = 0 }.save!(validate: false)
    end
    assert_database_error(ActiveRecord::InvalidForeignKey) do
      build_status_change(changed_by: nil).tap { |change| change.changed_by_id = 0 }.save!(validate: false)
    end
  end
end
