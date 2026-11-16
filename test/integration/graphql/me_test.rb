require "test_helper"

class GraphqlMeTest < ActionDispatch::IntegrationTest
  setup do
    @building = create_building(name: "Torres del Sol")
    @other_building = create_building(name: "Vista Verde")
    @resident = create_user(building: @building, name: "Ana Morales", email: "ana@example.com", unit: "4B")
    @admin = create_user(building: @other_building, name: "Lucia Herrera", email: "lucia@example.com",
                         role: :admin, unit: nil)
    @auth_token, @plain_token = issue_session(@resident)
  end

  test "returns the authenticated user and their community" do
    body = graphql_post(GraphqlHelpers::ME_QUERY, token: @plain_token)

    assert_response :ok
    assert_nil body["errors"]
    assert_equal(
      { "id" => @resident.id.to_s, "name" => "Ana Morales", "email" => "ana@example.com", "role" => "resident",
        "unit" => "4B", "building" => { "id" => @building.id.to_s, "name" => "Torres del Sol" } },
      body.dig("data", "me")
    )
  end

  test "each session returns only its own user and community" do
    _, admin_token = issue_session(@admin)

    admin_me = graphql_post(GraphqlHelpers::ME_QUERY, token: admin_token).dig("data", "me")
    resident_me = graphql_post(GraphqlHelpers::ME_QUERY, token: @plain_token).dig("data", "me")

    assert_equal [ @admin.id.to_s, "admin", "Vista Verde", nil ],
                 [ admin_me["id"], admin_me["role"], admin_me.dig("building", "name"), admin_me["unit"] ]
    assert_equal [ @resident.id.to_s, "resident", "Torres del Sol", "4B" ],
                 [ resident_me["id"], resident_me["role"], resident_me.dig("building", "name"), resident_me["unit"] ]
  end

  test "never exposes the token digest or password data" do
    body = graphql_post(GraphqlHelpers::ME_QUERY, token: @plain_token)

    assert_not_includes response.body, @auth_token.token_digest
    assert_not_includes response.body, @plain_token
    assert_not_includes response.body, @resident.password_digest
    assert_nil body["errors"]
  end

  test "rejects a request without the Authorization header" do
    assert_unauthenticated graphql_post(GraphqlHelpers::ME_QUERY)
  end

  test "rejects malformed Authorization headers" do
    [ "Basic #{@plain_token}", "Token #{@plain_token}", "Bearer", "Bearer ", "Bearer  #{@plain_token}",
      "Bearer #{@plain_token} extra", "#{@plain_token}", "Bearer #{@plain_token}!" ].each do |header|
      assert_unauthenticated graphql_post(GraphqlHelpers::ME_QUERY, headers: { "Authorization" => header })
    end
  end

  test "accepts the Bearer scheme in any letter case" do
    body = graphql_post(GraphqlHelpers::ME_QUERY, headers: { "Authorization" => "bearer #{@plain_token}" })

    assert_equal @resident.id.to_s, body.dig("data", "me", "id")
  end

  test "rejects an unknown token" do
    assert_unauthenticated graphql_post(GraphqlHelpers::ME_QUERY, token: SecureRandom.urlsafe_base64(32))
  end

  test "rejects the digest used as if it were the token" do
    assert_unauthenticated graphql_post(GraphqlHelpers::ME_QUERY, token: @auth_token.token_digest)
  end

  test "rejects an expired token" do
    @auth_token.update!(expires_at: 1.second.ago)

    assert_unauthenticated graphql_post(GraphqlHelpers::ME_QUERY, token: @plain_token)
  end

  test "a session is valid until the exact expiry instant" do
    issued_at = Time.zone.local(2026, 3, 1, 9, 0, 0)
    plain_token = travel_to(issued_at) { issue_session(@resident).last }
    expires_at = issued_at + AuthToken.session_ttl

    travel_to(expires_at - 1.second) do
      assert_equal @resident.id.to_s, graphql_post(GraphqlHelpers::ME_QUERY, token: plain_token).dig("data", "me", "id")
    end
    travel_to(expires_at) do
      assert_unauthenticated graphql_post(GraphqlHelpers::ME_QUERY, token: plain_token)
    end
    travel_to(expires_at + 1.second) do
      assert_unauthenticated graphql_post(GraphqlHelpers::ME_QUERY, token: plain_token)
    end
  end

  test "rejects aliases, fragments and nested selections without a session" do
    queries = [
      "query { first: me { id } second: me { email } }",
      "query { ...Profile } fragment Profile on Query { me { id } }",
      "query { ... on Query { me { building { name } } } }",
      "query { me { ...Fields } } fragment Fields on User { id building { id name } }",
      "query { alias_for_me: me { building { name } } }"
    ]

    queries.each do |query|
      assert_unauthenticated graphql_post(query)
    end
  end

  test "rejects the same queries with an expired session" do
    @auth_token.update!(expires_at: 1.minute.ago)

    assert_unauthenticated graphql_post("query { a: me { ...Fields } } fragment Fields on User { building { name } }",
                                        token: @plain_token)
  end

  test "resolves aliases, fragments and nested selections with a valid session" do
    body = graphql_post(
      "query { profile: me { ...Fields } } fragment Fields on User { id building { name } }",
      token: @plain_token
    )

    assert_nil body["errors"]
    assert_equal({ "id" => @resident.id.to_s, "building" => { "name" => "Torres del Sol" } }, body.dig("data", "profile"))
  end

  test "records last_used_at at most once every five minutes" do
    issued_at = Time.zone.local(2026, 3, 1, 9, 0, 0)
    plain_token, auth_token = travel_to(issued_at) do
      token, plain = issue_session(@resident)
      [ plain, token ]
    end
    assert_equal issued_at, auth_token.reload.last_used_at

    travel_to(issued_at + 4.minutes + 59.seconds) do
      graphql_post(GraphqlHelpers::ME_QUERY, token: plain_token)
      assert_equal issued_at, auth_token.reload.last_used_at
    end
    travel_to(issued_at + 5.minutes) do
      graphql_post(GraphqlHelpers::ME_QUERY, token: plain_token)
      assert_equal issued_at + 5.minutes, auth_token.reload.last_used_at
    end
    travel_to(issued_at + 6.minutes) do
      graphql_post(GraphqlHelpers::ME_QUERY, token: plain_token)
      assert_equal issued_at + 5.minutes, auth_token.reload.last_used_at
    end
  end

  test "rejected requests do not touch any session" do
    @auth_token.update!(expires_at: 1.minute.ago, last_used_at: 1.day.ago)
    last_used_at = @auth_token.reload.last_used_at

    graphql_post(GraphqlHelpers::ME_QUERY, token: @plain_token)

    assert_equal last_used_at, @auth_token.reload.last_used_at
  end
end
