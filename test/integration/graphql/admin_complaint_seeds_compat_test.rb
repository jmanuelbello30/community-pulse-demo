require "test_helper"
require Rails.root.join("db/seeds/category_catalog")
require Rails.root.join("db/seeds/demo_data")

# The administrative operations against the real demo seeds, which write their
# hiding data and status history directly.
class GraphqlAdminComplaintSeedsCompatTest < ActionDispatch::IntegrationTest
  TORRES = "Condominio Torres del Sol (demo)".freeze

  setup do
    # Runs inside the test transaction, so the wipe is rolled back afterwards.
    [
      StatusChange, ComplaintSupport, Complaint, AuthToken, ModerationIncident,
      UserSanction, UsageEvent, User, Building, Category
    ].each(&:delete_all)
    Rails.application.load_seed

    @torres = Building.find_by!(name: TORRES)
    @resident = User.find_by!(email: "ana.morales@demo.example")
    @admin = User.find_by!(email: "marcos.vidal@demo.example")
    @admin_token = sign_in_token(@admin)
  end

  def sign_in_token(user)
    sign_in_via_graphql(email: user.email, password: DemoData::PASSWORD).dig("data", "signIn", "token")
  end

  def admin_gql(query, variables = {})
    graphql_post(query, variables: variables, token: @admin_token)
  end

  def total_complaints
    admin_gql(GraphqlHelpers::COMPLAINT_STATS_QUERY).dig("data", "complaintStats", "totalComplaints")
  end

  test "the seeded hiding data satisfies the new coherence validation" do
    hidden = Complaint.where(building: @torres).hidden

    assert_not_empty hidden
    hidden.each do |complaint|
      assert complaint.valid?, "#{complaint.title}: #{complaint.errors.full_messages.to_sentence}"
      assert_operator complaint.hidden_reason.length, :<=, Complaint::HIDDEN_REASON_MAX_LENGTH
    end
    assert_equal 0, Complaint.visible.where.not(hidden_by_id: nil).or(Complaint.visible.where.not(hidden_reason: nil)).count
  end

  test "hidden demo complaints are listed only by the administrative query, with their reason and without anonymous identities" do
    expected = Complaint.where(building: @torres).hidden.pluck(:id).sort

    nodes = admin_gql(GraphqlHelpers::ADMIN_COMPLAINTS_QUERY, { visibility: "HIDDEN", first: 50 }).dig("data", "adminComplaints", "nodes")

    assert_equal expected, nodes.map { |node| node["id"].to_i }.sort
    nodes.each do |node|
      complaint = Complaint.find(node["id"])
      assert_equal complaint.hidden_reason, node["hiddenReason"]
      assert_equal true, node["hidden"]
      if complaint.anonymous?
        assert_nil node["author"]
        assert_nil node["hiddenBy"]
      else
        assert_equal({ "name" => @admin.name }, node["hiddenBy"])
      end
    end
    assert_not_empty nodes.select { |node| node["anonymous"] }, "the seeds include a hidden anonymous complaint"
    public_ids = graphql_post(GraphqlHelpers::COMPLAINTS_QUERY, variables: { first: 50 }, token: @admin_token).dig("data", "complaints", "nodes").map { |node| node["id"].to_i }
    assert_empty public_ids & expected
  end

  test "the seeded status history is readable in order and respects anonymity" do
    complaint = Complaint.where(building: @torres, status: :resolved, anonymous: false).first
    anonymous = Complaint.where(building: @torres, anonymous: true).where.not(status: :new).visible.first

    [ complaint, anonymous ].each do |seeded|
      node = admin_gql(GraphqlHelpers::ADMIN_COMPLAINT_QUERY, { id: seeded.id.to_s, first: 50 }).dig("data", "adminComplaint")
      entries = node.dig("statusHistory", "nodes")

      assert_equal seeded.status_changes.order(:created_at, :id).pluck(:id), entries.map { |entry| entry["id"].to_i }
      assert_not_empty entries
      entries.each do |entry|
        seeded.anonymous? ? assert_nil(entry["changedBy"]) : assert_equal({ "name" => @admin.name }, entry["changedBy"])
      end
    end
  end

  test "restoring a hidden demo complaint brings it back to the public list and the statistics, and hiding removes it again" do
    hidden = Complaint.where(building: @torres, anonymous: false).hidden.first
    before = total_complaints

    restored = admin_gql(GraphqlHelpers::RESTORE_COMPLAINT_MUTATION, { complaintId: hidden.id.to_s })
    assert_nil restored["errors"], restored["errors"].inspect
    assert_equal before + 1, total_complaints
    assert_includes Complaint.visible_in(@torres.id).pluck(:id), hidden.id
    assert_equal hidden.supports_count, hidden.reload.supports_count

    again = admin_gql(GraphqlHelpers::HIDE_COMPLAINT_MUTATION, { complaintId: hidden.id.to_s, reason: "Hidden again" })
    assert_nil again["errors"], again["errors"].inspect
    assert_equal before, total_complaints
  end

  test "a hidden demo complaint can change status and gets a history entry from the administrator" do
    hidden = Complaint.where(building: @torres, status: :new).hidden.first

    body = admin_gql(GraphqlHelpers::UPDATE_COMPLAINT_STATUS_MUTATION, { complaintId: hidden.id.to_s, status: "RESOLVED", note: "Fixed on site" })

    assert_nil body["errors"], body["errors"].inspect
    hidden.reload
    assert_equal "resolved", hidden.status
    assert_not_nil hidden.resolved_at
    assert_not_nil hidden.hidden_at
    assert_equal [ @admin.id, "Fixed on site" ], hidden.status_changes.order(:id).last.then { |change| [ change.changed_by_id, change.note ] }
  end

  test "demo residents cannot use the administrative operations" do
    token = sign_in_token(@resident)
    hidden = Complaint.where(building: @torres).hidden.first

    body = graphql_post(GraphqlHelpers::RESTORE_COMPLAINT_MUTATION, variables: { complaintId: hidden.id.to_s }, token: token)

    assert_equal [ "FORBIDDEN" ], error_codes(body)
    assert_not_nil hidden.reload.hidden_at
  end
end
