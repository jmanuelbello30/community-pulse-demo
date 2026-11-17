require "test_helper"

# Language filter, rejection incidents and the daily limit of createComplaint.
class GraphqlCreateComplaintModerationTest < ActionDispatch::IntegrationTest
  CLEAN_TITLE = "Fuga de agua".freeze
  CLEAN_DESCRIPTION = "Hay un charco junto a la columna 7".freeze
  OFFENSIVE = "El vecino es un idiota".freeze
  SANTIAGO = ActiveSupport::TimeZone["America/Santiago"]

  setup do
    @building = create_building(name: "Torres del Sol")
    @other_building = create_building(name: "Vista Verde")
    @category = create_category
    @resident = create_user(building: @building, name: "Rita Residente", unit: "PH-101")
    @other_resident = create_user(building: @building)
    @admin = create_user(building: @building, role: :admin)
    @foreign_resident = create_user(building: @other_building)
    @tokens = [ @resident, @other_resident, @admin, @foreign_resident ].to_h { |user| [ user.id, issue_session(user).last ] }
  end

  def create_via_graphql(user = @resident, token: @tokens[user.id], **variables)
    graphql_post(
      GraphqlHelpers::CREATE_COMPLAINT_MUTATION,
      variables: { title: CLEAN_TITLE, description: CLEAN_DESCRIPTION, categoryId: @category.id.to_s }.merge(variables),
      token: token
    )
  end

  def written_state
    [ Complaint.count, ComplaintSupport.count, StatusChange.count, UsageEvent.count, ModerationIncident.count ]
  end

  def assert_error(body, code, details: nil)
    assert_response :ok
    assert_nil body["data"]
    assert_equal [ code ], error_codes(body)
    assert_equal details, body["errors"].first.dig("extensions", "details") unless details.nil?
  end

  def assert_unchanged
    before = written_state
    yield
    assert_equal before, written_state
  end

  def seed_today(user, count, at: Time.current)
    count.times { |index| create_published_complaint(user: user, category: @category, title: "Existing #{index}", created_at: at) }
  end

  # --- language filter -------------------------------------------------------

  test "rejects a listed expression without echoing it and without publishing anything" do
    body = nil
    assert_difference -> { ModerationIncident.count }, 1 do
      assert_no_difference [ "Complaint.count", "ComplaintSupport.count", "StatusChange.count", "UsageEvent.count" ] do
        body = create_via_graphql(description: OFFENSIVE)
      end
    end

    assert_error body, "INAPPROPRIATE_LANGUAGE", details: { "description" => [ "inappropriate_language" ] }
    assert_equal "Tu reclamo contiene lenguaje inapropiado. Revisa el título y la descripción y vuelve a intentarlo.", body["errors"].first["message"]
    assert_not_includes response.body.downcase, "idiota"
    assert_not_includes response.body, "vecino"
  end

  test "records one incident with only the data needed to review a false positive" do
    create_via_graphql(description: OFFENSIVE)

    incident = ModerationIncident.sole
    assert_equal @building.id, incident.building_id
    assert_equal @resident.id, incident.user_id
    assert_equal "complaint_description", incident.context
    assert_equal [ "idiota" ], incident.flagged_terms
    assert_equal OFFENSIVE, incident.content
  end

  test "a match in the title stores only the title" do
    body = create_via_graphql(title: "Un IDIOTA en el edificio")

    assert_error body, "INAPPROPRIATE_LANGUAGE", details: { "title" => [ "inappropriate_language" ] }
    incident = ModerationIncident.sole
    assert_equal "complaint_title", incident.context
    assert_equal "Un IDIOTA en el edificio", incident.content
  end

  test "matches in both fields and several expressions still create a single incident" do
    body = create_via_graphql(title: "Imbécil", description: "Es un idiota e IMBECIL, hijo de puta")

    assert_error body, "INAPPROPRIATE_LANGUAGE", details: { "title" => [ "inappropriate_language" ], "description" => [ "inappropriate_language" ] }
    incident = ModerationIncident.sole
    assert_equal "complaint_title_and_description", incident.context
    assert_equal [ "imbécil", "idiota", "hijo de puta" ], incident.flagged_terms
    assert_equal "title: Imbécil\ndescription: Es un idiota e IMBECIL, hijo de puta", incident.content
  end

  test "an anonymous attempt is rejected and recorded without any link to a complaint" do
    create_via_graphql(description: OFFENSIVE, anonymous: true)

    incident = ModerationIncident.sole
    assert_equal @resident.id, incident.user_id
    assert_equal 0, Complaint.count
    assert_equal [], ModerationIncident.column_names & %w[complaint_id anonymous]
  end

  test "incidents belong to the community of the author" do
    create_via_graphql(@foreign_resident, description: OFFENSIVE)

    assert_equal @other_building.id, ModerationIncident.sole.building_id
    assert_equal [], ModerationIncident.where(building_id: @building.id).to_a
  end

  test "accepts clean text of every resident and keeps the previous result" do
    [ @resident, @foreign_resident ].each do |user|
      body = create_via_graphql(user)

      assert_nil body["errors"]
      payload = body.dig("data", "createComplaint", "complaint")
      assert_equal 1, payload["supportsCount"]
      assert_equal "NEW", payload["status"]
    end
    assert_equal 0, ModerationIncident.count
  end

  test "words that merely contain a listed word are accepted" do
    body = create_via_graphql(title: "Idiotez de la administración", description: "Es una imbecilidad")

    assert_nil body["errors"]
    assert_equal 0, ModerationIncident.count
  end

  test "the administrator still gets FORBIDDEN, with no incident and no quota use" do
    assert_unchanged do
      assert_error create_via_graphql(@admin, description: OFFENSIVE), "FORBIDDEN"
      assert_error create_via_graphql(@admin), "FORBIDDEN"
    end
    assert_equal 0, Complaint.where(user_id: @admin.id).count
  end

  # --- requests that must not create incidents -------------------------------

  test "requests that are not valid never create incidents" do
    too_long = "x" * (Complaint::TITLE_MAX_LENGTH + 1)

    assert_unchanged do
      assert_unauthenticated create_via_graphql(token: nil, description: OFFENSIVE)
      assert_error create_via_graphql(title: "   ", description: OFFENSIVE), "VALIDATION_ERROR", details: { "title" => [ "blank" ] }
      assert_error create_via_graphql(title: "idiota", description: ""), "VALIDATION_ERROR", details: { "description" => [ "blank" ] }
      assert_error create_via_graphql(title: too_long, description: OFFENSIVE), "VALIDATION_ERROR", details: { "title" => [ "too_long" ] }
      assert_error create_via_graphql(description: "#{OFFENSIVE} #{'x' * Complaint::DESCRIPTION_MAX_LENGTH}"), "VALIDATION_ERROR"
      assert_error create_via_graphql(description: OFFENSIVE, categoryId: "0"), "VALIDATION_ERROR", details: { "categoryId" => [ "not_found" ] }
      assert_error create_via_graphql(description: OFFENSIVE, categoryId: "abc"), "VALIDATION_ERROR", details: { "categoryId" => [ "not_found" ] }
    end
  end

  test "an exhausted limit wins over the filter and records no incident" do
    seed_today(@resident, Complaint::DAILY_LIMIT)

    assert_unchanged do
      assert_error create_via_graphql(description: OFFENSIVE), "DAILY_LIMIT_REACHED"
    end
  end

  test "the help queries never record incidents" do
    [ GraphqlHelpers::SUGGESTED_CATEGORY_QUERY, GraphqlHelpers::SIMILAR_COMPLAINTS_QUERY ].each do |query|
      body = graphql_post(query, variables: { text: OFFENSIVE }, token: @tokens[@resident.id])

      assert_nil body["errors"]
    end
    assert_equal 0, ModerationIncident.count
  end

  # --- daily limit -----------------------------------------------------------

  test "the limit is 3 complaints per day" do
    assert_equal 3, Complaint::DAILY_LIMIT
  end

  test "allows 3 complaints and rejects the fourth without writing anything" do
    3.times do |index|
      body = create_via_graphql(title: "Reclamo #{index}")
      assert_nil body["errors"], body["errors"].inspect
    end

    body = nil
    assert_unchanged { body = create_via_graphql(title: "Reclamo extra") }

    assert_error body, "DAILY_LIMIT_REACHED"
    assert_equal "Alcanzaste el límite de 3 reclamos por día. Podrás publicar de nuevo mañana.", body["errors"].first["message"]
    details = body["errors"].first.dig("extensions", "details")
    assert_equal 3, details["limit"]
    next_midnight = SANTIAGO.local(*SANTIAGO.today.next_day.then { |date| [ date.year, date.month, date.day ] })
    assert_equal next_midnight.iso8601, details["resetsAt"]
  end

  test "hidden, resolved and anonymous complaints count towards the limit" do
    hidden = create_published_complaint(user: @resident, category: @category)
    hidden.update!(hidden_at: Time.current, hidden_by: @admin, hidden_reason: "Duplicate")
    create_published_complaint(user: @resident, category: @category, status: :resolved, resolved_at: Time.current)
    create_published_complaint(user: @resident, category: @category, anonymous: true)

    assert_error create_via_graphql, "DAILY_LIMIT_REACHED"
  end

  test "a rejected attempt does not use the quota" do
    2.times { create_via_graphql(description: OFFENSIVE) }
    assert_equal 2, ModerationIncident.count

    3.times { assert_nil create_via_graphql["errors"] }
    assert_error create_via_graphql, "DAILY_LIMIT_REACHED"
  end

  test "the limit is per user and per community" do
    seed_today(@resident, Complaint::DAILY_LIMIT)

    assert_error create_via_graphql, "DAILY_LIMIT_REACHED"
    assert_nil create_via_graphql(@other_resident)["errors"]
    assert_nil create_via_graphql(@foreign_resident)["errors"]
  end

  test "supports, reads and administrative management are not limited" do
    seed_today(@resident, Complaint::DAILY_LIMIT)
    other = create_published_complaint(user: @other_resident, category: @category)

    support = graphql_post(GraphqlHelpers::SUPPORT_COMPLAINT_MUTATION, variables: { complaintId: other.id.to_s }, token: @tokens[@resident.id])
    list = graphql_post(GraphqlHelpers::COMPLAINTS_QUERY, token: @tokens[@resident.id])
    hide = graphql_post(GraphqlHelpers::HIDE_COMPLAINT_MUTATION, variables: { complaintId: other.id.to_s, reason: "Duplicate" }, token: @tokens[@admin.id])

    [ support, list, hide ].each { |body| assert_nil body["errors"], body["errors"].inspect }
  end

  test "the day changes at midnight in America/Santiago, not in UTC" do
    midnight = SANTIAGO.local(2026, 6, 11)
    travel_to SANTIAGO.local(2026, 6, 10, 23, 59, 30) do
      seed_today(@resident, 2, at: SANTIAGO.local(2026, 6, 10, 8))
      create_published_complaint(user: @resident, category: @category, created_at: midnight - 1.second)

      assert_error create_via_graphql, "DAILY_LIMIT_REACHED"
    end
    travel_to midnight do
      assert_nil create_via_graphql["errors"], "a new calendar day starts exactly at 00:00 Santiago"
    end
  end

  test "complaints from the previous day and from tomorrow are not counted today" do
    travel_to SANTIAGO.local(2026, 6, 10, 12) do
      seed_today(@resident, 3, at: SANTIAGO.local(2026, 6, 9, 23, 59, 59))
      create_published_complaint(user: @other_resident, category: @category)

      assert_nil create_via_graphql["errors"]
    end
  end

  test "a day of 23 hours (spring forward) ends when the next local day starts" do
    # 2026-09-06 starts at 01:00 -03:00 (04:00 UTC) because local midnight does not exist.
    created = Time.utc(2026, 9, 6, 3, 59, 59) # still 2026-09-05 local
    travel_to Time.utc(2026, 9, 6, 3, 59, 59) do
      seed_today(@resident, 3, at: created)

      assert_error create_via_graphql, "DAILY_LIMIT_REACHED"
    end
    travel_to Time.utc(2026, 9, 6, 4, 0, 0) do
      assert_nil create_via_graphql["errors"]
    end
  end

  test "a day of 25 hours (fall back) lasts until 04:00 UTC" do
    # 2026-04-04 runs from 03:00 UTC on the 4th to 04:00 UTC on the 5th.
    created = Time.utc(2026, 4, 5, 3, 30) # 23:30 local, still the 4th
    travel_to Time.utc(2026, 4, 5, 3, 59, 59) do
      seed_today(@resident, 3, at: created)

      assert_error create_via_graphql, "DAILY_LIMIT_REACHED"
    end
    travel_to Time.utc(2026, 4, 5, 4, 0, 0) do
      assert_nil create_via_graphql["errors"]
    end
  end

  # --- compatibility ---------------------------------------------------------

  test "the demo seeds still work with the new rules" do
    [ StatusChange, ComplaintSupport, Complaint, ModerationIncident, UserSanction, UsageEvent, AuthToken, User, Building, Category ].each(&:delete_all)
    Rails.application.load_seed
    ana = User.find_by!(email: "ana.morales@demo.example")
    token = issue_session(ana).last
    category = Category.first

    body = graphql_post(
      GraphqlHelpers::CREATE_COMPLAINT_MUTATION,
      variables: { title: "Luz fundida en el pasillo", description: "El foco del piso 3 no enciende", categoryId: category.id.to_s },
      token: token
    )

    assert_nil body["errors"]
    assert_equal 0, ModerationIncident.count
  end

  test "incidents are not reachable through GraphQL" do
    names = CommunityPulseSchema.types.keys.map(&:downcase)

    assert_empty names.grep(/incident|moderation/)
    assert_equal [ "activesanction" ], names.grep(/sanction/), "the only sanction type is the user own ActiveSanction"
    assert_empty CommunityPulseSchema.query.fields.keys.grep(/incident|moderation/i)
    assert_empty CommunityPulseSchema.mutation.fields.keys.grep(/incident|moderation/i)
    assert_equal [ "complaint" ], CommunityPulseSchema.types.fetch("CreateComplaintPayload").fields.keys
  end
end
