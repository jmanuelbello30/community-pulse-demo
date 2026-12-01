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
    assert_not change.public_resolution?
    assert_equal [ @complaint.id, @admin.id, "new", "in_review", "Checking with the plumber" ],
                 [ change.complaint_id, change.changed_by_id, change.from_status, change.to_status, change.note ]
    assert_equal "in_review", @complaint.reload.status
  end

  test "the actor is the authenticated administrator and never client input" do
    update_status(@complaint, "IN_REVIEW", as: @admin_two)

    assert_equal @admin_two.id, StatusChange.sole.changed_by_id
  end

  test "any transition from an open status is allowed, including resolving directly" do
    Complaint::STATUSES.except(:resolved).each_key do |from|
      Complaint::STATUSES.each_key do |to|
        next if from == to

        complaint = create_published_complaint(user: @resident, category: @category, title: "#{from} to #{to}", description: "Water everywhere")
        complaint.update!(status: from)
        result = payload(update_status(complaint, to.to_s.upcase, note: ("Fixed" if to == :resolved)))

        assert_equal to.to_s.upcase, result.dig("complaint", "status")
        assert_equal [ from.to_s, to.to_s ], complaint.status_changes.pick(:from_status, :to_status)
      end
    end
  end

  test "resolving stores the trimmed public note and timestamps the change" do
    result = payload(update_status(@complaint, "RESOLVED", note: "  Repaired the roof  "))

    complaint = @complaint.reload
    change = StatusChange.sole
    assert_predicate change, :public_resolution?
    assert_equal "Repaired the roof", change.note
    assert_equal change.note, result.dig("statusChange", "note")
    assert_not_nil complaint.resolved_at
    assert_equal change.created_at, complaint.resolved_at
    assert_in_delta Time.current.to_f, complaint.resolved_at.to_f, 5
  end

  test "residents see only public resolutions while admins retain private history" do
    published = open_complaint(anonymous: true, title: "Broken door")
    legacy = create_published_complaint(user: @resident, category: @category, status: :resolved, resolved_at: 1.day.ago)
    old_note = create_status_change(complaint: legacy, changed_by: @admin, to_status: :resolved, note: "Private legacy note")
    assert_not old_note.public_resolution?
    payload(update_status(@complaint, "IN_REVIEW", note: "Private open note"))
    payload(update_status(published, "IN_PROGRESS", note: "Private prior note"))
    payload(update_status(published, "RESOLVED", note: "  Door repaired  "))

    query = "query($id: ID!) { complaint(id: $id) { status resolution author { name unit } } }"
    variables = { id: published.id.to_s }
    body = gql(query, variables, as: @supporter)
    assert_response :ok
    assert_nil body["errors"]
    assert_equal({ "status" => "RESOLVED", "resolution" => "Door repaired", "author" => nil }, body.dig("data", "complaint"))
    assert_not_found gql(query, variables, as: @foreign_resident)

    list = gql("query { complaints { nodes { id resolution } } }", as: @supporter)
    assert_response :ok
    assert_nil list["errors"]
    assert_equal({ published.id.to_s => "Door repaired", @complaint.id.to_s => nil, legacy.id.to_s => nil },
                 list.dig("data", "complaints", "nodes").to_h { |node| node.values_at("id", "resolution") })

    admin_query = "query($id: ID!) { adminComplaint(id: $id) { resolution author { name unit } statusHistory { nodes { note } } } }"
    body = gql(admin_query, variables)
    assert_response :ok
    assert_nil body["errors"]
    detail = body.dig("data", "adminComplaint")
    assert_equal [ "Door repaired", nil ], detail.values_at("resolution", "author")
    assert_equal [ "Private prior note", "Door repaired" ], detail.dig("statusHistory", "nodes").pluck("note")

    body = gql(admin_query, { id: legacy.id.to_s })
    assert_response :ok
    assert_nil body["errors"]
    assert_nil body.dig("data", "adminComplaint", "resolution")
    assert_equal [ "Private legacy note" ], body.dig("data", "adminComplaint", "statusHistory", "nodes").pluck("note")

    hide(published)
    assert_not_found gql(query, variables, as: @supporter)
  end

  test "resolving requires a nonblank note and invalid attempts write nothing" do
    before = complaint_state
    [ nil, " \t\n " ].each do |note|
      assert_validation_error update_status(@complaint, "RESOLVED", note: note), { "note" => [ "blank" ] }
      assert_equal before, complaint_state
    end
    assert_validation_error update_status(@complaint, "RESOLVED", note: "n" * 501), { "note" => [ "too_long" ] }
    assert_equal before, complaint_state
  end

  test "a resolved complaint cannot return to any open status" do
    payload(update_status(@complaint, "RESOLVED", note: "Fixed"))
    before = complaint_state

    %w[NEW IN_REVIEW IN_PROGRESS].each do |status|
      body = update_status(@complaint, status, note: "Still broken")

      assert_response :ok
      assert_nil body["data"]
      assert_equal [ "COMPLAINT_RESOLVED" ], error_codes(body)
      assert_equal before, complaint_state
    end
  end

  test "changing to the current status succeeds without history or date changes" do
    payload(update_status(@complaint, "RESOLVED", note: "Fixed"))
    @complaint.update_columns(updated_at: 3.days.ago, resolved_at: 2.days.ago)
    before = complaint_state

    [ nil, "Nothing to do" ].each do |note|
      result = payload(update_status(@complaint, "RESOLVED", note: note))

      assert_equal "RESOLVED", result.dig("complaint", "status")
      assert_nil result["statusChange"]
      assert_equal before, complaint_state
    end
    assert_validation_error update_status(@complaint, "RESOLVED", note: "n" * 501), { "note" => [ "too_long" ] }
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

    result = payload(update_status(@complaint, "RESOLVED", note: "Fixed"))

    assert_equal "RESOLVED", result.dig("complaint", "status")
    assert_equal true, result.dig("complaint", "hidden")
    assert_equal 1, StatusChange.count
  end

  test "supports and the counter are untouched" do
    Complaint.support!(complaint_id: @complaint.id, by: @supporter)

    payload(update_status(@complaint, "RESOLVED", note: "Fixed"))

    assert_equal 1, @complaint.reload.supports_count
    assert_equal [ @supporter.id ], @complaint.complaint_supports.pluck(:user_id)
  end

  test "a failing history write rolls the complaint back too" do
    @complaint.update!(status: :in_progress)
    before = complaint_state

    with_failing_history do
      assert_raises(ActiveRecord::StatementInvalid) do
        Complaint.change_status!(complaint_id: @complaint.id, to: "resolved", by: @admin, note: "Fixed")
      end
      assert_raises(ActiveRecord::StatementInvalid) { update_status(@complaint, "RESOLVED", note: "Fixed") }
    end

    assert_equal before, complaint_state
    assert_equal "in_progress", @complaint.reload.status
    assert_nil @complaint.resolved_at
    assert_not_includes StatusChange.singleton_class.instance_methods(false), :create!, "the injected override was removed"
  end
end
