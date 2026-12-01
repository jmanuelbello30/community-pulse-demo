require "test_helper"

class GraphqlSimilarComplaintsTest < ActionDispatch::IntegrationTest
  setup do
    @building = create_building
    @other_building = create_building(name: "Vista Verde")
    @category = create_category
    @resident = create_user(building: @building, name: "Rita Residente", unit: "PH-101")
    @admin = create_user(building: @building, role: :admin, name: "Ada Admin")
    @foreign_resident = create_user(building: @other_building)
    @tokens = [ @resident, @admin, @foreign_resident ].to_h { |user| [ user.id, issue_session(user).last ] }
  end

  def make(title, description = "Detalle del problema", user: @resident, **attrs)
    create_complaint(user: user, category: @category, title: title, description: description, **attrs)
  end

  def hide(complaint)
    complaint.update!(hidden_at: Time.current, hidden_by: @admin, hidden_reason: "Duplicate")
  end

  def similar(text, user: @resident, **variables)
    graphql_post(GraphqlHelpers::SIMILAR_COMPLAINTS_QUERY, variables: { text: text }.merge(variables), token: @tokens[user.id])
  end

  def ids(body)
    body.dig("data", "similarComplaints", "nodes").map { |node| node["id"].to_i }
  end

  def page_info(body)
    body.dig("data", "similarComplaints", "pageInfo")
  end

  # --- access ----------------------------------------------------------------

  test "requires authentication, also before validating the text" do
    [ "fuga de agua", "", "\u0000" ].each do |text|
      assert_unauthenticated graphql_post(GraphqlHelpers::SIMILAR_COMPLAINTS_QUERY, variables: { text: text })
    end
  end

  test "residents and administrators can use it" do
    complaint = make("Fuga de agua")

    [ @resident, @admin ].each do |user|
      body = similar("fuga de agua", user: user)

      assert_nil body["errors"]
      assert_equal [ complaint.id ], ids(body)
    end
  end

  # --- matching and relevance -------------------------------------------------

  test "matches the title and the description" do
    by_title = make("Fuga de agua", "Detalle")
    by_description = make("Problema general", "Hay una fuga constante")
    make("Ruido nocturno", "Música alta")

    assert_equal [ by_title.id, by_description.id ].sort, ids(similar("fuga")).sort
  end

  test "ranks a title match above a description match and more shared words above fewer" do
    description_only = make("Problema general", "Fuga de agua en el sótano")
    title_one_word = make("Fuga en el pasillo", "Detalle")
    title_two_words = make("Fuga de agua", "Detalle")

    assert_equal [ title_two_words.id, title_one_word.id, description_only.id ], ids(similar("fuga de agua"))
  end

  test "partial coincidences are found without requiring every word" do
    complaint = make("Ascensor atascado", "Detalle")

    assert_equal [ complaint.id ], ids(similar("el ascensor hace ruido y está lento"))
  end

  test "orders equal relevance by created_at DESC and then id DESC" do
    same_time = Time.zone.parse("2026-03-01 10:00:00")
    older = make("Fuga de agua", created_at: same_time - 1.day)
    tied_first = make("Fuga de agua", created_at: same_time)
    tied_second = make("Fuga de agua", created_at: same_time)
    newest = make("Fuga de agua", created_at: same_time + 1.day)

    assert_equal [ newest.id, tied_second.id, tied_first.id, older.id ], ids(similar("fuga de agua"))
  end

  test "includes all four statuses" do
    statuses = { new: nil, in_review: nil, in_progress: nil, resolved: Time.current }
    complaints = statuses.map { |status, resolved_at| make("Fuga de agua #{status}", status: status, resolved_at: resolved_at) }

    assert_equal complaints.map(&:id).sort, ids(similar("fuga de agua")).sort
  end

  test "handles accents, plurals of the Spanish dictionary and documents the enye limit" do
    lights = make("Apagón en el piso 3")
    pipe = make("Cañería rota")

    assert_equal [ lights.id ], ids(similar("apagon"))
    assert_equal [ lights.id ], ids(similar("APAGÓN!!!"))
    assert_equal [ pipe.id ], ids(similar("cañería"))
    assert_empty ids(similar("caneria")), "the letter ñ is not folded to n"
    assert_empty ids(similar("sinonimo semantico distinto")), "no semantic equivalence"
  end

  # --- scope and visibility -----------------------------------------------------

  test "stays inside the community and excludes hidden complaints for every role" do
    visible = make("Fuga de agua")
    hidden = make("Fuga de agua oculta")
    hide(hidden)
    foreign = make("Fuga de agua", user: @foreign_resident)

    [ @resident, @admin ].each do |user|
      assert_equal [ visible.id ], ids(similar("fuga de agua", user: user))
    end
    assert_equal [ foreign.id ], ids(similar("fuga de agua", user: @foreign_resident))
  end

  test "a complaint hidden later disappears and a restored one comes back" do
    complaint = make("Fuga de agua")
    hide(complaint)
    assert_empty ids(similar("fuga de agua"))

    complaint.update!(hidden_at: nil, hidden_by: nil, hidden_reason: nil)
    assert_equal [ complaint.id ], ids(similar("fuga de agua"))
  end

  # --- anonymity ------------------------------------------------------------------

  test "anonymous complaints reveal neither author nor unit to any role" do
    named = make("Fuga de agua nombrada")
    anonymous = make("Fuga de agua anónima", anonymous: true)

    [ @resident, @admin ].each do |user|
      body = similar("fuga de agua", user: user)
      by_id = body.dig("data", "similarComplaints", "nodes").index_by { |node| node["id"].to_i }

      assert_nil by_id.fetch(anonymous.id)["author"]
      assert_equal({ "name" => "Rita Residente", "unit" => "PH-101" }, by_id.fetch(named.id)["author"])
    end
    anonymous_node = similar("fuga de agua anónima").dig("data", "similarComplaints", "nodes").find { |node| node["id"].to_i == anonymous.id }
    assert_not_includes anonymous_node.to_json, "PH-101"
  end

  test "exposes no keywords, search data or supporters" do
    body = graphql_post("query { similarComplaints(text: \"agua\") { nodes { rank searchVector supporters keywords } } }", token: @tokens[@resident.id])

    assert_nil body["data"]
    assert_equal 4, body["errors"].size
  end

  # --- pagination -----------------------------------------------------------------------

  test "returns 5 results by default and pages through the rest" do
    complaints = 7.times.map { |index| make("Fuga de agua", created_at: Time.zone.parse("2026-03-01") + index.hours) }
    expected = complaints.reverse.map(&:id)

    first_page = similar("fuga de agua")
    assert_equal expected.first(5), ids(first_page)
    assert page_info(first_page)["hasNextPage"]

    second_page = similar("fuga de agua", after: page_info(first_page)["endCursor"])
    assert_equal expected.last(2), ids(second_page)
    assert_not page_info(second_page)["hasNextPage"]
    assert page_info(second_page)["hasPreviousPage"]
  end

  test "supports last and before" do
    complaints = 7.times.map { |index| make("Fuga de agua", created_at: Time.zone.parse("2026-03-01") + index.hours) }
    expected = complaints.reverse.map(&:id)

    last_page = similar("fuga de agua", last: 3)
    assert_equal expected.last(3), ids(last_page)
    assert page_info(last_page)["hasPreviousPage"]

    before_page = similar("fuga de agua", last: 3, before: page_info(last_page)["startCursor"])
    assert_equal expected[1, 3], ids(before_page)
  end

  test "caps the page size at 20" do
    22.times { |index| make("Fuga de agua", created_at: Time.zone.parse("2026-03-01") + index.minutes) }

    body = similar("fuga de agua", first: 50)

    assert_equal 20, ids(body).size
    assert page_info(body)["hasNextPage"]
  end

  test "rejects negative sizes and malformed cursors with INVALID_PAGINATION, also without results" do
    make("Fuga de agua")

    [ { first: -1 }, { last: -1 }, { after: "not-a-cursor" } ].each do |variables|
      [ "fuga de agua", "tema sin coincidencias" ].each do |text|
        body = similar(text, **variables)

        assert_nil body["data"]
        assert_equal [ "INVALID_PAGINATION" ], error_codes(body).uniq
      end
    end
  end

  test "an empty result is an empty connection that supports every pagination argument" do
    make("Ruido nocturno")

    [ {}, { first: 3 }, { last: 3 }, { first: 2, after: nil } ].each do |variables|
      body = similar("fuga de agua", **variables)

      assert_nil body["errors"]
      assert_equal [], body.dig("data", "similarComplaints", "nodes")
      assert_equal [ 0, nil, nil ], body.dig("data", "similarComplaints").values_at("totalCount", "rangeStart", "rangeEnd")
      assert_equal false, page_info(body)["hasNextPage"]
      assert_equal false, page_info(body)["hasPreviousPage"]
    end
  end

  test "text without useful terms returns an empty connection" do
    make("Fuga de agua")

    [ "el de la y en un para", "!!! ??? ...", "12:34" ].each do |text|
      body = similar(text)

      assert_nil body["errors"], text
      assert_equal [], body.dig("data", "similarComplaints", "nodes")
    end
  end

  # --- the 100 most relevant ---------------------------------------------------------------

  test "only the 100 most relevant visible complaints of the community are reachable" do
    now = Time.current.change(usec: 0)
    attrs = ->(title, description, created_at) do
      { building_id: @building.id, user_id: @resident.id, category_id: @category.id, title: title, description: description,
        created_at: created_at, updated_at: created_at }
    end
    strong = (0...103).map { |index| attrs.call("Fuga de agua", "Detalle", now - (index + 10).minutes) }
    # Newer, but only a description match: lower relevance than any strong one.
    weak = (0...5).map { |index| attrs.call("Problema general", "Fuga de agua", now + index.minutes) }
    Complaint.insert_all!(strong + weak)
    hidden = make("Fuga de agua", created_at: now + 1.day)
    hide(hidden)
    make("Fuga de agua", user: @foreign_resident, created_at: now + 2.days)

    strong_ids = Complaint.where(building: @building, title: "Fuga de agua", hidden_at: nil).order(created_at: :desc, id: :desc).pluck(:id)
    assert_equal 103, strong_ids.size
    expected = strong_ids.first(100)

    collected = []
    cursor = nil
    loop do
      body = similar("fuga de agua", first: 20, after: cursor)
      collected.concat(ids(body))
      break unless page_info(body)["hasNextPage"]

      cursor = page_info(body)["endCursor"]
    end

    assert_equal expected, collected
    assert_equal 100, collected.size
    assert_empty collected & weak_ids_of(weak)
    assert_not_includes collected, hidden.id

    tail = similar("fuga de agua", last: 20)
    assert_equal expected.last(20), ids(tail)
    assert_equal [ 100, 81, 100 ], tail.dig("data", "similarComplaints").values_at("totalCount", "rangeStart", "rangeEnd")
    assert_equal false, page_info(tail)["hasNextPage"]
  end

  def weak_ids_of(rows)
    Complaint.where(building: @building, title: "Problema general").pluck(:id).tap { |found| assert_equal rows.size, found.size }
  end

  # --- queries and input ----------------------------------------------------------------------

  test "does not grow with the number of results" do
    2.times { make("Fuga de agua") }
    small = count_queries { similar("fuga de agua") }
    6.times { make("Fuga de agua") }
    large = count_queries { similar("fuga de agua") }

    assert_equal small, large
  end

  test "similar complaints batch viewer support only when selected" do
    supported = make("Fuga de agua", user: create_user(building: @building))
    Complaint.support!(complaint_id: supported.id, by: @resident)
    5.times { make("Fuga de agua") }
    query = <<~GRAPHQL
      query($first: Int!, $includeSupport: Boolean!) {
        similarComplaints(text: "fuga de agua", first: $first) {
          nodes { id viewerHasSupported @include(if: $includeSupport) }
        }
      }
    GRAPHQL

    [ 1, 6 ].product([ true, false ]).each do |size, include_support|
      queries = count_queries(matching: /\bcomplaint_supports\b/i) do
        body = graphql_post(query, variables: { first: size, includeSupport: include_support }, token: @tokens.fetch(@resident.id))
        assert_nil body["errors"]
        nodes = body.dig("data", "similarComplaints", "nodes")
        assert_equal size, nodes.size
        if include_support
          nodes.each do |node|
            assert_equal supported.id.to_s == node.fetch("id"), node.fetch("viewerHasSupported")
          end
        end
      end
      assert_equal(include_support ? 1 : 0, queries)
    end
  end

  test "treats quotes, operators and special characters as plain text" do
    complaint = make("Fuga de agua")
    texts = [
      "fuga & | ! (agua) <-> :* \\ \"x\"",
      "'; DROP TABLE complaints; --",
      "\"fuga\" OR agua",
      "fuga' || (select 1) || '",
      "agua:* & !fuga",
      "%_ \\0 \u0007 ¿? ñandú"
    ]

    texts.each do |text|
      body = similar(text)

      assert_nil body["errors"], text
      assert_kind_of Array, body.dig("data", "similarComplaints", "nodes")
    end
    assert_equal [ complaint.id ], ids(similar("fuga & | ! (agua) <-> :* \\ \"x\""))
    assert_equal 1, Complaint.where(id: complaint.id).count
    assert_equal [ complaint.id ], ids(similar("fu\u0000ga"))
  end

  test "validates the text" do
    {
      "" => "blank", "   " => "blank", "\u0000" => "blank", " \u0000 \u0000 " => "blank", ("a" * 2201) => "too_long"
    }.each do |text, reason|
      body = similar(text)

      assert_response :ok
      assert_nil body["data"]
      assert_equal [ "VALIDATION_ERROR" ], error_codes(body)
      assert_equal({ "text" => [ reason ] }, body["errors"].first.dig("extensions", "details"))
    end
    assert_nil similar("a" * 2200)["errors"]
  end

  test "writes nothing and creates no session, support or event" do
    make("Fuga de agua")
    counts = -> { [ Complaint.count, ComplaintSupport.count, AuthToken.count, UsageEvent.count, Complaint.order(:id).pluck(:id, :updated_at, :supports_count) ] }
    before = counts.call
    writes = []
    subscriber = lambda do |*, payload|
      writes << payload[:sql] if payload[:sql].match?(/\A\s*(INSERT|UPDATE|DELETE)/i) && !payload[:sql].include?("auth_tokens")
    end

    ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") { similar("fuga de agua") }

    assert_equal before, counts.call
    assert_empty writes
  end
end
