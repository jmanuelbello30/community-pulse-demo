require "test_helper"
require_relative "../../support/admin_complaint_setup"

# Which actions write usage events and which never do.
class GraphqlUsageEventsTest < ActionDispatch::IntegrationTest
  include AdminComplaintSetup

  OFFENSIVE = "El vecino es un idiota".freeze
  SANTIAGO = ReportPeriod.zone

  setup do
    build_admin_world
    @target = open_complaint(author: @resident, title: "Target complaint")
    UsageEvent.delete_all # the setup actions above recorded their own events
  end

  def create_via_graphql(user = @resident, **variables)
    gql(GraphqlHelpers::CREATE_COMPLAINT_MUTATION,
      { title: "Fuga de agua", description: "Hay un charco", categoryId: @category.id.to_s }.merge(variables), as: user)
  end

  def support_via_graphql(complaint, user = @supporter)
    gql(GraphqlHelpers::SUPPORT_COMPLAINT_MUTATION, { complaintId: complaint.id.to_s }, as: user)
  end

  def events
    UsageEvent.order(:id).pluck(:event_type, :user_id, :building_id)
  end

  def assert_no_events
    assert_no_difference "UsageEvent.count" do
      yield
    end
  end

  # --- successful actions -----------------------------------------------------------

  test "a published complaint records exactly one complaint_created event of its author" do
    travel_to SANTIAGO.local(2026, 11, 17, 15, 30, 12)

    body = create_via_graphql

    assert_nil body["errors"]
    assert_equal [ [ "complaint_created", @resident.id, @building.id ] ], events
    event = UsageEvent.sole
    assert_equal({}, event.metadata)
    assert_equal SANTIAGO.local(2026, 11, 17), event.created_at, "the day, not the instant"
    assert_equal 1, body.dig("data", "createComplaint", "complaint", "supportsCount"), "the first support is part of the publication"
  end

  test "an anonymous publication records the same event and no reference to the complaint" do
    body = create_via_graphql(anonymous: true)

    assert_nil body["errors"]
    assert_equal [ [ "complaint_created", @resident.id, @building.id ] ], events
    assert_equal({}, UsageEvent.sole.metadata)
    assert_equal [], UsageEvent.column_names & %w[complaint_id]
  end

  test "the author's first support is not a complaint_supported event" do
    create_via_graphql

    assert_equal [ "complaint_created" ], UsageEvent.pluck(:event_type)
  end

  test "creating two complaints records two events: createComplaint is not idempotent" do
    2.times { assert_nil create_via_graphql["errors"] }

    assert_equal [ "complaint_created", "complaint_created" ], UsageEvent.pluck(:event_type)
    assert_equal 2, Complaint.where(user_id: @resident.id).where.not(id: @target.id).count
  end

  test "a new support records one complaint_supported event and repeating it records none" do
    assert_nil support_via_graphql(@target)["errors"]
    assert_equal [ [ "complaint_supported", @supporter.id, @building.id ] ], events

    assert_no_events { assert_nil support_via_graphql(@target)["errors"] }
    assert_no_events { assert_nil support_via_graphql(@target, @resident)["errors"] } # the author repeats the initial support
    assert_equal 2, @target.reload.supports_count
  end

  test "a support to an anonymous complaint records no link with it" do
    anonymous = open_complaint(author: @resident, anonymous: true, title: "Anonymous complaint")
    UsageEvent.delete_all

    support_via_graphql(anonymous)

    assert_equal({}, UsageEvent.sole.metadata)
    assert_equal @supporter.id, UsageEvent.sole.user_id
  end

  test "the event day, the complaint and the support share the single date of the action" do
    travel_to SANTIAGO.local(2026, 6, 10, 23, 59, 59)
    create_via_graphql
    complaint = Complaint.order(:id).last
    support_via_graphql(complaint)
    travel_to SANTIAGO.local(2026, 6, 11, 0, 0, 0)
    create_via_graphql

    created_days = UsageEvent.where(event_type: "complaint_created").order(:id).pluck(:created_at)
    assert_equal [ SANTIAGO.local(2026, 6, 10), SANTIAGO.local(2026, 6, 11) ], created_days
    assert_equal SANTIAGO.local(2026, 6, 10), UsageEvent.find_by!(event_type: "complaint_supported").created_at
    assert_equal SANTIAGO.local(2026, 6, 10, 23, 59, 59), complaint.created_at
  end

  # --- actions that never record -------------------------------------------------------

  test "rejections never record events: language, daily limit, validation, role, missing and hidden complaints" do
    assert_no_events do
      assert_equal [ "INAPPROPRIATE_LANGUAGE" ], error_codes(create_via_graphql(description: OFFENSIVE))
      assert_equal [ "VALIDATION_ERROR" ], error_codes(create_via_graphql(title: "  "))
      assert_equal [ "FORBIDDEN" ], error_codes(create_via_graphql(@admin))
      assert_equal [ "FORBIDDEN" ], error_codes(support_via_graphql(@target, @admin))
      assert_equal [ "NOT_FOUND" ], error_codes(gql(GraphqlHelpers::SUPPORT_COMPLAINT_MUTATION, { complaintId: "9999999" }, as: @supporter))
      assert_equal [ "NOT_FOUND" ], error_codes(support_via_graphql(@target, @foreign_resident))
      hide(@target)
      assert_equal [ "NOT_FOUND" ], error_codes(support_via_graphql(@target))
    end
  end

  test "an exhausted daily limit records no event" do
    Complaint::DAILY_LIMIT.times { |index| create_published_complaint(user: @supporter, category: @category, title: "Mine #{index}") }

    assert_no_events { assert_equal [ "DAILY_LIMIT_REACHED" ], error_codes(create_via_graphql(@supporter)) }
  end

  test "moderation and sanctions still work and record no success event" do
    assert_no_events do
      3.times { create_via_graphql(description: OFFENSIVE) }
      assert_equal [ "USER_SANCTIONED" ], error_codes(create_via_graphql)
      assert_equal [ "USER_SANCTIONED" ], error_codes(support_via_graphql(@target, @resident))
    end
    assert_equal 1, UserSanction.where(user_id: @resident.id).count
    assert_equal 3, ModerationIncident.where(user_id: @resident.id).count
  end

  test "status changes, hiding and restoring record no events" do
    assert_no_events do
      assert_nil update_status(@target, "IN_REVIEW")["errors"]
      assert_nil update_status(@target, "RESOLVED")["errors"]
      assert_nil update_status(@target, "RESOLVED")["errors"]
      assert_nil hide(@target)["errors"]
      assert_nil gql(GraphqlHelpers::RESTORE_COMPLAINT_MUTATION, { complaintId: @target.id.to_s })["errors"]
    end
  end

  test "reads, help queries, signIn and signOut record no events" do
    @resident.update!(password: "clave-de-prueba-123")

    assert_no_events do
      gql(GraphqlHelpers::ME_QUERY, {}, as: @resident)
      gql(GraphqlHelpers::CATEGORIES_QUERY, {}, as: @resident)
      gql(GraphqlHelpers::COMPLAINTS_QUERY, {}, as: @resident)
      gql(GraphqlHelpers::SUGGESTED_CATEGORY_QUERY, { text: "techo" }, as: @resident)
      gql(GraphqlHelpers::SIMILAR_COMPLAINTS_QUERY, { text: "techo con goteras" }, as: @resident)
      gql(GraphqlHelpers::COMPLAINT_STATS_QUERY, {})
      gql(GraphqlHelpers::USAGE_STATS_QUERY, {})
      token = sign_in_via_graphql(email: @resident.email, password: "clave-de-prueba-123").dig("data", "signIn", "token")
      graphql_post(GraphqlHelpers::SIGN_OUT_MUTATION, token: token)
    end
  end

  test "the demo seeds record no events, also when seeding again" do
    [ StatusChange, ComplaintSupport, Complaint, ModerationIncident, UserSanction, UsageEvent, AuthToken, User, Building, Category ].each(&:delete_all)

    2.times { Rails.application.load_seed }

    assert_equal 0, UsageEvent.count
  end

  # --- atomicity ------------------------------------------------------------------------

  test "if the event cannot be recorded the complaint, the support and the counters are rolled back" do
    ActiveRecord::Base.connection.execute("ALTER TABLE usage_events ADD CONSTRAINT test_reject_events CHECK (false)")
    before = [ Complaint.count, ComplaintSupport.count, Complaint.sum(:supports_count), StatusChange.count ]

    assert_raises(UsageEvent::RecordingError) do
      Complaint.open_for!(author: @resident, category: @category, title: "Aviso", description: "Detalle")
    end
    error = assert_raises(UsageEvent::RecordingError) { Complaint.support!(complaint_id: @target.id, by: @supporter) }

    assert_nil error.cause
    assert_equal before, [ Complaint.count, ComplaintSupport.count, Complaint.sum(:supports_count), StatusChange.count ]
    assert_equal 1, @target.reload.supports_count
    assert_empty ComplaintSupport.where(user_id: @supporter.id)
  end

  test "through POST /graphql a failed event is a generic server error, not a validation error" do
    ActiveRecord::Base.connection.execute("ALTER TABLE usage_events ADD CONSTRAINT test_reject_events CHECK (false)")
    env = Rails.application.env_config
    previous = env.values_at("action_dispatch.show_exceptions", "action_dispatch.show_detailed_exceptions")
    env["action_dispatch.show_exceptions"] = :all
    env["action_dispatch.show_detailed_exceptions"] = false

    post "/graphql",
      params: { query: GraphqlHelpers::CREATE_COMPLAINT_MUTATION, variables: { title: "Aviso", description: "Detalle", categoryId: @category.id.to_s } },
      headers: { "Authorization" => "Bearer #{token_for(@resident)}" }, as: :json

    assert_response :internal_server_error
    assert_not_includes response.body, "VALIDATION_ERROR"
    assert_equal 1, Complaint.count
  ensure
    env["action_dispatch.show_exceptions"], env["action_dispatch.show_detailed_exceptions"] = previous
  end
end
