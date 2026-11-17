require "test_helper"

# Temporary sanctions through POST /graphql: the third rejection inside 168
# hours blocks createComplaint and supportComplaint; reads and sessions stay.
class GraphqlUserSanctionTest < ActionDispatch::IntegrationTest
  OFFENSIVE = "El vecino es un idiota".freeze
  T0 = Time.utc(2026, 11, 17, 15, 0, 0) # 12:00 in Santiago (UTC-3 since September)
  ME_SANCTION_QUERY = "query { me { id activeSanction { startsAt endsAt } } }".freeze
  SIGN_IN_SANCTION_MUTATION = <<~GRAPHQL.freeze
    mutation($email: String!, $password: String!) {
      signIn(email: $email, password: $password) { token user { id activeSanction { startsAt endsAt } } }
    }
  GRAPHQL
  PASSWORD = "clave-de-prueba-123".freeze

  setup do
    @building = create_building(name: "Torres del Sol")
    @other_building = create_building(name: "Vista Verde")
    @category = create_category
    @resident = create_user(building: @building, name: "Rita Residente", unit: "PH-101", password: PASSWORD)
    @other_resident = create_user(building: @building)
    @admin = create_user(building: @building, role: :admin)
    @foreign_resident = create_user(building: @other_building)
    @tokens = [ @resident, @other_resident, @admin, @foreign_resident ].to_h { |user| [ user.id, issue_session(user).last ] }
    @target = create_published_complaint(user: @other_resident, category: @category, title: "Ascensor detenido")
    travel_to T0
  end

  def create_via_graphql(user = @resident, **variables)
    graphql_post(
      GraphqlHelpers::CREATE_COMPLAINT_MUTATION,
      variables: { title: "Fuga de agua", description: "Hay un charco", categoryId: @category.id.to_s }.merge(variables),
      token: @tokens[user.id]
    )
  end

  def support_via_graphql(complaint_id, user = @resident)
    graphql_post(GraphqlHelpers::SUPPORT_COMPLAINT_MUTATION, variables: { complaintId: complaint_id.to_s }, token: @tokens[user.id])
  end

  def sanction!(user = @resident, starts_at: Time.current, hours: 72, **attrs)
    create_user_sanction(
      user: user, starts_at: starts_at, ends_at: starts_at + hours.hours,
      reason: UserSanction::AUTOMATIC_REASON, **attrs
    )
  end

  def written_state
    [ Complaint.count, ComplaintSupport.count, Complaint.sum(:supports_count), StatusChange.count, UsageEvent.count,
      ModerationIncident.count, UserSanction.count ]
  end

  def assert_sanctioned(body, ends_at_iso)
    assert_response :ok
    assert_nil body["data"]
    assert_equal [ "USER_SANCTIONED" ], error_codes(body)
    assert_equal({ "endsAt" => ends_at_iso }, body["errors"].first.dig("extensions", "details"))
  end

  # --- the third rejection -------------------------------------------------------

  test "two rejections report only INAPPROPRIATE_LANGUAGE and the third also reports the sanction" do
    2.times do
      body = create_via_graphql(description: OFFENSIVE)
      assert_equal [ "INAPPROPRIATE_LANGUAGE" ], error_codes(body)
      assert_nil body["errors"].first["extensions"]["sanction"]
      assert_no_match(/sanción/, body["errors"].first["message"])
    end
    assert_equal 0, UserSanction.count

    body = create_via_graphql(description: OFFENSIVE)

    error = body["errors"].first
    assert_equal "INAPPROPRIATE_LANGUAGE", error["extensions"]["code"]
    assert_equal({ "description" => [ "inappropriate_language" ] }, error["extensions"]["details"])
    assert_equal({ "endsAt" => "2026-11-20T12:00:00-03:00" }, error["extensions"]["sanction"])
    assert_equal "Tu reclamo contiene lenguaje inapropiado. Revisa el título y la descripción y vuelve a intentarlo. " \
                 "Como alcanzaste 3 intentos en 7 días, no podrás crear ni apoyar reclamos hasta el 20 de noviembre de 2026, 12:00 (hora de Santiago).",
      error["message"]
    assert_not_includes body.to_json, "idiota"
    sanction = UserSanction.sole
    assert_equal [ @resident.id, 3 ], [ sanction.user_id, ModerationIncident.count ]
  end

  test "a repeat offence lasts 120 hours" do
    3.times { create_via_graphql(description: OFFENSIVE) }
    travel_to UserSanction.sole.ends_at

    body = nil
    3.times { body = create_via_graphql(description: OFFENSIVE) }

    # 20 Nov 12:00 -03:00 + 120 hours = 25 Nov 12:00 -03:00
    assert_equal "2026-11-25T12:00:00-03:00", body["errors"].first.dig("extensions", "sanction", "endsAt")
  end

  # --- blocked writes -------------------------------------------------------------

  test "a sanctioned user cannot create complaints, even clean ones, and nothing is written" do
    sanction!
    before = written_state

    [ {}, { description: OFFENSIVE }, { anonymous: true } ].each do |variables|
      assert_sanctioned create_via_graphql(**variables), "2026-11-20T12:00:00-03:00"
    end

    assert_equal before, written_state
  end

  test "the message is complete, in Spanish and has a readable local date" do
    sanction!

    error = create_via_graphql["errors"].first

    assert_equal "Tu cuenta tiene una sanción temporal hasta el 20 de noviembre de 2026, 12:00 (hora de Santiago). " \
                 "Puedes consultar reclamos, pero no crear ni apoyar reclamos hasta entonces.", error["message"]
    assert_not_includes error["message"], "hasta el ."
    assert_not_includes error["message"], "hasta el  "
  end

  test "a sanctioned user cannot support and nothing is written" do
    sanction!
    before = written_state

    assert_sanctioned support_via_graphql(@target.id), "2026-11-20T12:00:00-03:00"

    assert_equal before, written_state
    assert_empty ComplaintSupport.where(user_id: @resident.id)
  end

  test "repeating a support made earlier is also rejected and keeps the support and the counter" do
    assert_nil support_via_graphql(@target.id)["errors"]
    sanction!
    before = written_state

    assert_sanctioned support_via_graphql(@target.id), "2026-11-20T12:00:00-03:00"

    assert_equal before, written_state
    assert_equal [ @other_resident.id, @resident.id ].sort, ComplaintSupport.where(complaint_id: @target.id).pluck(:user_id).sort
    assert_equal 2, @target.reload.supports_count
  end

  test "a hidden, foreign or missing complaint gives the sanctioned user the same answer as a visible one" do
    sanction!
    hidden = create_published_complaint(user: @other_resident, category: @category, title: "Oculto")
    Complaint.hide!(complaint_id: hidden.id, reason: "Motivo", by: @admin)
    foreign = create_published_complaint(user: @foreign_resident, category: @category, title: "Ajeno")

    bodies = [ @target.id, hidden.id, foreign.id, 9_999_999 ].map { |id| support_via_graphql(id) }

    assert_equal 1, bodies.map(&:to_json).uniq.size, "the answer never depends on the complaint"
    assert_sanctioned bodies.first, "2026-11-20T12:00:00-03:00"
  end

  test "without a sanction hidden and foreign complaints are still NOT_FOUND and a malformed id too" do
    hidden = create_published_complaint(user: @other_resident, category: @category, title: "Oculto")
    Complaint.hide!(complaint_id: hidden.id, reason: "Motivo", by: @admin)
    foreign = create_published_complaint(user: @foreign_resident, category: @category, title: "Ajeno")

    [ hidden.id, foreign.id, 9_999_999, "no-es-un-id" ].each do |id|
      assert_equal [ "NOT_FOUND" ], error_codes(support_via_graphql(id))
    end
    sanction!
    assert_equal [ "NOT_FOUND" ], error_codes(support_via_graphql("no-es-un-id")), "a malformed id is rejected before any data is read"
  end

  test "the order of checks: role, then validation, then sanction, then daily limit" do
    sanction!(@admin)
    assert_equal [ "FORBIDDEN" ], error_codes(create_via_graphql(@admin)), "role first"
    assert_equal [ "FORBIDDEN" ], error_codes(support_via_graphql(@target.id, @admin))

    sanction!
    assert_equal [ "VALIDATION_ERROR" ], error_codes(create_via_graphql(title: "  ")), "validation before the sanction"
    assert_equal [ "VALIDATION_ERROR" ], error_codes(create_via_graphql(categoryId: "0"))

    Complaint::DAILY_LIMIT.times { |index| create_published_complaint(user: @resident, category: @category, title: "Existing #{index}") }
    assert_equal [ "USER_SANCTIONED" ], error_codes(create_via_graphql), "the sanction before the daily limit"
    assert_equal 0, ModerationIncident.count
  end

  test "an exhausted daily limit without a sanction still records no incident" do
    Complaint::DAILY_LIMIT.times { |index| create_published_complaint(user: @resident, category: @category, title: "Existing #{index}") }

    3.times { assert_equal [ "DAILY_LIMIT_REACHED" ], error_codes(create_via_graphql(description: OFFENSIVE)) }

    assert_equal [ 0, 0 ], [ ModerationIncident.count, UserSanction.count ]
  end

  # --- time ----------------------------------------------------------------------

  test "the block ends exactly at ends_at" do
    sanction = sanction!

    travel_to sanction.ends_at - 1.second
    assert_equal [ "USER_SANCTIONED" ], error_codes(create_via_graphql)
    assert_equal [ "USER_SANCTIONED" ], error_codes(support_via_graphql(@target.id))

    travel_to sanction.ends_at
    assert_nil create_via_graphql["errors"]
    assert_nil support_via_graphql(@target.id)["errors"]
  end

  test "a lifted sanction no longer blocks" do
    sanction!(lifted_at: Time.current)

    assert_nil create_via_graphql["errors"]
  end

  test "an expired sanction of another user or community never blocks anyone else" do
    sanction!(@other_resident)
    sanction!(@foreign_resident)

    assert_nil create_via_graphql["errors"]
    assert_nil support_via_graphql(@target.id)["errors"]
  end

  # --- reads and sessions stay available -------------------------------------------

  test "reads, help queries and sessions work during the sanction" do
    sanction!
    token = @tokens[@resident.id]

    [ GraphqlHelpers::ME_QUERY, GraphqlHelpers::CATEGORIES_QUERY ].each do |query|
      assert_nil graphql_post(query, token: token)["errors"]
    end
    assert_nil graphql_post(GraphqlHelpers::COMPLAINTS_QUERY, variables: {}, token: token)["errors"]
    assert_nil graphql_post(GraphqlHelpers::COMPLAINT_QUERY, variables: { id: @target.id.to_s }, token: token)["errors"]
    assert_nil graphql_post(GraphqlHelpers::SUGGESTED_CATEGORY_QUERY, variables: { text: "ascensor" }, token: token)["errors"]
    assert_nil graphql_post(GraphqlHelpers::SIMILAR_COMPLAINTS_QUERY, variables: { text: "ascensor detenido" }, token: token)["errors"]
    assert_nil sign_in_via_graphql(email: @resident.email, password: PASSWORD)["errors"]
    assert_equal true, graphql_post(GraphqlHelpers::SIGN_OUT_MUTATION, token: token).dig("data", "signOut", "success")
    assert_equal 0, ModerationIncident.count
  end

  test "an administrator keeps managing complaints" do
    assert_nil graphql_post(GraphqlHelpers::HIDE_COMPLAINT_MUTATION, variables: { complaintId: @target.id.to_s, reason: "Motivo" }, token: @tokens[@admin.id])["errors"]
  end

  # --- activeSanction -------------------------------------------------------------

  test "me shows the own active sanction with explicit time zones" do
    sanction!

    body = graphql_post(ME_SANCTION_QUERY, token: @tokens[@resident.id])

    assert_equal({ "startsAt" => "2026-11-17T12:00:00-03:00", "endsAt" => "2026-11-20T12:00:00-03:00" }, body.dig("data", "me", "activeSanction"))
  end

  test "me shows null without a sanction, when expired, lifted or only of someone else" do
    sanction!(@other_resident)
    sanction!(@admin, starts_at: T0 - 5.days)
    assert_nil graphql_post(ME_SANCTION_QUERY, token: @tokens[@resident.id]).dig("data", "me", "activeSanction")

    sanction!(starts_at: T0 - 5.days)
    assert_nil graphql_post(ME_SANCTION_QUERY, token: @tokens[@resident.id]).dig("data", "me", "activeSanction"), "expired"

    UserSanction.where(user_id: @resident.id).delete_all
    sanction!(lifted_at: T0)
    assert_nil graphql_post(ME_SANCTION_QUERY, token: @tokens[@resident.id]).dig("data", "me", "activeSanction"), "lifted"
  end

  test "me exposes the effective end of a sanction lifted ahead of its own end" do
    sanction!(lifted_at: T0 + 1.hour)

    body = graphql_post(ME_SANCTION_QUERY, token: @tokens[@resident.id])
    assert_nil body["errors"]
    assert_equal "2026-11-17T13:00:00-03:00", body.dig("data", "me", "activeSanction", "endsAt")

    travel_to T0 + 1.hour
    assert_nil graphql_post(ME_SANCTION_QUERY, token: @tokens[@resident.id]).dig("data", "me", "activeSanction")
  end

  test "me alone never creates or extends sanctions" do
    3.times { create_moderation_incident(user: @resident, created_at: T0 - 1.hour) }

    graphql_post(ME_SANCTION_QUERY, token: @tokens[@resident.id])

    assert_equal 0, UserSanction.count
  end

  test "signIn returns the own activeSanction without an Authorization header" do
    sanction!

    body = sign_in_via_graphql(email: @resident.email, password: PASSWORD) # no token
    assert_nil body["errors"]
    assert_equal "Rita Residente", body.dig("data", "signIn", "user", "name") if body.dig("data", "signIn", "user", "name")

    body = graphql_post(SIGN_IN_SANCTION_MUTATION, variables: { email: @resident.email, password: PASSWORD })

    assert_nil body["errors"]
    assert_equal({ "startsAt" => "2026-11-17T12:00:00-03:00", "endsAt" => "2026-11-20T12:00:00-03:00" }, body.dig("data", "signIn", "user", "activeSanction"))
  end

  test "signIn of a user without sanction returns null" do
    sanction!(@other_resident)

    body = graphql_post(SIGN_IN_SANCTION_MUTATION, variables: { email: @resident.email, password: PASSWORD })

    assert_nil body["errors"]
    assert_nil body.dig("data", "signIn", "user", "activeSanction")
  end

  test "signing in does not authenticate the other fields of the same operation" do
    sanction!

    body = graphql_post(<<~GRAPHQL, variables: { email: @resident.email, password: PASSWORD, complaintId: @target.id.to_s })
      mutation($email: String!, $password: String!, $complaintId: ID!) {
        signIn(email: $email, password: $password) { user { activeSanction { endsAt } } }
        supportComplaint(complaintId: $complaintId) { complaint { id } }
      }
    GRAPHQL

    assert_equal "2026-11-20T12:00:00-03:00", body.dig("data", "signIn", "user", "activeSanction", "endsAt") if body["data"]
    assert_equal [ "UNAUTHENTICATED" ], error_codes(body)
    assert_equal 0, ComplaintSupport.where(user_id: @resident.id).count
  end

  test "a failed signIn reveals no sanction and a session of one user cannot read another's" do
    sanction!

    body = graphql_post(SIGN_IN_SANCTION_MUTATION, variables: { email: @resident.email, password: "otra-clave-incorrecta" })
    assert_equal [ "INVALID_CREDENTIALS" ], error_codes(body)
    assert_not_includes body.to_json, "endsAt"

    other = graphql_post(ME_SANCTION_QUERY, token: @tokens[@other_resident.id])
    assert_nil other.dig("data", "me", "activeSanction")
    assert_equal @other_resident.id.to_s, other.dig("data", "me", "id")
  end

  test "the resolver refuses any user that is not the authenticated identity" do
    sanction!
    query = GraphQL::Query.new(CommunityPulseSchema, "{ __typename }", context: { current_user: @other_resident })
    type = Types::UserType.send(:new, @resident, query.context)

    assert_nil type.active_sanction
    assert_nil Types::UserType.send(:new, @other_resident, query.context).active_sanction, "no sanction of its own"
  end

  test "users and sanctions are reachable only through me and signIn" do
    holders = CommunityPulseSchema.types.values.select { |type| type.respond_to?(:fields) }.flat_map do |type|
      type.fields.values.filter_map { |field| "#{type.graphql_name}.#{field.graphql_name}" if field.type.unwrap.graphql_name == "User" }
    end
    sanction_holders = CommunityPulseSchema.types.values.select { |type| type.respond_to?(:fields) }.flat_map do |type|
      type.fields.values.filter_map { |field| "#{type.graphql_name}.#{field.graphql_name}" if field.type.unwrap.graphql_name == "ActiveSanction" }
    end

    assert_equal [ "Query.me", "SignInPayload.user" ].sort, holders.sort
    assert_equal [ "User.activeSanction" ], sanction_holders
    assert_equal [ "endsAt", "startsAt" ], CommunityPulseSchema.types["ActiveSanction"].fields.keys.sort
    assert_equal [], CommunityPulseSchema.types.keys.grep(/incident|sanctionadmin/i)
  end

  # --- anonymity and previous data ---------------------------------------------------

  test "the anonymity of a sanctioned author is kept for residents and administrators" do
    anonymous = create_published_complaint(user: @resident, category: @category, title: "Anónimo", anonymous: true)
    sanction!

    assert_nil graphql_post(GraphqlHelpers::COMPLAINT_QUERY, variables: { id: anonymous.id.to_s }, token: @tokens[@other_resident.id]).dig("data", "complaint", "author")
    admin_body = graphql_post(GraphqlHelpers::ADMIN_COMPLAINT_QUERY, variables: { id: anonymous.id.to_s }, token: @tokens[@admin.id])
    assert_not_includes admin_body.to_json, "Rita Residente"
    assert_not_includes admin_body.to_json, "PH-101"
    assert_not_includes support_via_graphql(anonymous.id, @other_resident).to_json, "Rita"
  end

  test "supports and complaints made before the sanction are kept" do
    mine = create_published_complaint(user: @resident, category: @category, title: "Mío")
    assert_nil support_via_graphql(@target.id)["errors"]

    sanction!
    create_via_graphql
    support_via_graphql(@target.id)

    assert_equal [ 1, 2 ], [ Complaint.find(mine.id).supports_count, @target.reload.supports_count ]
    assert_equal 2, ComplaintSupport.where(user_id: @resident.id).count
  end

  test "the demo seeds create no sanctions and are idempotent" do
    [ StatusChange, ComplaintSupport, Complaint, ModerationIncident, UserSanction, UsageEvent, AuthToken, User, Building, Category ].each(&:delete_all)

    2.times { Rails.application.load_seed }

    assert_equal 0, UserSanction.count
    assert_equal 0, ModerationIncident.count
    ana = User.find_by!(email: "ana.morales@demo.example")
    assert_nil graphql_post(ME_SANCTION_QUERY, token: issue_session(ana).last).dig("data", "me", "activeSanction")
  end
end
