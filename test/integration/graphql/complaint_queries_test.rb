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

  def open_complaint(author: @resident, category: @water, title: "Leak #{SecureRandom.hex(3)}", description: "Some detail", **attrs)
    complaint = Complaint.open_for!(author: author, category: category, title: title, description: description)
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

  def assert_page(body, ids:, total:, range:)
    assert_nil body["errors"]
    assert_equal ids, listed_ids(body)
    page = body.dig("data", "complaints")
    assert_equal total, page.fetch("totalCount")
    assert_equal range, page.values_at("rangeStart", "rangeEnd")
    page.fetch("pageInfo")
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

  test "Spanish search matches title and description together and respects all filters" do
    older = open_complaint(title: "Filtración en el techo", status: :in_review)
    newer = open_complaint(title: "Problema en el techo", description: "Hay filtraciones", status: :in_review)
    hide(open_complaint(title: "Filtraciones en el techo", status: :in_review))
    open_complaint(author: @foreign_resident, title: "Filtraciones en el techo", status: :in_review)
    open_complaint(author: create_user(building: @building), category: @lights, title: "Filtraciones en el techo", status: :in_review)
    open_complaint(author: create_user(building: @building), title: "Filtraciones en el techo")
    open_complaint(author: create_user(building: @building), title: "Filtraciones", status: :in_review)

    filters = { categoryId: @water.id.to_s, status: "IN_REVIEW", search: "  FILTRACIONES techo  " }
    [ @resident, @admin ].each do |viewer|
      assert_page list(viewer, **filters), ids: [ newer.id, older.id ], total: 2, range: [ 1, 2 ]
      assert_page list(viewer, **filters, first: 1, page: 2), ids: [ older.id ], total: 2, range: [ 2, 2 ]
    end
  end

  test "blank search adds no filter and nonmatching text has an empty range" do
    complaint = open_complaint(title: "Ascensor detenido")
    [ nil, "", "  \t " ].each do |search|
      assert_page list(search: search), ids: [ complaint.id ], total: 1, range: [ 1, 1 ]
    end
    assert_page list(search: "ascensor\0detenido"), ids: [ complaint.id ], total: 1, range: [ 1, 1 ]
    [ "goteras", "de la", "ascensor' OR '1'='1" ].each do |search|
      assert_page list(search: search), ids: [], total: 0, range: [ nil, nil ]
    end
  end

  test "search reports actual ranges on forward partial and backward pages" do
    rows = Array.new(5) { create_complaint(user: @resident, category: @water, title: "Ascensor", created_at: 1.day.ago.change(usec: 0)) }
    newest, second, third, fourth, oldest = rows.reverse.map(&:id)
    filters = { search: "ascensores" }

    first = assert_page list(**filters, first: 2), ids: [ newest, second ], total: 5, range: [ 1, 2 ]
    assert_equal [ true, false ], first.values_at("hasNextPage", "hasPreviousPage")
    middle = assert_page list(**filters, first: 2, after: first.fetch("endCursor")), ids: [ third, fourth ], total: 5, range: [ 3, 4 ]
    final = assert_page list(**filters, first: 2, after: middle.fetch("endCursor")), ids: [ oldest ], total: 5, range: [ 5, 5 ]
    assert_equal [ false, true ], final.values_at("hasNextPage", "hasPreviousPage")
    assert_equal middle, assert_page(list(**filters, last: 2, before: final.fetch("startCursor")), ids: [ third, fourth ], total: 5, range: [ 3, 4 ])
    assert_page list(**filters, last: 2), ids: [ fourth, oldest ], total: 5, range: [ 4, 5 ]
  end

  test "stale forward cursor gives an empty range and stale reverse cursor uses existing rows" do
    older = open_complaint(title: "Ascensor")
    newer = open_complaint(title: "Ascensor")
    hide_later = open_complaint(title: "Ascensor")
    create_complaint(user: @resident, category: @water, title: "Piscina")
    stale = list.dig("data", "complaints", "pageInfo", "endCursor")
    hide(hide_later)
    empty = assert_page list(search: "ascensores", first: 2, after: stale), ids: [], total: 2, range: [ nil, nil ]
    assert_equal [ false, true, nil, nil ], empty.values_at("hasNextPage", "hasPreviousPage", "startCursor", "endCursor")
    fresh = assert_page list(search: "ascensores", first: 2), ids: [ newer.id, older.id ], total: 2, range: [ 1, 2 ]
    reverse = assert_page list(search: "ascensores", last: 2, before: stale), ids: [ newer.id, older.id ], total: 2, range: [ 1, 2 ]
    assert_equal fresh.values_at("startCursor", "endCursor"), reverse.values_at("startCursor", "endCursor")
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

  test "direct pages match Relay ranges and cursors and support navigation in both directions" do
    rows = Array.new(5) { create_complaint(user: @resident, category: @water, created_at: 1.day.ago.change(usec: 0)) }
    newest, second, third, fourth, oldest = rows.reverse.map(&:id)

    first = assert_page list(page: 1, first: 2), ids: [ newest, second ], total: 5, range: [ 1, 2 ]
    assert_equal [ true, false ], first.values_at("hasNextPage", "hasPreviousPage")
    middle = assert_page list(page: 2, first: 2), ids: [ third, fourth ], total: 5, range: [ 3, 4 ]
    assert_equal [ true, true ], middle.values_at("hasNextPage", "hasPreviousPage")
    assert_equal list(first: 2, after: first.fetch("endCursor")), list(page: 2, first: 2)
    body = graphql_post(<<~GRAPHQL, token: @tokens.fetch(@resident.id))
      { complaints(page: 2, first: 2) { edges { cursor node { id } } } }
    GRAPHQL
    assert_nil body["errors"]
    assert_equal [ [ third.to_s, middle.fetch("startCursor") ], [ fourth.to_s, middle.fetch("endCursor") ] ],
                 body.dig("data", "complaints", "edges").map { |edge| [ edge.dig("node", "id"), edge.fetch("cursor") ] }

    final = assert_page list(page: 3, first: 2), ids: [ oldest ], total: 5, range: [ 5, 5 ]
    assert_equal [ false, true ], final.values_at("hasNextPage", "hasPreviousPage")
    assert_equal list(first: 2, after: middle.fetch("endCursor")), list(page: 3, first: 2)
    assert_equal list(last: 2, before: middle.fetch("startCursor")), list(page: 1, first: 2)
  end

  test "direct pages use the default and capped sizes to compute the offset" do
    ids = Array.new(55) { create_published_complaint(user: @resident, category: @water).id }.reverse

    assert_page list(page: 2), ids: ids[20, 20], total: 55, range: [ 21, 40 ]
    assert_page list(page: 2, first: nil, after: nil, before: nil, last: nil), ids: ids[20, 20], total: 55, range: [ 21, 40 ]
    assert_page list(page: 2, first: 500), ids: ids[50, 5], total: 55, range: [ 51, 55 ]
  end

  test "direct pages outside the result set are empty and keep positional flags" do
    complaint = open_complaint
    [ 2, 2_147_483_647 ].each do |page_number|
      info = assert_page list(page: page_number), ids: [], total: 1, range: [ nil, nil ]
      assert_equal [ false, true, nil, nil ], info.values_at("hasNextPage", "hasPreviousPage", "startCursor", "endCursor")
    end

    info = assert_page list(page: 1, search: "ascensor"), ids: [], total: 0, range: [ nil, nil ]
    assert_equal [ false, false, nil, nil ], info.values_at("hasNextPage", "hasPreviousPage", "startCursor", "endCursor")
    assert_equal [ complaint.id ], listed_ids(list(page: 1))
  end

  test "direct pagination rejects nonpositive numbers and non-null Relay conflicts even for count only" do
    query = <<~GRAPHQL
      query($page: Int, $first: Int, $after: String, $before: String, $last: Int) {
        complaints(page: $page, first: $first, after: $after, before: $before, last: $last) { totalCount }
      }
    GRAPHQL
    invalid = [ { page: 0 }, { page: -1 }, { page: 1, first: 0 }, { page: 2, first: -1 },
                { page: 1, last: 0 }, { page: 1, last: 2 }, { page: 1, after: "" }, { page: 1, before: "" } ]
    invalid.each do |variables|
      body = graphql_post(query, variables: variables, token: @tokens.fetch(@resident.id))

      assert_response :ok
      assert_nil body["data"], "#{variables} should not return data"
      assert_equal [ "INVALID_PAGINATION" ], error_codes(body), variables.inspect
    end

    open_complaint
    body = graphql_post(query, variables: { page: 2, first: 1 }, token: @tokens.fetch(@resident.id))
    assert_nil body["errors"]
    assert_equal 1, body.dig("data", "complaints", "totalCount")
  end

  test "zero is a valid empty page" do
    open_complaint

    %i[first last].each do |direction|
      body = list(direction => 0)
      assert_equal body, list(page: nil, direction => 0, after: "", before: "")
      page = assert_page body, ids: [], total: 1, range: [ nil, nil ]
      assert_equal [ nil, nil ], page.values_at("startCursor", "endCursor")
    end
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
    supported = open_complaint(author: create_user(building: @building))
    Complaint.support!(complaint_id: supported.id, by: @resident)
    7.times { create_complaint(user: @resident, category: @water, description: "Some detail") }
    query = <<~GRAPHQL
      query($first: Int!, $includeSupport: Boolean!) {
        complaints(first: $first, search: "detail") {
          totalCount rangeStart rangeEnd
          nodes { id viewerHasSupported @include(if: $includeSupport) }
        }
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

  test "search text stays out of request and SQL logs for page loads, total count and flag-only queries" do
    marker = "marcadorprivado"
    complaint = open_complaint(title: marker)
    log = StringIO.new
    logger = ActiveSupport::Logger.new(log)
    Rails.logger.broadcast_to(logger)

    count = count_queries(matching: /plainto_tsquery/) do
      assert_page list(search: marker), ids: [ complaint.id ], total: 1, range: [ 1, 1 ]
      body = graphql_post(<<~GRAPHQL, token: @tokens.fetch(@resident.id))
        { complaints(first: 1, search: "#{marker}") { pageInfo { hasNextPage } } }
      GRAPHQL
      assert_nil body["errors"]
      assert_equal false, body.dig("data", "complaints", "pageInfo", "hasNextPage")
    end

    assert_equal 3, count
    assert_match(/Parameters:.*\[FILTERED\]/, log.string)
    assert_not_includes log.string, "plainto_tsquery"
    list
    assert_includes log.string, "Complaint Load"
    assert_not_includes log.string, marker
  ensure
    Rails.logger.stop_broadcasting_to(logger) if logger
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
      assert_equal 0, body.dig("data", "complaint", "supportsCount")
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
