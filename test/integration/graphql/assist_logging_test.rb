require "test_helper"

# The text typed by a resident is free text: it must not reach the HTTP or SQL logs.
class GraphqlAssistLoggingTest < ActionDispatch::IntegrationTest
  MARKER = "marcador-privado-4417".freeze

  setup do
    @building = create_building
    @category = create_category(keywords: [ "goteras" ])
    @user = create_user(building: @building)
    create_complaint(user: @user, category: @category, title: "Goteras #{MARKER}", description: "Detalle")
    @token = issue_session(@user).last
    @log = StringIO.new
    @test_logger = ActiveSupport::Logger.new(@log)
    Rails.logger.broadcast_to(@test_logger)
  end

  teardown do
    Rails.logger.stop_broadcasting_to(@test_logger)
  end

  test "similarComplaints keeps the text out of the logs, with variables and with literals" do
    body = graphql_post(GraphqlHelpers::SIMILAR_COMPLAINTS_QUERY, variables: { text: "goteras #{MARKER}" }, token: @token)
    literal = graphql_post("query { similarComplaints(text: \"goteras #{MARKER}\") { nodes { id } } }", token: @token)

    assert_equal 1, body.dig("data", "similarComplaints", "nodes").size, "the query really ran"
    assert_equal 1, literal.dig("data", "similarComplaints", "nodes").size
    assert_includes @log.string, "POST \"/graphql\"", "the request itself is logged"
    assert_not_includes @log.string, MARKER
    assert_not_includes @log.string, "goter", "not even its stems are logged"
  end

  test "suggestedCategory keeps the text out of the logs" do
    body = graphql_post(GraphqlHelpers::SUGGESTED_CATEGORY_QUERY, variables: { text: "goteras #{MARKER}" }, token: @token)
    graphql_post("query { suggestedCategory(text: \"goteras #{MARKER}\") { id } }", token: @token)

    assert_equal @category.id.to_s, body.dig("data", "suggestedCategory", "id")
    assert_not_includes @log.string, MARKER
  end

  test "validation failures do not echo the text" do
    body = graphql_post(GraphqlHelpers::SIMILAR_COMPLAINTS_QUERY, variables: { text: "#{MARKER} #{'a' * 2200}" }, token: @token)

    assert_equal [ "VALIDATION_ERROR" ], error_codes(body)
    assert_not_includes response.body, MARKER
    assert_not_includes @log.string, MARKER
  end

  test "SQL logging works again after the protected queries" do
    graphql_post(GraphqlHelpers::SIMILAR_COMPLAINTS_QUERY, variables: { text: "goteras" }, token: @token)
    Complaint.where(title: "visible-lookup-value").load

    assert_includes @log.string, "visible-lookup-value"
  end
end
