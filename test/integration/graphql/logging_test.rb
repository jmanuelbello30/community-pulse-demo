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

  test "the digest stays out of the log and the level is restored when the protected block raises" do
    digest = AuthToken.digest("known-plain-token-31")
    level = ActiveRecord::Base.logger.level

    assert_raises(RuntimeError) do
      AuthToken.without_sql_logging do
        AuthToken.where(token_digest: digest).load
        raise "failure inside the protected block"
      end
    end

    assert_equal level, ActiveRecord::Base.logger.level
    assert_not_includes @log.string, digest
    AuthToken.where(token_digest: "visible-lookup-value").load
    assert_includes @log.string, "visible-lookup-value", "SQL logging works again after the failure"
  end

  test "a failed session issue restores the logger level" do
    level = ActiveRecord::Base.logger.level

    assert_raises(ActiveRecord::RecordInvalid) { AuthToken.issue_for(nil) }

    assert_equal level, ActiveRecord::Base.logger.level
    assert_predicate ActiveRecord::Base.logger, :debug?
  end

  test "silencing is local to the thread that runs the block" do
    inside = Thread::Queue.new
    release = Thread::Queue.new
    silenced = Thread.new do
      AuthToken.without_sql_logging do
        ActiveRecord::Base.logger.info "marker-from-silenced-thread"
        inside << true
        release.pop(timeout: 10)
      end
    end
    assert inside.pop(timeout: 10), "the silenced thread did not start"

    ActiveRecord::Base.logger.info "marker-from-other-thread"
    release << true
    assert silenced.join(10)

    assert_includes @log.string, "marker-from-other-thread"
    assert_not_includes @log.string, "marker-from-silenced-thread"
  ensure
    release&.close
    silenced&.kill unless silenced&.join(1)
  end

  test "without a logger the block still runs and returns its value" do
    original = ActiveRecord::Base.logger
    ActiveRecord::Base.logger = nil

    assert_equal :result, AuthToken.without_sql_logging { :result }
  ensure
    ActiveRecord::Base.logger = original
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
