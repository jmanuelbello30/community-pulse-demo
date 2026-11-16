require "test_helper"

class GraphqlSignInTest < ActionDispatch::IntegrationTest
  PASSWORD = "s3cret-Pass-123".freeze

  setup do
    @building = create_building(name: "Torres del Sol")
    @user = create_user(building: @building, name: "Ana Morales", email: "ana@example.com",
                        password: PASSWORD, unit: "4B")
  end

  test "signs in with valid credentials and returns token, expiry and basic user data" do
    body = sign_in_via_graphql(email: "ana@example.com", password: PASSWORD)

    assert_response :ok
    assert_nil body["errors"]
    payload = body.dig("data", "signIn")
    assert_match(/\A[A-Za-z0-9_-]{43}\z/, payload["token"])
    assert_in_delta 7.days.from_now.to_f, Time.iso8601(payload["expiresAt"]).to_f, 5
    assert_equal(
      { "id" => @user.id.to_s, "name" => "Ana Morales", "email" => "ana@example.com", "role" => "resident",
        "unit" => "4B", "building" => { "id" => @building.id.to_s, "name" => "Torres del Sol" } },
      payload["user"]
    )
    assert_equal 1, @user.auth_tokens.count
  end

  test "normalizes the email using the User rule" do
    body = sign_in_via_graphql(email: "  ANA@Example.COM ", password: PASSWORD)

    assert_response :ok
    assert_nil body["errors"]
    assert_equal "ana@example.com", body.dig("data", "signIn", "user", "email")
  end

  test "returns the same generic error for a wrong password and an unknown email" do
    wrong_password = sign_in_via_graphql(email: "ana@example.com", password: "wrong-password")
    unknown_email = sign_in_via_graphql(email: "nobody@example.com", password: PASSWORD)

    [ wrong_password, unknown_email ].each do |body|
      assert_nil body["data"]
      assert_equal [ "INVALID_CREDENTIALS" ], error_codes(body)
      assert_equal "Correo o contraseña incorrectos.", body["errors"].first["message"]
    end
    assert_equal 0, AuthToken.count
  end

  test "rejects blank credentials without creating a session" do
    body = sign_in_via_graphql(email: "", password: "")

    assert_response :ok
    assert_nil body["data"]
    assert_equal [ "INVALID_CREDENTIALS" ], error_codes(body)
    assert_equal 0, AuthToken.count
  end

  test "reports a validation error when arguments are missing" do
    body = graphql_post("mutation { signIn(email: \"ana@example.com\") { token } }")

    assert_response :ok
    assert_nil body["data"]
    assert_match(/password/, body["errors"].first["message"])
    assert_equal 0, AuthToken.count
  end

  test "persists only the SHA-256 digest and never the plain token" do
    body = sign_in_via_graphql(email: "ana@example.com", password: PASSWORD)
    plain_token = body.dig("data", "signIn", "token")

    auth_token = @user.auth_tokens.sole
    assert_equal Digest::SHA256.hexdigest(plain_token), auth_token.token_digest
    assert_equal 64, auth_token.token_digest.length
    assert auth_token.attributes.values.none? { |value| value.to_s.include?(plain_token) }
    assert_not AuthToken.exists?([ "token_digest = ?", plain_token ])
  end

  test "creates an independent session on every sign in" do
    first = sign_in_via_graphql(email: "ana@example.com", password: PASSWORD).dig("data", "signIn", "token")
    second = sign_in_via_graphql(email: "ana@example.com", password: PASSWORD).dig("data", "signIn", "token")

    assert_not_equal first, second
    assert_equal 2, @user.auth_tokens.count
    assert_equal 2, @user.auth_tokens.distinct.count(:token_digest)
  end

  test "uses the configured session length" do
    original = Rails.configuration.x.auth.session_ttl_days
    Rails.configuration.x.auth.session_ttl_days = "2"

    travel_to Time.zone.local(2026, 3, 1, 9, 0, 0) do
      body = sign_in_via_graphql(email: "ana@example.com", password: PASSWORD)

      assert_equal Time.zone.local(2026, 3, 3, 9, 0, 0), Time.iso8601(body.dig("data", "signIn", "expiresAt"))
    end
  ensure
    Rails.configuration.x.auth.session_ttl_days = original
  end

  test "signIn is public even when an invalid Authorization header is sent" do
    body = graphql_post(
      GraphqlHelpers::SIGN_IN_MUTATION,
      variables: { email: "ana@example.com", password: PASSWORD },
      headers: { "Authorization" => "Bearer not-a-real-token" }
    )

    assert_response :ok
    assert_nil body["errors"]
    assert body.dig("data", "signIn", "token").present?
  end

  test "signing in does not authenticate other root fields of the same operation" do
    body = graphql_post(
      "mutation { signIn(email: \"ana@example.com\", password: \"#{PASSWORD}\") { token } signOut { success } }"
    )

    assert_response :ok
    assert_nil body["data"]
    assert_equal [ "UNAUTHENTICATED" ], error_codes(body)
    assert_equal [ "signOut" ], body["errors"].first["path"]
  end
end
