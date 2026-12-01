require "test_helper"

# Identity data below is deliberately absent from every complaint title and
# description, so a hit in a response body can only come from an identity leak.
class GraphqlComplaintAnonymityTest < ActionDispatch::IntegrationTest
  AUTHOR_NAME = "Zoilo Quintanilla".freeze
  AUTHOR_UNIT = "PH-777".freeze
  AUTHOR_EMAIL = "zoilo.quintanilla@example.com".freeze
  SUPPORTER_NAME = "Brunilda Ortega".freeze
  SUPPORTER_UNIT = "PH-888".freeze
  ADMIN_NAME = "Amadeo Valdivia".freeze
  IDENTITY_MARKERS = [
    "Zoilo", "Quintanilla", AUTHOR_UNIT, AUTHOR_EMAIL,
    "Brunilda", "Ortega", SUPPORTER_UNIT, "brunilda.ortega@example.com"
  ].freeze

  setup do
    @building = create_building(name: "Torres del Sol")
    @category = create_category
    @author = create_user(building: @building, name: AUTHOR_NAME, unit: AUTHOR_UNIT, email: AUTHOR_EMAIL)
    @supporter = create_user(building: @building, name: SUPPORTER_NAME, unit: SUPPORTER_UNIT, email: "brunilda.ortega@example.com")
    @bystander = create_user(building: @building, name: "Casimiro Landa", unit: "PH-999")
    @admin = create_user(building: @building, name: ADMIN_NAME, role: :admin)
    @viewers = { "author" => @author, "another resident" => @bystander, "administrator" => @admin }
    @tokens = [ @author, @supporter, @bystander, @admin ].to_h { |user| [ user.id, issue_session(user).last ] }

    @title = "Water leak on the third floor"
    @description = "The ceiling drips whenever it rains"
    assert_no_identity_in "#{@title} #{@description}"

    @anonymous = Complaint.open_for!(author: @author, category: @category, title: @title, description: @description, anonymous: true)
    @public = Complaint.open_for!(author: @author, category: @category, title: "Broken gate", description: "It does not close", anonymous: false)
  end

  def assert_no_identity_in(text)
    IDENTITY_MARKERS.each { |marker| assert_not_includes text, marker, "#{marker.inspect} leaked" }
  end

  def as(user)
    @tokens[user.id]
  end

  test "an anonymous complaint has no author in the list for the author, a resident and the administrator" do
    @viewers.each do |label, viewer|
      body = graphql_post(GraphqlHelpers::COMPLAINTS_QUERY, token: as(viewer))
      node = body.dig("data", "complaints", "nodes").find { |candidate| candidate["id"] == @anonymous.id.to_s }

      assert_equal true, node["anonymous"], label
      assert_nil node["author"], "#{label} must not see the author"
      assert_equal viewer == @author, node["viewerIsAuthor"], label
      assert_equal @title, node["title"]
    end
  end

  test "an anonymous complaint has no author in the detail for every viewer" do
    @viewers.each do |label, viewer|
      body = graphql_post(GraphqlHelpers::COMPLAINT_QUERY, variables: { id: @anonymous.id.to_s }, token: as(viewer))

      assert_equal true, body.dig("data", "complaint", "anonymous"), label
      assert_nil body.dig("data", "complaint", "author"), "#{label} must not see the author"
      assert_equal viewer == @author, body.dig("data", "complaint", "viewerIsAuthor"), label
    end
  end

  test "selecting viewer authorship does not add SQL queries" do
    query = <<~GRAPHQL
      query($id: ID!, $includeAuthorship: Boolean!) {
        complaint(id: $id) { id viewerIsAuthor @include(if: $includeAuthorship) author { name unit } }
      }
    GRAPHQL
    fetch = ->(include_authorship) do
      graphql_post(query, variables: { id: @anonymous.id.to_s, includeAuthorship: include_authorship }, token: as(@author))
    end
    fetch.call(false)
    baseline = count_queries { fetch.call(false) }
    with_authorship = count_queries do
      node = fetch.call(true).dig("data", "complaint")
      assert_equal true, node["viewerIsAuthor"]
      assert_nil node["author"]
    end

    assert_equal baseline, with_authorship
  end

  test "no response about an anonymous complaint contains identity data of the author or supporters" do
    Complaint.support!(complaint_id: @anonymous.id, by: @supporter)

    @viewers.each_value do |viewer|
      graphql_post(GraphqlHelpers::COMPLAINT_QUERY, variables: { id: @anonymous.id.to_s }, token: as(viewer))
      assert_no_identity_in response.body
      # The list also holds the non-anonymous complaint, so only the anonymous node is inspected.
      listing = graphql_post("query { complaints(first: 50) { nodes { id title description author { name unit } } } }", token: as(viewer))
      anonymous_node = listing.dig("data", "complaints", "nodes").select { |node| node["id"] == @anonymous.id.to_s }
      assert_equal 1, anonymous_node.size
      assert_no_identity_in anonymous_node.to_json
    end
  end

  test "the author is kept in the database for anonymous complaints" do
    assert_equal @author.id, @anonymous.reload.user_id
    assert @anonymous.anonymous
  end

  test "createComplaint payload hides the author of an anonymous complaint" do
    @viewers.slice("author").each_value do |viewer|
      body = graphql_post(
        GraphqlHelpers::CREATE_COMPLAINT_MUTATION,
        variables: { title: "Noise at night", description: "Loud music after midnight", categoryId: @category.id.to_s, anonymous: true },
        token: as(viewer)
      )

      assert_equal true, body.dig("data", "createComplaint", "complaint", "anonymous")
      assert_nil body.dig("data", "createComplaint", "complaint", "author")
      assert_no_identity_in response.body
    end
  end

  test "supportComplaint payload hides the author and the supporter of an anonymous complaint" do
    body = graphql_post(GraphqlHelpers::SUPPORT_COMPLAINT_MUTATION, variables: { complaintId: @anonymous.id.to_s }, token: as(@supporter))

    assert_nil body.dig("data", "supportComplaint", "complaint", "author")
    assert_equal 1, body.dig("data", "supportComplaint", "complaint", "supportsCount")
    assert_equal false, body.dig("data", "supportComplaint", "complaint", "viewerIsAuthor")
    assert_no_identity_in response.body

    # Even the rejection for the author exposes no identity.
    body = graphql_post(GraphqlHelpers::SUPPORT_COMPLAINT_MUTATION, variables: { complaintId: @anonymous.id.to_s }, token: as(@author))
    assert_nil body["data"]
    assert_equal [ "OWN_COMPLAINT" ], error_codes(body)
    assert_no_identity_in response.body
  end

  test "a non-anonymous complaint exposes only the name and unit of its author" do
    @viewers.each do |label, viewer|
      body = graphql_post(GraphqlHelpers::COMPLAINT_QUERY, variables: { id: @public.id.to_s }, token: as(viewer))

      assert_equal({ "name" => AUTHOR_NAME, "unit" => AUTHOR_UNIT }, body.dig("data", "complaint", "author"), label)
      assert_not_includes response.body, AUTHOR_EMAIL
      assert_not_includes response.body, SUPPORTER_NAME
    end
  end

  test "a non-anonymous author without a unit has a null unit" do
    @author.update!(unit: nil)

    body = graphql_post(GraphqlHelpers::COMPLAINT_QUERY, variables: { id: @public.id.to_s }, token: as(@bystander))

    assert_equal({ "name" => AUTHOR_NAME, "unit" => nil }, body.dig("data", "complaint", "author"))
  end

  test "the author selection offers no way to reach identifiers, email, role or supporters" do
    [ "author { id }", "author { email }", "author { role }", "author { building { id } }", "user { id }", "userId",
      "supports { id }", "supporters { name }", "complaintSupports { id }", "building { id }" ].each do |selection|
      body = graphql_post("query($id: ID!) { complaint(id: $id) { #{selection} } }",
                          variables: { id: @public.id.to_s }, token: as(@bystander))

      assert_nil body["data"], "#{selection} should be rejected"
      assert_match(/doesn't exist|Selections can't be made/, body["errors"].first["message"])
    end
  end

  test "supporters are exposed only as a number" do
    Complaint.support!(complaint_id: @public.id, by: @supporter)

    body = graphql_post(GraphqlHelpers::COMPLAINT_QUERY, variables: { id: @public.id.to_s }, token: as(@bystander))

    assert_equal 1, body.dig("data", "complaint", "supportsCount")
    assert_not_includes response.body, SUPPORTER_NAME
    assert_not_includes response.body, SUPPORTER_UNIT
  end
end
