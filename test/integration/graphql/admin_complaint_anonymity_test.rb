require "test_helper"
require_relative "../../support/admin_complaint_setup"

# For an anonymous complaint author, hiddenBy and changedBy are null on every
# administrative entry, whoever the actor is. The real identities stay in the
# database.
class GraphqlAdminComplaintAnonymityTest < ActionDispatch::IntegrationTest
  include AdminComplaintSetup

  IDENTITY_MARKERS = [ AdminComplaintSetup::AUTHOR_NAME, "Rita", AdminComplaintSetup::AUTHOR_UNIT, "rita.residente@example.com",
                       "Ada Admin", "Bruno Admin" ].freeze

  setup do
    build_admin_world
    @anonymous = open_complaint(anonymous: true, title: "Anonymous leak")
    @named = open_complaint(title: "Named leak")
  end

  def assert_no_identity(body, label)
    assert_nil body["errors"], "#{label}: #{body['errors'].inspect}"
    IDENTITY_MARKERS.each { |marker| assert_not_includes body.to_json, marker, "#{label} leaked #{marker}" }
  end

  def assert_identity_fields_null(node, label)
    assert_equal true, node["anonymous"], label
    assert_nil node["author"], "#{label} author"
    assert_nil node["hiddenBy"], "#{label} hiddenBy"
  end

  test "an anonymous complaint hides author and actors on every administrative entry" do
    hidden = hide(@anonymous, "Duplicate", as: @admin)
    assert_no_identity hidden, "hideComplaint"
    assert_identity_fields_null hidden.dig("data", "hideComplaint", "complaint"), "hideComplaint"
    assert_equal "Duplicate", hidden.dig("data", "hideComplaint", "complaint", "hiddenReason")

    changed = update_status(@anonymous, "IN_REVIEW", note: "Looking", as: @admin_two)
    assert_no_identity changed, "updateComplaintStatus"
    assert_identity_fields_null changed.dig("data", "updateComplaintStatus", "complaint"), "updateComplaintStatus"
    assert_equal "Looking", changed.dig("data", "updateComplaintStatus", "statusChange", "note")
    assert_nil changed.dig("data", "updateComplaintStatus", "statusChange", "changedBy")

    [ @admin, @admin_two ].each do |viewer|
      list = gql(GraphqlHelpers::ADMIN_COMPLAINTS_QUERY, { visibility: "HIDDEN" }, as: viewer)
      assert_no_identity list, "adminComplaints"
      assert_identity_fields_null list.dig("data", "adminComplaints", "nodes").sole, "adminComplaints"

      detail = gql(GraphqlHelpers::ADMIN_COMPLAINT_QUERY, { id: @anonymous.id.to_s }, as: viewer)
      assert_no_identity detail, "adminComplaint"
      node = detail.dig("data", "adminComplaint")
      assert_identity_fields_null node, "adminComplaint"
      assert_nil node["statusHistory"]["nodes"].sole["changedBy"]
    end

    restored = restore(@anonymous, as: @admin_two)
    assert_no_identity restored, "restoreComplaint"
    assert_identity_fields_null restored.dig("data", "restoreComplaint", "complaint"), "restoreComplaint"
  end

  test "the real identities are kept in the database" do
    hide(@anonymous, "Duplicate", as: @admin)
    update_status(@anonymous, "RESOLVED", note: "Fixed", as: @admin_two)

    @anonymous.reload
    assert_equal @resident, @anonymous.user
    assert_equal @admin, @anonymous.hidden_by
    assert_equal @admin_two, @anonymous.status_changes.sole.changed_by
  end

  test "a non-anonymous complaint shows the author and the administrators who managed it" do
    hide(@named, "Duplicate", as: @admin)
    update_status(@named, "IN_REVIEW", as: @admin_two)

    node = gql(GraphqlHelpers::ADMIN_COMPLAINT_QUERY, { id: @named.id.to_s }).dig("data", "adminComplaint")

    assert_equal({ "name" => AdminComplaintSetup::AUTHOR_NAME, "unit" => AdminComplaintSetup::AUTHOR_UNIT }, node["author"])
    assert_equal({ "name" => "Ada Admin" }, node["hiddenBy"])
    assert_equal({ "name" => "Bruno Admin" }, node["statusHistory"]["nodes"].sole["changedBy"])
  end

  test "an author promoted to administrator cannot be identified through the actor fields" do
    @resident.update!(role: :admin)
    # The author has a session as an administrator now.
    @tokens[@resident.id] = issue_session(@resident).last

    hidden = hide(@anonymous, "My own report", as: @resident)
    changed = update_status(@anonymous, "RESOLVED", note: "Fixed by me", as: @resident)

    [ hidden, changed ].each_with_index { |body, index| assert_no_identity body, "promoted author #{index}" }
    assert_nil hidden.dig("data", "hideComplaint", "complaint", "hiddenBy")
    assert_nil changed.dig("data", "updateComplaintStatus", "statusChange", "changedBy")
    [ @resident, @admin ].each do |viewer|
      body = gql(GraphqlHelpers::ADMIN_COMPLAINT_QUERY, { id: @anonymous.id.to_s }, as: viewer)

      assert_no_identity body, "promoted author viewed by #{viewer.name}"
      assert_nil body.dig("data", "adminComplaint", "hiddenBy")
      assert_nil body.dig("data", "adminComplaint", "statusHistory", "nodes").sole["changedBy"]
    end
  end

  test "the same actor on a non-anonymous complaint is shown" do
    @resident.update!(role: :admin)
    @tokens[@resident.id] = issue_session(@resident).last

    body = hide(@named, "Mine", as: @resident)

    assert_equal({ "name" => AdminComplaintSetup::AUTHOR_NAME }, body.dig("data", "hideComplaint", "complaint", "hiddenBy"))
  end

  test "administrative list and detail report only the signed in account's support" do
    Complaint.support!(complaint_id: @anonymous.id, by: @supporter)
    hide(@anonymous)
    [ @resident, @supporter ].each do |resident|
      resident.update!(role: :admin)
      @tokens[resident.id] = issue_session(resident).last
    end
    query = <<~GRAPHQL
      query($id: ID!) {
        adminComplaint(id: $id) { id viewerIsAuthor viewerHasSupported author { name unit } }
        adminComplaints(visibility: HIDDEN) { nodes { id viewerIsAuthor viewerHasSupported author { name unit } } }
      }
    GRAPHQL
    id = @anonymous.id.to_s

    [ @resident, @supporter, @admin ].each do |viewer|
      body = gql(query, { id: id }, as: viewer)
      assert_no_identity body, "administrative support status"
      expected = { "id" => id, "viewerIsAuthor" => viewer == @resident, "viewerHasSupported" => viewer == @supporter, "author" => nil }
      assert_equal expected, body.dig("data", "adminComplaint")
      assert_equal [ expected ], body.dig("data", "adminComplaints", "nodes")
    end
  end

  test "the list masks only the anonymous complaints" do
    hide(@anonymous)
    hide(@named)

    nodes = gql(GraphqlHelpers::ADMIN_COMPLAINTS_QUERY, {}).dig("data", "adminComplaints", "nodes").index_by { |node| node["id"].to_i }

    assert_nil nodes.fetch(@anonymous.id)["hiddenBy"]
    assert_equal({ "name" => "Ada Admin" }, nodes.fetch(@named.id)["hiddenBy"])
  end
end
