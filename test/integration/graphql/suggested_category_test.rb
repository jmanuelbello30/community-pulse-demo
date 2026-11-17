require "test_helper"

class GraphqlSuggestedCategoryTest < ActionDispatch::IntegrationTest
  setup do
    Category.delete_all
    @water = create_category(name: "Agua", slug: "agua", keywords: %w[agua fuga gotera])
    @lift = create_category(name: "Ascensores", slug: "ascensores", keywords: %w[ascensor atascado])
    @building = create_building
    @other_building = create_building(name: "Vista Verde")
    @resident = create_user(building: @building)
    @admin = create_user(building: @building, role: :admin)
    @foreign_resident = create_user(building: @other_building)
  end

  def suggest(text, user: @resident)
    graphql_post(GraphqlHelpers::SUGGESTED_CATEGORY_QUERY, variables: { text: text }, token: issue_session(user).last)
  end

  # The field is nullable, so a failed resolution reports its error next to
  # `suggestedCategory: null` instead of nulling the whole data.
  def assert_error_only(body, code)
    assert_response :ok
    assert_equal({ "suggestedCategory" => nil }, body["data"])
    assert_equal [ code ], error_codes(body)
  end

  test "requires authentication, also before validating the text" do
    [ "fuga de agua", "", "   " ].each do |text|
      body = graphql_post(GraphqlHelpers::SUGGESTED_CATEGORY_QUERY, variables: { text: text })

      assert_error_only body, "UNAUTHENTICATED"
      assert_equal "Debes iniciar sesión para continuar.", body["errors"].first["message"]
    end
  end

  test "residents and administrators get the suggested category" do
    [ @resident, @admin, @foreign_resident ].each do |user|
      body = suggest("Hay una FUGA de agua", user: user)

      assert_nil body["errors"]
      assert_equal({ "id" => @water.id.to_s, "name" => "Agua", "slug" => "agua" }, body.dig("data", "suggestedCategory"))
    end
  end

  test "returns null on a tie and without matches" do
    [ "agua en el ascensor", "nada que ver", "!!! ???", "el de la" ].each do |text|
      body = suggest(text)

      assert_nil body["errors"], text
      assert body["data"].key?("suggestedCategory")
      assert_nil body.dig("data", "suggestedCategory"), text
    end
  end

  test "keywords are not exposed" do
    body = graphql_post("query { suggestedCategory(text: \"agua\") { keywords } }", token: issue_session(@resident).last)

    assert_nil body["data"]
    assert_match(/Field 'keywords' doesn't exist/, body["errors"].first["message"])
  end

  test "validates the text" do
    {
      "" => "blank", "   \n " => "blank", "\u0000" => "blank", " \u0000 \u0000 " => "blank",
      ("a" * 2201) => "too_long"
    }.each do |text, reason|
      body = suggest(text)

      assert_error_only body, "VALIDATION_ERROR"
      assert_equal({ "text" => [ reason ] }, body["errors"].first.dig("extensions", "details"))
      assert_equal "Los datos enviados no son válidos.", body["errors"].first["message"]
    end
  end

  test "accepts 2200 characters and a text with NUL bytes between words" do
    assert_nil suggest("fuga " + ("x" * 2195))["errors"]
    assert_equal @water.id.to_s, suggest("fu\u0000ga")["data"]["suggestedCategory"]["id"]
  end

  test "a missing text is a GraphQL type error, not a business validation" do
    body = graphql_post("query { suggestedCategory { id } }", token: issue_session(@resident).last)

    assert_nil body["data"]
    assert_match(/text/, body["errors"].first["message"])
  end

  test "writes nothing and creates no session, support or event" do
    token = issue_session(@resident).last
    counts = -> { [ Complaint.count, ComplaintSupport.count, AuthToken.count, UsageEvent.count, Category.pluck(:id, :updated_at) ] }
    before = counts.call
    writes = []
    subscriber = lambda do |*, payload|
      writes << payload[:sql] if payload[:sql].match?(/\A\s*(INSERT|UPDATE|DELETE)/i) && !payload[:sql].include?("auth_tokens")
    end

    ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") do
      graphql_post(GraphqlHelpers::SUGGESTED_CATEGORY_QUERY, variables: { text: "fuga de agua" }, token: token)
    end

    assert_equal before, counts.call
    assert_empty writes
  end

  test "createComplaint still takes an explicit category" do
    arguments = CommunityPulseSchema.mutation.fields.fetch("createComplaint").arguments

    assert_equal [ "anonymous", "categoryId", "description", "title" ], arguments.keys.sort
    assert arguments.fetch("categoryId").type.non_null?
  end
end
