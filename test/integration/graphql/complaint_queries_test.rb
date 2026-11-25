require "test_helper"

class GraphqlComplaintQueriesTest < ActionDispatch::IntegrationTest
  setup do
    @building = create_building(name: "Torres del Sol")
    @other_building = create_building(name: "Vista Verde")
    @water = create_category(name: "Water", slug: "water")
    @lights = create_category(name: "Lights", slug: "lights")
    @resident = create_user(building: @building)
    @admin = create_user(building: @building, role: :admin)
    @foreign_resident = create_user(building: @other_building)
    @tokens = [ @resident, @admin, @foreign_resident ].to_h { |user| [ user.id, issue_session(user).last ] }
  end

  def open_complaint(author: @resident, category: @water, title: "Leak #{SecureRandom.hex(3)}", **attrs)
    complaint = Complaint.open_for!(author: author, category: category, title: title, description: "Some detail")
    complaint.update!(attrs) if attrs.any?
    complaint
  end

  def hide(complaint)
    complaint.update!(hidden_at: Time.current, hidden_by: @admin, hidden_reason: "Duplicate")
  end

  def list(user = @resident, **variables)
    graphql_post(GraphqlHelpers::COMPLAINTS_QUERY, variables: variables, token: @tokens[user.id])
  end

  def listed_ids(body)
    body.dig("data", "complaints", "nodes").map { |node| node["id"].to_i }
  end

  # --- categories --------------------------------------------------------------

  test "categories require authentication" do
    assert_unauthenticated graphql_post(GraphqlHelpers::CATEGORIES_QUERY)
  end

  test "every authenticated user sees the same global catalog ordered by name" do
    expected = [ @lights, @water ].map { |category| { "id" => category.id.to_s, "name" => category.name, "slug" => category.slug } }

    [ @resident, @admin, @foreign_resident ].each do |user|
      body = graphql_post(GraphqlHelpers::CATEGORIES_QUERY, token: @tokens[user.id])

      assert_nil body["errors"]
      assert_equal expected, body.dig("data", "categories")
    end
  end

  test "category keywords are not exposed" do
    body = graphql_post("query { categories { keywords } }", token: @tokens[@resident.id])

    assert_nil body["data"]
    assert_match(/Field 'keywords' doesn't exist/, body["errors"].first["message"])
  end

  # --- complaints --------------------------------------------------------------

  test "complaints require authentication" do
    assert_unauthenticated graphql_post(GraphqlHelpers::COMPLAINTS_QUERY)
  end

  test "lists only visible complaints of the community of the user" do
    visible = open_complaint
    hidden = open_complaint
    hide(hidden)
    foreign = open_complaint(author: @foreign_resident)

    [ @resident, @admin ].each do |viewer|
      assert_equal [ visible.id ], listed_ids(list(viewer)), "#{viewer.role} should only see the visible complaint"
    end
    assert_equal [ foreign.id ], listed_ids(list(@foreign_resident))
  end

  test "filters by category, by status and by both" do
    water_new = open_complaint(category: @water)
    water_resolved = open_complaint(category: @water, status: :resolved)
    lights_new = open_complaint(category: @lights)

    assert_equal [ lights_new.id, water_resolved.id, water_new.id ], listed_ids(list)
    assert_equal [ water_resolved.id, water_new.id ], listed_ids(list(categoryId: @water.id.to_s))
    assert_equal [ water_resolved.id ], listed_ids(list(status: "RESOLVED"))
    assert_equal [ water_new.id ], listed_ids(list(categoryId: @water.id.to_s, status: "NEW"))
    assert_equal [], listed_ids(list(categoryId: @lights.id.to_s, status: "RESOLVED"))
  end

  test "an unknown or malformed category filter matches nothing" do
    open_complaint

    [ "0", "999999", "#{@water.id}abc", "abc" ].each do |category_id|
      body = list(categoryId: category_id)

      assert_nil body["errors"]
      assert_equal [], listed_ids(body), "category filter #{category_id.inspect} should match nothing"
    end
  end

  test "an invalid status is rejected by the schema" do
    body = list(status: "ARCHIVED")

    assert_nil body["data"]
    assert_not_empty body["errors"]
  end

  test "orders by created_at and id descending, stable with equal timestamps" do
    same_time = Time.zone.local(2026, 3, 1, 9, 0, 0)
    tied = Array.new(3) { open_complaint }
    Complaint.where(id: tied.map(&:id)).update_all(created_at: same_time)
    newest = open_complaint
    Complaint.where(id: newest.id).update_all(created_at: same_time + 1.hour)
    oldest = open_complaint
    Complaint.where(id: oldest.id).update_all(created_at: same_time - 1.hour)

    expected = [ newest.id ] + tied.map(&:id).sort.reverse + [ oldest.id ]

    2.times { assert_equal expected, listed_ids(list) }
  end

  test "returns 20 complaints by default and never more than 50" do
    55.times { create_published_complaint(user: @resident, category: @water, description: "Some detail") }

    assert_equal 20, list.dig("data", "complaints", "nodes").size
    assert_equal true, list.dig("data", "complaints", "pageInfo", "hasNextPage")
    assert_equal 50, list(first: 500).dig("data", "complaints", "nodes").size
    assert_equal 50, list(first: 50).dig("data", "complaints", "nodes").size
    assert_equal 3, list(first: 3).dig("data", "complaints", "nodes").size
  end

  test "walks every page without repeating or skipping complaints" do
    complaints = Array.new(23) { create_published_complaint(user: @resident, category: @water, description: "Some detail") }
    expected = complaints.map(&:id).sort.reverse
    seen = []
    cursor = nil

    10.times do
      body = list(first: 7, after: cursor)
      seen.concat(listed_ids(body))
      page_info = body.dig("data", "complaints", "pageInfo")
      break unless page_info["hasNextPage"]

      cursor = page_info["endCursor"]
    end

    assert_equal expected, seen
  end

  test "zero is a valid empty page" do
    open_complaint

    assert_equal [], listed_ids(list(first: 0))
  end

  test "negative page sizes and invalid cursors produce a controlled error" do
    open_complaint
    encoder = CommunityPulseSchema.cursor_encoder
    cursors = [ "garbage", "!!!", encoder.encode("-5", nonce: true), encoder.encode("0", nonce: true),
                encoder.encode("abc", nonce: true), encoder.encode("9" * 25, nonce: true) ]

    [ { first: -1 }, { last: -3 } ].concat(cursors.flat_map { |cursor| [ { after: cursor }, { before: cursor } ] }).each do |variables|
      body = list(**variables)

      assert_response :ok
      assert_nil body["data"], "#{variables} should not return data"
      assert_equal [ "INVALID_PAGINATION" ], error_codes(body).uniq
    end
  end

  test "listing does not issue extra queries per complaint" do
    open_complaint
    list # warm up lazy loading and schema caches
    one_complaint = count_queries { list }

    14.times { create_published_complaint(user: @resident, category: [ @water, @lights ].sample, description: "Some detail") }
    many_complaints = count_queries { list }

    assert_equal 15, listed_ids(list).size
    assert_equal one_complaint, many_complaints
  end

  test "listing batches viewer support only when selected" do
    supported = open_complaint
    7.times { create_complaint(user: @resident, category: @water) }
    query = <<~GRAPHQL
      query($first: Int!, $includeSupport: Boolean!) {
        complaints(first: $first) { nodes { id viewerHasSupported @include(if: $includeSupport) } }
      }
    GRAPHQL

    [ 1, 8 ].product([ true, false ]).each do |size, include_support|
      queries = count_queries(matching: /\bcomplaint_supports\b/i) do
        body = graphql_post(query, variables: { first: size, includeSupport: include_support }, token: @tokens.fetch(@resident.id))
        assert_nil body["errors"]
        nodes = body.dig("data", "complaints", "nodes")
        assert_equal size, nodes.size
        nodes.each do |node|
          if include_support
            assert_equal supported.id.to_s == node.fetch("id"), node.fetch("viewerHasSupported")
          else
            assert_not node.key?("viewerHasSupported")
          end
        end
      end
      assert_equal(include_support ? 1 : 0, queries)
    end
  end

  # --- detail ------------------------------------------------------------------

  test "complaint requires authentication" do
    assert_unauthenticated graphql_post(GraphqlHelpers::COMPLAINT_QUERY, variables: { id: "1" })
  end

  test "residents and administrators can read a visible complaint of their community" do
    complaint = open_complaint(title: "Broken lamp")

    [ @resident, @admin ].each do |viewer|
      body = graphql_post(GraphqlHelpers::COMPLAINT_QUERY, variables: { id: complaint.id.to_s }, token: @tokens[viewer.id])

      assert_nil body["errors"]
      assert_equal "Broken lamp", body.dig("data", "complaint", "title")
      assert_equal 1, body.dig("data", "complaint", "supportsCount")
    end
  end

  test "hidden, other-community, unknown and malformed IDs are indistinguishable" do
    visible = open_complaint
    hidden = open_complaint
    hide(hidden)
    detail = lambda do |id, user = @resident|
      graphql_post(GraphqlHelpers::COMPLAINT_QUERY, variables: { id: id.to_s }, token: @tokens[user.id])
    end
    reference = detail.call(0)

    assert_nil reference["data"]
    assert_equal [ "NOT_FOUND" ], error_codes(reference)

    [ detail.call(hidden.id), detail.call(hidden.id, @admin), detail.call(visible.id, @foreign_resident),
      detail.call("#{visible.id}abc"), detail.call(" #{visible.id}"), detail.call("#{visible.id}.5"),
      detail.call("abc"), detail.call(""), detail.call("9" * 40) ].each_with_index do |body, index|
      assert_equal reference, body, "case #{index} should be indistinguishable from an unknown complaint"
    end
  end
end
