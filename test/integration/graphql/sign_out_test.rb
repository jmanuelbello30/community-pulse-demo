require "test_helper"

class GraphqlSignOutTest < ActionDispatch::IntegrationTest
  setup do
    @building = create_building
    @user = create_user(building: @building, email: "ana@example.com")
    @other_user = create_user(building: @building, email: "bruno@example.com")
    @current_token, @current_plain = issue_session(@user)
    @second_token, @second_plain = issue_session(@user)
    @other_user_token, @other_user_plain = issue_session(@other_user)
  end

  test "revokes only the current session" do
    body = graphql_post(GraphqlHelpers::SIGN_OUT_MUTATION, token: @current_plain)

    assert_response :ok
    assert_nil body["errors"]
    assert_equal({ "signOut" => { "success" => true } }, body["data"])
    assert_not AuthToken.exists?(@current_token.id)
    assert AuthToken.exists?(@second_token.id)
    assert AuthToken.exists?(@other_user_token.id)
  end

  test "the revoked token is rejected on the next request while other sessions keep working" do
    graphql_post(GraphqlHelpers::SIGN_OUT_MUTATION, token: @current_plain)

    assert_unauthenticated graphql_post(GraphqlHelpers::ME_QUERY, token: @current_plain)
    assert_equal @user.id.to_s, graphql_post(GraphqlHelpers::ME_QUERY, token: @second_plain).dig("data", "me", "id")
    assert_equal @other_user.id.to_s, graphql_post(GraphqlHelpers::ME_QUERY, token: @other_user_plain).dig("data", "me", "id")
  end

  test "signing out twice with the same token fails the second time" do
    graphql_post(GraphqlHelpers::SIGN_OUT_MUTATION, token: @current_plain)

    assert_unauthenticated graphql_post(GraphqlHelpers::SIGN_OUT_MUTATION, token: @current_plain)
    assert_equal 2, AuthToken.count
  end

  test "requires a valid session and deletes nothing without one" do
    assert_no_difference "AuthToken.count" do
      assert_unauthenticated graphql_post(GraphqlHelpers::SIGN_OUT_MUTATION)
      assert_unauthenticated graphql_post(GraphqlHelpers::SIGN_OUT_MUTATION, token: "unknown-token")
      assert_unauthenticated graphql_post(GraphqlHelpers::SIGN_OUT_MUTATION, headers: { "Authorization" => "Basic abc" })
    end
  end

  test "an expired session cannot sign out and is left untouched" do
    @current_token.update!(expires_at: 1.second.ago)

    assert_no_difference "AuthToken.count" do
      assert_unauthenticated graphql_post(GraphqlHelpers::SIGN_OUT_MUTATION, token: @current_plain)
    end
  end

  test "a second protected operation in the same mutation cannot reuse the revoked session" do
    body = graphql_post("mutation { first: signOut { success } second: signOut { success } }", token: @current_plain)

    assert_response :ok
    assert_nil body["data"]
    assert_equal [ "UNAUTHENTICATED" ], error_codes(body)
    assert_equal [ "second" ], body["errors"].first["path"]
    assert_not AuthToken.exists?(@current_token.id)
    assert AuthToken.exists?(@second_token.id)
  end

  test "revocation is not undone by a later last_used_at update" do
    @current_token.update!(last_used_at: 1.day.ago)
    stale_token = AuthToken.find(@current_token.id)

    graphql_post(GraphqlHelpers::SIGN_OUT_MUTATION, token: @current_plain)

    assert_equal false, stale_token.touch_last_used!
    assert_not AuthToken.exists?(@current_token.id)
  end
end
