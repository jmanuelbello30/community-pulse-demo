require "test_helper"

class GraphqlApprovedLanguageFilterTest < ActionDispatch::IntegrationTest
  CLEAN_TITLE = "Fuga de agua".freeze
  CLEAN_DESCRIPTION = "Hay un charco junto a la escalera".freeze
  OFFENSIVE_EXAMPLES = {
    "Hasta cuando ustedes inutiles de mierda que no sirven para nada" => "mierda",
    "Inutiles hijos de perra" => "hijos de perra",
    "Esto es una mierda" => "mierda"
  }.freeze
  VALID_EXAMPLES = [
    "La perra del vecino ladra",
    "Hay equipos inútiles en el pasillo",
    "Vi al hijo de la vecina con una perra",
    "Inútiles de mierdaza"
  ].freeze

  setup do
    @building = create_building
    @category = create_category
    @resident = create_user(building: @building)
    @token = issue_session(@resident).last
    @complaints = Complaint.where(building: @building, user: @resident)
    @incidents = ModerationIncident.where(building: @building, user: @resident)
    @sanctions = UserSanction.where(building: @building, user: @resident)
  end

  %i[title description].each do |field|
    OFFENSIVE_EXAMPLES.each do |text, term|
      test "rejects #{text.inspect} in the #{field} without publishing" do
        assert_language_rejection(field, text, term)
        assert_empty @sanctions
      end
    end

    VALID_EXAMPLES.each do |text|
      test "publishes #{text.inspect} in the #{field}" do
        body = nil
        assert_difference -> { @complaints.count }, 1 do
          assert_no_difference -> { @incidents.count } do
            body = create_via_graphql(field => text)
          end
        end

        assert_response :ok
        assert_nil body["errors"], body["errors"].inspect
        payload = body.dig("data", "createComplaint", "complaint")
        complaint = @complaints.sole
        assert_equal complaint.id.to_s, payload.fetch("id")
        assert_equal text, payload.fetch(field.to_s)
        assert_equal text, complaint.public_send(field)
        assert_equal "NEW", payload.fetch("status")
        assert_empty @sanctions
      end
    end
  end

  test "the third rejection within seven days still triggers the first temporary sanction" do
    start = Time.utc(2026, 11, 17, 15)
    OFFENSIVE_EXAMPLES.each_with_index do |(text, term), index|
      travel_to(start + index.days) do
        if index < 2
          assert_language_rejection(:title, text, term)
          assert_empty @sanctions
        else
          assert_difference -> { @sanctions.count }, 1 do
            assert_language_rejection(:description, text, term, sanction: { "endsAt" => "2026-11-22T12:00:00-03:00" })
          end
          sanction = @sanctions.sole
          assert_equal Time.current, sanction.starts_at
          assert_equal Time.current + 72.hours, sanction.ends_at
          assert_equal UserSanction::AUTOMATIC_REASON, sanction.reason

          assert_no_difference [ -> { @complaints.count }, -> { @incidents.count }, -> { @sanctions.count } ] do
            body = create_via_graphql
            assert_response :ok
            assert_nil body["data"]
            assert_equal [ "USER_SANCTIONED" ], error_codes(body)
          end
        end
      end
    end
  end

  private

  def create_via_graphql(**variables)
    graphql_post(
      GraphqlHelpers::CREATE_COMPLAINT_MUTATION,
      variables: { title: CLEAN_TITLE, description: CLEAN_DESCRIPTION, categoryId: @category.id.to_s }.merge(variables),
      token: @token
    )
  end

  def assert_language_rejection(field, text, term, sanction: nil)
    body = nil
    assert_difference -> { @incidents.count }, 1 do
      assert_no_difference [ -> { @complaints.count }, "ComplaintSupport.count", "StatusChange.count", "UsageEvent.count" ] do
        body = create_via_graphql(field => text)
      end
    end

    assert_response :ok
    assert_nil body["data"]
    assert_equal [ "INAPPROPRIATE_LANGUAGE" ], error_codes(body)
    extensions = body.fetch("errors").first.fetch("extensions")
    assert_equal({ field.to_s => [ "inappropriate_language" ] }, extensions.fetch("details"))
    sanction ? assert_equal(sanction, extensions.fetch("sanction")) : assert_nil(extensions["sanction"])

    incident = @incidents.order(:id).last
    assert_equal "complaint_#{field}", incident.context
    assert_equal [ term ], incident.flagged_terms
    assert_equal text, incident.content
  end
end
