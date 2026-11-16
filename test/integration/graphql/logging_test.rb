require "test_helper"

class GraphqlLoggingTest < ActionDispatch::IntegrationTest
  PASSWORD = "s3cret-Pass-123".freeze
  EMAIL = "ana.logging@example.com".freeze

  setup do
    @building = create_building
    @user = create_user(building: @building, email: EMAIL, password: PASSWORD)
    @log = StringIO.new
    @test_logger = ActiveSupport::Logger.new(@log)
    Rails.logger.broadcast_to(@test_logger)
  end

  teardown do
    Rails.logger.stop_broadcasting_to(@test_logger)
  end

  test "sign in with variables does not log credentials or the issued token" do
    body = sign_in_via_graphql(email: EMAIL, password: PASSWORD)
    token = body.dig("data", "signIn", "token")

    assert_logged_request
    assert_not_logged PASSWORD, token, AuthToken.digest(token)
  end

  test "sign in with literal credentials does not log them" do
    query = "mutation { signIn(email: \"#{EMAIL}\", password: \"#{PASSWORD}\") { token } }"
    token = graphql_post(query).dig("data", "signIn", "token")

    assert token.present?
    assert_logged_request
    assert_not_logged PASSWORD, token, AuthToken.digest(token)
  end

  test "failed sign in does not log the attempted credentials" do
    graphql_post(GraphqlHelpers::SIGN_IN_MUTATION, variables: { email: EMAIL, password: "wrong-attempt-77" })
    graphql_post("mutation { signIn(email: \"#{EMAIL}\", password: \"literal-attempt-88\") { token } }")

    assert_logged_request
    assert_not_logged "wrong-attempt-77", "literal-attempt-88"
  end

  test "authenticated requests do not log the bearer token or its digest" do
    auth_token, plain_token = issue_session(@user)

    graphql_post(GraphqlHelpers::ME_QUERY, token: plain_token)
    graphql_post(GraphqlHelpers::SIGN_OUT_MUTATION, token: plain_token)

    assert_logged_request
    assert_not_logged plain_token, auth_token.token_digest
  end

  test "invalid variables JSON is rejected without echoing its content" do
    body = graphql_post(GraphqlHelpers::SIGN_IN_MUTATION, variables: "{\"password\": \"leaky-secret-9\", ")

    assert_response :bad_request
    assert_equal [ "INVALID_VARIABLES" ], error_codes(body)
    assert_not_includes response.body, "leaky-secret-9"
    assert_not_logged "leaky-secret-9"
  end

  test "variables that are not an object are rejected" do
    [ [ "leaky-secret-9" ], "[\"leaky-secret-9\"]", 42 ].each do |variables|
      body = graphql_post(GraphqlHelpers::SIGN_IN_MUTATION, variables: variables)

      assert_response :bad_request
      assert_equal [ "INVALID_VARIABLES" ], error_codes(body)
      assert_not_includes response.body, "leaky-secret-9"
    end
    assert_not_logged "leaky-secret-9"
  end

  private

  # Proves the capture works, so the negative assertions are meaningful, and
  # that the request parameters were masked. The email is checked only in the
  # Parameters line: debug-level SQL legitimately contains the looked-up email.
  def assert_logged_request
    assert_includes @log.string, "Processing by GraphqlController#execute"

    parameter_lines = @log.string.lines.grep(/Parameters:/)
    assert_not_empty parameter_lines
    parameter_lines.each do |line|
      assert_includes line, "[FILTERED]"
      assert_not_includes line, EMAIL
    end
  end

  def assert_not_logged(*values)
    values.each do |value|
      assert_not_includes @log.string, value, "Expected the log not to contain a sensitive value"
    end
  end
end
