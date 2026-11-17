require "test_helper"
require_relative "../../support/admin_complaint_setup"

# Authentication, role and community isolation of every administrative entry.
class GraphqlAdminComplaintAccessTest < ActionDispatch::IntegrationTest
  include AdminComplaintSetup

  MUTATION_MESSAGE = "Solo los administradores pueden realizar esta acción.".freeze
  QUERY_MESSAGE = "Solo los administradores pueden consultar esta información.".freeze

  setup do
    build_admin_world
    @complaint = open_complaint
    @foreign_complaint = open_complaint(author: @foreign_resident)
  end

  def operations(id)
    {
      "updateComplaintStatus" => [ GraphqlHelpers::UPDATE_COMPLAINT_STATUS_MUTATION, { complaintId: id, status: "RESOLVED", note: "Done" }, MUTATION_MESSAGE ],
      "hideComplaint" => [ GraphqlHelpers::HIDE_COMPLAINT_MUTATION, { complaintId: id, reason: "Spam" }, MUTATION_MESSAGE ],
      "restoreComplaint" => [ GraphqlHelpers::RESTORE_COMPLAINT_MUTATION, { complaintId: id }, MUTATION_MESSAGE ],
      "adminComplaints" => [ GraphqlHelpers::ADMIN_COMPLAINTS_QUERY, {}, QUERY_MESSAGE ],
      "adminComplaint" => [ GraphqlHelpers::ADMIN_COMPLAINT_QUERY, { id: id }, QUERY_MESSAGE ]
    }
  end

  test "every administrative operation requires a session" do
    before = complaint_state

    operations(@complaint.id.to_s).each_value do |query, variables, _|
      assert_unauthenticated graphql_post(query, variables: variables)
    end
    assert_equal before, complaint_state
  end

  test "residents are rejected on every administrative operation, even with an invalid ID" do
    before = complaint_state

    [ @complaint.id.to_s, "999999", "12abc" ].each do |id|
      operations(id).each do |name, (query, variables, message)|
        body = graphql_post(query, variables: variables, token: token_for(@resident))

        assert_response :ok, name
        assert_nil body["data"], name
        assert_equal [ "FORBIDDEN" ], error_codes(body), name
        assert_equal message, body["errors"].first["message"], name
      end
    end
    assert_equal before, complaint_state
  end

  test "the domain methods enforce the admin role themselves" do
    before = complaint_state

    assert_raises(Complaint::AdminRequiredError) { Complaint.change_status!(complaint_id: @complaint.id, to: "resolved", by: @resident) }
    assert_raises(Complaint::AdminRequiredError) { Complaint.hide!(complaint_id: @complaint.id, reason: "Spam", by: @resident) }
    assert_raises(Complaint::AdminRequiredError) { Complaint.restore!(complaint_id: @complaint.id, by: @resident) }
    assert_raises(Complaint::AdminRequiredError) { Complaint.hide!(complaint_id: @complaint.id, reason: "Spam", by: nil) }
    assert_equal before, complaint_state
  end

  test "missing, malformed and other-community IDs produce the same not found result and no writes" do
    ids = [ @foreign_complaint.id.to_s, "999999999", "12abc", " #{@complaint.id}", "0", "-1", "abc", "", "1e3" ]
    before = complaint_state

    operations("x").except("adminComplaints").each do |name, (query, variables, _)|
      key = variables.key?(:complaintId) ? :complaintId : :id
      bodies = ids.map { |id| gql(query, variables.merge(key => id)) }

      bodies.each { |body| assert_not_found body }
      assert_equal 1, bodies.uniq.size, "#{name} must answer the same for every invalid ID"
    end
    assert_equal before, complaint_state
  end

  test "an administrator of another community cannot reach the complaint" do
    before = complaint_state

    assert_not_found update_status(@complaint, "RESOLVED", as: @foreign_admin)
    assert_not_found hide(@complaint, as: @foreign_admin)
    assert_not_found restore(@complaint, as: @foreign_admin)
    assert_not_found gql(GraphqlHelpers::ADMIN_COMPLAINT_QUERY, { id: @complaint.id.to_s }, as: @foreign_admin)
    listed = gql(GraphqlHelpers::ADMIN_COMPLAINTS_QUERY, {}, as: @foreign_admin).dig("data", "adminComplaints", "nodes")
    assert_equal [ @foreign_complaint.id.to_s ], listed.map { |node| node["id"] }
    assert_equal before, complaint_state
  end

  test "the community cannot be chosen through an extra argument" do
    query = GraphqlHelpers::HIDE_COMPLAINT_MUTATION.sub("$reason: String!)", "$reason: String!, $buildingId: ID)")
                                                   .sub("reason: $reason)", "reason: $reason, buildingId: $buildingId)")
    body = graphql_post(query, variables: { complaintId: @complaint.id.to_s, reason: "Spam", buildingId: @building.id.to_s }, token: token_for(@admin))

    assert_nil body["data"]
    assert_not_empty body["errors"]
    assert_nil @complaint.reload.hidden_at
  end

  test "a hidden complaint is invisible to every non-administrative contract" do
    hide(@complaint)

    list = graphql_post(GraphqlHelpers::COMPLAINTS_QUERY, token: token_for(@resident)).dig("data", "complaints", "nodes")
    detail = graphql_post(GraphqlHelpers::COMPLAINT_QUERY, variables: { id: @complaint.id.to_s }, token: token_for(@admin))
    support = graphql_post(GraphqlHelpers::SUPPORT_COMPLAINT_MUTATION, variables: { complaintId: @complaint.id.to_s }, token: token_for(@supporter))

    assert_empty list
    assert_not_found detail
    assert_not_found support
    assert_equal [], graphql_post(GraphqlHelpers::COMPLAINTS_QUERY, token: token_for(@admin)).dig("data", "complaints", "nodes")
  end
end
