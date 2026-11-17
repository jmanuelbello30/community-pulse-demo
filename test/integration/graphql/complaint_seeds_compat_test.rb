require "test_helper"
require Rails.root.join("db/seeds/category_catalog")
require Rails.root.join("db/seeds/demo_data")

# The demo seeds write supports and supports_count themselves. These tests load
# the real seeds and check that the GraphQL operations keep them consistent.
class GraphqlComplaintSeedsCompatTest < ActionDispatch::IntegrationTest
  TORRES = "Condominio Torres del Sol (demo)".freeze
  VISTA = "Condominio Vista Verde (demo)".freeze

  setup do
    # Runs inside the test transaction, so the wipe is rolled back afterwards.
    [
      StatusChange, ComplaintSupport, Complaint, AuthToken, ModerationIncident,
      UserSanction, UsageEvent, User, Building, Category
    ].each(&:delete_all)
    Rails.application.load_seed

    @torres = Building.find_by!(name: TORRES)
    @vista = Building.find_by!(name: VISTA)
    @resident = User.find_by!(email: "ana.morales@demo.example")
    @admin = User.find_by!(email: "marcos.vidal@demo.example")
  end

  def sign_in_token(user)
    sign_in_via_graphql(email: user.email, password: DemoData::PASSWORD).dig("data", "signIn", "token")
  end

  # Collects every visible complaint through the real, paginated list.
  def list_all(token)
    nodes = []
    cursor = nil
    loop do
      body = graphql_post(GraphqlHelpers::COMPLAINTS_QUERY, variables: { first: 50, after: cursor }, token: token)
      nodes.concat(body.dig("data", "complaints", "nodes"))
      page_info = body.dig("data", "complaints", "pageInfo")
      break unless page_info["hasNextPage"]

      cursor = page_info["endCursor"]
    end
    nodes
  end

  def assert_all_counters_match_supports
    mismatches = Complaint.left_joins(:complaint_supports).group("complaints.id")
                          .having("complaints.supports_count <> COUNT(complaint_supports.id)").pluck("complaints.id")

    assert_equal [], mismatches
  end

  test "the seeded data satisfies the new limits and counter invariants" do
    assert_equal 0, Complaint.where("length(title) > ? OR length(description) > ?", Complaint::TITLE_MAX_LENGTH, Complaint::DESCRIPTION_MAX_LENGTH).count
    assert_all_counters_match_supports
    Complaint.find_each { |complaint| assert complaint.valid?, "#{complaint.title}: #{complaint.errors.full_messages.to_sentence}" }
  end

  test "a resident lists exactly the visible complaints of the community, anonymous ones without author" do
    nodes = list_all(sign_in_token(@resident))
    expected = Complaint.visible_in(@torres.id)

    assert_equal expected.newest_first.pluck(:id), nodes.map { |node| node["id"].to_i }
    assert_not_empty expected.where(anonymous: true)
    nodes.select { |node| node["anonymous"] }.each { |node| assert_nil node["author"] }
    nodes.reject { |node| node["anonymous"] }.each { |node| assert_not_nil node["author"] }
    assert_empty nodes.map { |node| node["id"].to_i } & Complaint.where(building: @vista).pluck(:id)
  end

  test "hidden demo complaints stay out of the list for residents and administrators" do
    hidden_ids = Complaint.where(building: @torres).where.not(hidden_at: nil).pluck(:id)
    assert_not_empty hidden_ids

    [ @resident, @admin ].each do |user|
      listed = list_all(sign_in_token(user)).map { |node| node["id"].to_i }

      assert_empty listed & hidden_ids
    end
  end

  test "a hidden demo complaint is not found in detail and support" do
    hidden = Complaint.where(building: @torres).where.not(hidden_at: nil).first
    token = sign_in_token(@resident)

    detail = graphql_post(GraphqlHelpers::COMPLAINT_QUERY, variables: { id: hidden.id.to_s }, token: token)
    support = graphql_post(GraphqlHelpers::SUPPORT_COMPLAINT_MUTATION, variables: { complaintId: hidden.id.to_s }, token: token)

    assert_equal [ "NOT_FOUND" ], error_codes(detail)
    assert_equal [ "NOT_FOUND" ], error_codes(support)
    assert_equal hidden.supports_count, hidden.reload.supports_count
  end

  test "supporting a demo complaint keeps the counter equal to the real supports" do
    complaint = Complaint.visible_in(@torres.id).where.not(user_id: @resident.id)
                         .detect { |candidate| !candidate.complaint_supports.exists?(user_id: @resident.id) }
    before = complaint.supports_count
    token = sign_in_token(@resident)

    body = graphql_post(GraphqlHelpers::SUPPORT_COMPLAINT_MUTATION, variables: { complaintId: complaint.id.to_s }, token: token)

    assert_equal before + 1, body.dig("data", "supportComplaint", "complaint", "supportsCount")
    assert_all_counters_match_supports

    assert_no_difference "ComplaintSupport.count" do
      graphql_post(GraphqlHelpers::SUPPORT_COMPLAINT_MUTATION, variables: { complaintId: complaint.id.to_s }, token: token)
    end
    assert_all_counters_match_supports
  end

  test "supporting the demo complaint of its own author is idempotent" do
    own = Complaint.visible_in(@torres.id).find_by!(user_id: @resident.id)

    assert own.complaint_supports.exists?(user_id: @resident.id), "the seeds make the author the first supporter"
    assert_no_difference [ "ComplaintSupport.count", "Complaint.sum(:supports_count)" ] do
      body = graphql_post(GraphqlHelpers::SUPPORT_COMPLAINT_MUTATION, variables: { complaintId: own.id.to_s }, token: sign_in_token(@resident))

      assert_nil body["errors"]
    end
  end

  test "complaints created through GraphQL survive a seed rerun with consistent counters" do
    token = sign_in_token(@resident)
    category = Category.first
    created = graphql_post(
      GraphqlHelpers::CREATE_COMPLAINT_MUTATION,
      variables: { title: "Created after seeding", description: "Written through the API", categoryId: category.id.to_s },
      token: token
    ).dig("data", "createComplaint", "complaint")
    other = User.find_by!(email: "bruno.salazar@demo.example")
    graphql_post(GraphqlHelpers::SUPPORT_COMPLAINT_MUTATION, variables: { complaintId: created["id"] }, token: sign_in_token(other))
    snapshot = Complaint.order(:id).pluck(:id, :supports_count, :updated_at)

    Rails.application.load_seed

    assert_equal 2, Complaint.find(created["id"]).supports_count
    assert_equal snapshot, Complaint.order(:id).pluck(:id, :supports_count, :updated_at)
    assert_all_counters_match_supports
  end
end
