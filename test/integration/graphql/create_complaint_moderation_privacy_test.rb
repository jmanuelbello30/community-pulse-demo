require "test_helper"

# Rejected text is free text: it must stay out of responses and of the HTTP and
# SQL logs, also when recording the incident fails. Runs inside the test
# transaction, so the constraint added to force the failure exists only in the
# test database and is rolled back with the test.
class GraphqlCreateComplaintModerationPrivacyTest < ActionDispatch::IntegrationTest
  MARKER = "marcador-privado-7731".freeze
  OFFENSIVE = "El vecino es un idiota #{MARKER}".freeze

  setup do
    @building = create_building
    @category = create_category
    @resident = create_user(building: @building)
    @token = issue_session(@resident).last
    @log = StringIO.new
    @test_logger = ActiveSupport::Logger.new(@log)
    Rails.logger.broadcast_to(@test_logger)
  end

  teardown do
    Rails.logger.stop_broadcasting_to(@test_logger)
  end

  def create_via_graphql(**variables)
    graphql_post(
      GraphqlHelpers::CREATE_COMPLAINT_MUTATION,
      variables: { title: "Aviso", description: "Detalle", categoryId: @category.id.to_s }.merge(variables),
      token: @token
    )
  end

  # Makes every INSERT of an incident with content fail with a database error
  # whose message includes the failing row, as PostgreSQL does.
  def make_incident_inserts_fail
    ActiveRecord::Base.connection.execute("ALTER TABLE moderation_incidents ADD CONSTRAINT test_reject_content CHECK (content IS NULL)")
  end

  def with_production_like_exception_handling
    env = Rails.application.env_config
    previous = env.values_at("action_dispatch.show_exceptions", "action_dispatch.show_detailed_exceptions")
    env["action_dispatch.show_exceptions"] = :all
    env["action_dispatch.show_detailed_exceptions"] = false
    yield
  ensure
    env["action_dispatch.show_exceptions"], env["action_dispatch.show_detailed_exceptions"] = previous
  end

  def log
    @log.string
  end

  # --- rejected text ------------------------------------------------------------

  test "a rejected text stays out of the response and the logs, with variables and with literals" do
    variables_body = create_via_graphql(description: OFFENSIVE)
    literal = graphql_post(
      "mutation { createComplaint(title: \"Aviso\", description: \"#{OFFENSIVE}\", categoryId: \"#{@category.id}\") { complaint { id } } }",
      token: @token
    )

    assert_equal [ "INAPPROPRIATE_LANGUAGE" ], error_codes(variables_body)
    assert_equal [ "INAPPROPRIATE_LANGUAGE" ], error_codes(literal)
    assert_equal 2, ModerationIncident.count
    assert_includes log, "POST \"/graphql\"", "the request itself is logged"
    assert_not_includes log, MARKER
    assert_not_includes log.downcase, "idiota"
    assert_not_includes response.body, MARKER
  end

  test "SQL logging works again after a rejection" do
    create_via_graphql(description: OFFENSIVE)
    Complaint.where(title: "visible-lookup-value").load

    assert_includes log, "visible-lookup-value"
  end

  test "an accepted text is not protected in the SQL log (documented limitation)" do
    accepted = "Texto aceptado #{MARKER}"

    assert_nil create_via_graphql(description: accepted)["errors"]

    assert_includes log, MARKER, "accepted complaints are public content and their INSERT is logged as usual"
  end

  # --- failure while recording the incident -------------------------------------------

  test "the forced failure really carries the rejected text in the database error" do
    make_incident_inserts_fail

    error = assert_raises(ActiveRecord::StatementInvalid) do
      ActiveRecord::Base.transaction(requires_new: true) do
        ModerationIncident.create!(building: @building, user: @resident, context: "complaint_description", content: MARKER)
      end
    end

    assert_includes error.message, MARKER, "otherwise the leak checks below would prove nothing"
  end

  test "a failed incident insert raises a generic error without cause and publishes nothing" do
    make_incident_inserts_fail
    level = ActiveRecord::Base.logger.level

    error = assert_raises(ModerationIncident::PersistenceError) do
      Complaint.open_for!(author: @resident, category: @category, title: "Aviso", description: OFFENSIVE)
    end

    assert_equal "Could not record the moderation incident", error.message
    assert_nil error.cause, "the original database error carries the rejected text"
    assert_not_includes error.full_message(highlight: false), MARKER
    assert_not_includes error.backtrace.join("\n"), MARKER
    assert_not_includes log, MARKER
    assert_not_includes log.downcase, "idiota"
    assert_includes log, "ModerationIncident could not be recorded (ActiveRecord::CheckViolation)", "only the class of the cause is logged"
    assert_equal level, ActiveRecord::Base.logger.level, "the logger level is restored after the failure"
    assert_equal 0, Complaint.count
    assert_equal 0, ComplaintSupport.count
    assert_equal 0, ModerationIncident.count, "the connection is still usable after the failure"
  end

  test "through POST /graphql a failed incident insert is a generic server error that leaks nothing" do
    make_incident_inserts_fail
    level = ActiveRecord::Base.logger.level

    with_production_like_exception_handling do
      post "/graphql",
        params: { query: GraphqlHelpers::CREATE_COMPLAINT_MUTATION,
                  variables: { title: "Aviso", description: OFFENSIVE, categoryId: @category.id.to_s } },
        headers: { "Authorization" => "Bearer #{@token}" }, as: :json
    end

    assert_response :internal_server_error
    assert_not_includes response.body, MARKER
    assert_not_includes response.body, "INAPPROPRIATE_LANGUAGE", "the rejection is only reported once the incident is stored"
    assert_includes log, "ModerationIncident::PersistenceError"
    assert_not_includes log, MARKER
    assert_not_includes log.downcase, "idiota"
    assert_equal level, ActiveRecord::Base.logger.level
    assert_equal 0, Complaint.count
  end
end
