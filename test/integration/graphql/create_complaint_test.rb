require "test_helper"

class GraphqlCreateComplaintTest < ActionDispatch::IntegrationTest
  setup do
    @building = create_building(name: "Torres del Sol")
    @category = create_category
    @resident = create_user(building: @building, name: "Zoilo Quintanilla", unit: "PH-777", email: "zoilo@example.com")
    @admin = create_user(building: @building, name: "Amadeo Valdivia", email: "amadeo@example.com", role: :admin)
    _, @resident_token = issue_session(@resident)
    _, @admin_token = issue_session(@admin)
  end

  def create_complaint_via_graphql(token: @resident_token, **variables)
    graphql_post(
      GraphqlHelpers::CREATE_COMPLAINT_MUTATION,
      variables: { title: "Water leak", description: "The lobby floor is wet", categoryId: @category.id.to_s }.merge(variables),
      token: token
    )
  end

  def assert_nothing_written
    assert_no_difference [ "Complaint.count", "ComplaintSupport.count" ] do
      yield
    end
  end

  test "requires authentication" do
    assert_nothing_written do
      assert_unauthenticated create_complaint_via_graphql(token: nil)
    end
  end

  test "creates a complaint with the author's first support" do
    body = nil
    assert_difference [ "Complaint.count", "ComplaintSupport.count" ], 1 do
      body = create_complaint_via_graphql
    end

    assert_response :ok
    assert_nil body["errors"]
    payload = body.dig("data", "createComplaint", "complaint")
    assert_equal "Water leak", payload["title"]
    assert_equal "The lobby floor is wet", payload["description"]
    assert_equal "NEW", payload["status"]
    assert_equal false, payload["anonymous"]
    assert_equal 1, payload["supportsCount"]
    assert_equal({ "id" => @category.id.to_s, "name" => @category.name, "slug" => @category.slug }, payload["category"])
    assert_equal({ "name" => "Zoilo Quintanilla", "unit" => "PH-777" }, payload["author"])

    complaint = Complaint.find(payload["id"])
    assert_equal @resident.id, complaint.user_id
    assert_equal @building.id, complaint.building_id
    assert complaint.status_new?
    assert_equal 1, complaint.supports_count
    assert_equal [ @resident.id ], complaint.complaint_supports.pluck(:user_id)
  end

  test "anonymous complaints keep their author in the database and hide it in the response" do
    body = create_complaint_via_graphql(anonymous: true)

    assert_nil body["errors"]
    payload = body.dig("data", "createComplaint", "complaint")
    assert_equal true, payload["anonymous"]
    assert_nil payload["author"]
    assert_equal true, payload["viewerHasSupported"]
    assert_equal 1, payload["supportsCount"]
    assert_equal @resident.id, Complaint.find(payload["id"]).user_id
    %w[Zoilo Quintanilla PH-777 zoilo@example.com].each { |identity| assert_not_includes response.body, identity }
  end

  test "an explicit null for anonymous means false" do
    body = create_complaint_via_graphql(anonymous: nil)

    assert_equal false, body.dig("data", "createComplaint", "complaint", "anonymous")
  end

  test "rejects an unknown category and writes nothing" do
    assert_nothing_written do
      body = create_complaint_via_graphql(categoryId: "0")

      assert_response :ok
      assert_nil body["data"]
      assert_equal [ "VALIDATION_ERROR" ], error_codes(body)
      assert_equal({ "categoryId" => [ "not_found" ] }, body.dig("errors", 0, "extensions", "details"))
    end
  end

  test "rejects a malformed category ID instead of casting it to a real one" do
    [ "#{@category.id}abc", " #{@category.id}", "#{@category.id}.0", "abc", "-1", "" ].each do |category_id|
      assert_nothing_written do
        body = create_complaint_via_graphql(categoryId: category_id)

        assert_equal [ "VALIDATION_ERROR" ], error_codes(body), "category ID #{category_id.inspect} should be rejected"
      end
    end
  end

  test "rejects blank and over-long titles and descriptions" do
    {
      { title: "" } => { "title" => [ "blank" ] },
      { title: "   " } => { "title" => [ "blank" ] },
      { title: "a" * 151 } => { "title" => [ "too_long" ] },
      { description: "" } => { "description" => [ "blank" ] },
      { description: "a" * 2001 } => { "description" => [ "too_long" ] },
      { title: "", description: "a" * 2001 } => { "title" => [ "blank" ], "description" => [ "too_long" ] }
    }.each do |variables, details|
      assert_nothing_written do
        body = create_complaint_via_graphql(**variables)

        assert_nil body["data"]
        assert_equal [ "VALIDATION_ERROR" ], error_codes(body)
        assert_equal details, body.dig("errors", 0, "extensions", "details")
      end
    end
  end

  test "accepts a title of 150 and a description of 2000 characters" do
    body = create_complaint_via_graphql(title: "t" * 150, description: "d" * 2000)

    assert_nil body["errors"]
    assert_equal 150, body.dig("data", "createComplaint", "complaint", "title").length
  end

  test "administrators cannot create complaints, even with invalid input" do
    assert_nothing_written do
      [ {}, { categoryId: "0" }, { title: "" } ].each do |variables|
        body = create_complaint_via_graphql(token: @admin_token, **variables)

        assert_response :ok
        assert_nil body["data"]
        assert_equal [ "FORBIDDEN" ], error_codes(body)
      end
    end
  end

  test "rejects arguments controlled by the server" do
    { userId: "\"#{@admin.id}\"", buildingId: "\"1\"", status: "RESOLVED", supportsCount: "50",
      hiddenAt: "\"2026-01-01T00:00:00Z\"" }.each do |name, value|
      assert_nothing_written do
        body = graphql_post(
          "mutation { createComplaint(title: \"a\", description: \"b\", categoryId: \"#{@category.id}\", #{name}: #{value}) { complaint { id } } }",
          token: @resident_token
        )

        assert_response :ok
        assert_nil body["data"]
        assert_match(/doesn't accept argument '#{name}'/, body["errors"].first["message"])
      end
    end
  end

  test "rolls everything back when the first support cannot be written" do
    ComplaintSupport.define_singleton_method(:create!) { |*, **| raise "forced support failure" }

    begin
      assert_nothing_written do
        assert_raises(RuntimeError) { create_complaint_via_graphql }
      end
    ensure
      ComplaintSupport.singleton_class.send(:remove_method, :create!)
    end
  end

  test "rolls everything back when the counter update fails" do
    Complaint.define_singleton_method(:update_counters) { |*| raise "forced counter failure" }

    begin
      assert_nothing_written do
        assert_raises(RuntimeError) { create_complaint_via_graphql }
      end
    ensure
      Complaint.singleton_class.send(:remove_method, :update_counters)
    end
  end

  test "a complaint is created in the community of the authenticated user" do
    other_building = create_building(name: "Vista Verde")
    neighbor = create_user(building: other_building)
    _, neighbor_token = issue_session(neighbor)

    body = create_complaint_via_graphql(token: neighbor_token)

    assert_equal other_building.id, Complaint.find(body.dig("data", "createComplaint", "complaint", "id")).building_id
  end
end
