require "test_helper"

# Regression: the resident-only rule of the complaint mutations must not leak
# into signIn and signOut, which stay available to administrators.
class GraphqlAdminSessionTest < ActionDispatch::IntegrationTest
  setup do
    @building = create_building
    @admin = create_user(building: @building, name: "Amadeo Valdivia", email: "amadeo@example.com",
                         role: :admin, password: "admin-pass-123")
  end

  test "an administrator can sign in" do
    body = sign_in_via_graphql(email: "amadeo@example.com", password: "admin-pass-123")

    assert_response :ok
    assert_nil body["errors"]
    assert_equal "admin", body.dig("data", "signIn", "user", "role")
    assert body.dig("data", "signIn", "token").present?
  end

  test "an administrator can sign out and only the current session is revoked" do
    current, current_plain = issue_session(@admin)
    other, other_plain = issue_session(@admin)

    body = graphql_post(GraphqlHelpers::SIGN_OUT_MUTATION, token: current_plain)

    assert_nil body["errors"]
    assert_equal({ "signOut" => { "success" => true } }, body["data"])
    assert_not AuthToken.exists?(current.id)
    assert AuthToken.exists?(other.id)
    assert_equal @admin.id.to_s, graphql_post(GraphqlHelpers::ME_QUERY, token: other_plain).dig("data", "me", "id")
  end

  test "an administrator can query me and the catalog" do
    _, token = issue_session(@admin)

    assert_equal "admin", graphql_post(GraphqlHelpers::ME_QUERY, token: token).dig("data", "me", "role")
    assert_nil graphql_post(GraphqlHelpers::CATEGORIES_QUERY, token: token)["errors"]
  end
end
