require "test_helper"

# Integration tests of Query.complaintStats and of the shared rules of the
# report fields (authorization, period, visibility, privacy). The assembly
# report has its own file for what is specific to it.
class GraphqlComplaintStatsTest < ActionDispatch::IntegrationTest
  AUTHOR_NAME = "Zoilo Quintanilla".freeze
  AUTHOR_UNIT = "PH-777".freeze
  AUTHOR_EMAIL = "zoilo.quintanilla@example.com".freeze
  SUPPORTER_NAME = "Brunilda Ortega".freeze
  SUPPORTER_UNIT = "PH-888".freeze
  IDENTITY_MARKERS = [ "Zoilo", "Quintanilla", AUTHOR_UNIT, AUTHOR_EMAIL, "Brunilda", "Ortega", SUPPORTER_UNIT ].freeze

  # June 8 to 21, 2026 is two full Monday-to-Sunday weeks, in winter time (UTC-4).
  WINDOW = { from: "2026-06-08", to: "2026-06-21" }.freeze

  setup do
    @building = create_building(name: "Torres del Sol")
    @other_building = create_building(name: "Vista Verde")
    @elevators = create_category(name: "Elevators")
    @noise = create_category(name: "Noise")
    @gardens = create_category(name: "Gardens")
    @lighting = create_category(name: "Lighting")

    @admin = create_user(building: @building, name: "Amadeo Valdivia", role: :admin)
    @other_admin = create_user(building: @other_building, name: "Lucia Herrera", role: :admin)
    @author = create_user(building: @building, name: AUTHOR_NAME, unit: AUTHOR_UNIT, email: AUTHOR_EMAIL)
    @supporter = create_user(building: @building, name: SUPPORTER_NAME, unit: SUPPORTER_UNIT)
    @supporter_two = create_user(building: @building, name: "Casimiro Landa")
    @supporter_three = create_user(building: @building, name: "Dorotea Pinto")
    @foreign_resident = create_user(building: @other_building, name: "Ernesto Vera")

    @tokens = [ @admin, @other_admin, @author, @supporter, @foreign_resident ].to_h { |user| [ user.id, issue_session(user).last ] }
  end

  # --- helpers ---------------------------------------------------------------

  def stats(user, **variables)
    graphql_post(GraphqlHelpers::COMPLAINT_STATS_QUERY, variables: variables, token: @tokens[user.id])
  end

  def data_of(body)
    assert_nil body["errors"], body["errors"].inspect
    body.dig("data", "complaintStats")
  end

  def local(day, hour = 12, minute = 0, second = 0, month: 6)
    ReportPeriod.zone.local(2026, month, day, hour, minute, second)
  end

  # Creates a complaint and any requested supports through the domain methods,
  # then places it at +at+ with the wanted status.
  def make(author: @author, category: @noise, at: local(10), anonymous: false, supporters: [], status: nil,
           title: "Complaint #{SecureRandom.hex(3)}")
    complaint = Complaint.open_for!(author: author, category: category, title: title,
                                    description: "Details", anonymous: anonymous)
    supporters.each { |supporter| Complaint.support!(complaint_id: complaint.id, by: supporter) }
    complaint.update_columns(created_at: at)
    complaint.update!(status: status) if status
    complaint
  end

  def hide(complaint)
    complaint.update!(hidden_at: Time.current, hidden_by: @admin, hidden_reason: "Duplicate")
  end

  def counts_by(rows, key)
    rows.to_h { |row| [ row[key].is_a?(Hash) ? row[key]["name"] : row[key], row["count"] ] }
  end

  # --- authentication and permissions ---------------------------------------

  test "a request without a session is unauthenticated for both report queries" do
    [ GraphqlHelpers::COMPLAINT_STATS_QUERY, GraphqlHelpers::ASSEMBLY_REPORT_QUERY ].each do |query|
      assert_unauthenticated graphql_post(query, variables: WINDOW)
    end
  end

  test "an expired or revoked session is unauthenticated" do
    expired, expired_token = issue_session(@admin)
    expired.update_columns(expires_at: 1.minute.ago)
    revoked, revoked_token = issue_session(@admin)
    revoked.destroy!

    [ expired_token, revoked_token ].each do |token|
      assert_unauthenticated graphql_post(GraphqlHelpers::COMPLAINT_STATS_QUERY, variables: WINDOW, token: token)
    end
  end

  test "a resident is forbidden from both report queries and receives no data" do
    [ GraphqlHelpers::COMPLAINT_STATS_QUERY, GraphqlHelpers::ASSEMBLY_REPORT_QUERY ].each do |query|
      body = graphql_post(query, variables: WINDOW, token: @tokens[@author.id])

      assert_response :ok
      assert_nil body["data"]
      assert_equal [ "FORBIDDEN" ], error_codes(body)
      assert_equal "Solo los administradores pueden consultar esta información.", body["errors"].first["message"]
    end
  end

  test "aliases and fragments cannot bypass the role check" do
    query = <<~GRAPHQL
      query { first: complaintStats { ...Fields } second: complaintStats { ...Fields } }
      fragment Fields on ComplaintStats { totalComplaints }
    GRAPHQL

    assert_equal [ "FORBIDDEN", "FORBIDDEN" ], error_codes(graphql_post(query, token: @tokens[@author.id]))
    assert_equal [ "UNAUTHENTICATED", "UNAUTHENTICATED" ], error_codes(graphql_post(query))
  end

  test "an administrator is allowed" do
    body = stats(@admin, **WINDOW)

    assert_not_nil data_of(body)
  end

  test "other queries keep their previous access rules" do
    resident_token = @tokens[@author.id]

    assert_nil graphql_post(GraphqlHelpers::COMPLAINTS_QUERY, token: resident_token)["errors"]
    assert_nil graphql_post(GraphqlHelpers::COMPLAINTS_QUERY, token: @tokens[@admin.id])["errors"]
    assert_nil graphql_post(GraphqlHelpers::CATEGORIES_QUERY, token: resident_token)["errors"]
    assert_equal [ "FORBIDDEN" ], error_codes(graphql_post(GraphqlHelpers::CREATE_COMPLAINT_MUTATION,
      variables: { title: "x", description: "y", categoryId: @noise.id.to_s }, token: @tokens[@admin.id]))
  end

  # --- community isolation ----------------------------------------------------

  test "each administrator sees only the complaints of their own community" do
    make(category: @noise)
    make(category: @noise)
    make(author: @foreign_resident, category: @elevators, at: local(11))

    mine = data_of(stats(@admin, **WINDOW))
    theirs = data_of(stats(@other_admin, **WINDOW))

    assert_equal 2, mine["totalComplaints"]
    assert_equal({ "Elevators" => 0, "Gardens" => 0, "Lighting" => 0, "Noise" => 2 }, counts_by(mine["byCategory"], "category"))
    assert_equal 1, theirs["totalComplaints"]
    assert_equal({ "Elevators" => 1, "Gardens" => 0, "Lighting" => 0, "Noise" => 0 }, counts_by(theirs["byCategory"], "category"))
    assert_equal 1, theirs["topComplaints"].size
    assert_empty mine["topComplaints"].map { |row| row["id"] } & theirs["topComplaints"].map { |row| row["id"] }
  end

  # --- visibility and anonymity -------------------------------------------------

  test "hidden complaints are excluded from every aggregate and list" do
    make(category: @noise)
    hidden = make(category: @gardens, supporters: [ @supporter, @supporter_two ], status: :resolved)
    hide(hidden)

    data = data_of(stats(@admin, **WINDOW))

    assert_equal 1, data["totalComplaints"]
    assert_equal 0, data["supportsSum"]
    assert_equal({ "NEW" => 1, "IN_REVIEW" => 0, "IN_PROGRESS" => 0, "RESOLVED" => 0 }, counts_by(data["byStatus"], "status"))
    assert_equal 0, counts_by(data["byCategory"], "category")["Gardens"]
    assert_equal 1, data["weekly"].sum { |week| week["count"] }
    assert_not_includes data["topComplaints"].map { |row| row["id"] }, hidden.id.to_s
  end

  test "anonymous complaints count like any other and never reveal an identity" do
    make(author: @author, category: @noise, anonymous: true, supporters: [ @supporter ], title: "Late night music")
    make(author: @author, category: @elevators, anonymous: false, supporters: [ @supporter ], title: "Stuck elevator")

    [ GraphqlHelpers::COMPLAINT_STATS_QUERY, GraphqlHelpers::ASSEMBLY_REPORT_QUERY ].each do |query|
      body = graphql_post(query, variables: WINDOW, token: @tokens[@admin.id])

      assert_nil body["errors"]
      IDENTITY_MARKERS.each { |marker| assert_not_includes response.body, marker, "#{marker.inspect} leaked" }
    end

    data = data_of(stats(@admin, **WINDOW))
    assert_equal 2, data["totalComplaints"]
    assert_equal 1, counts_by(data["byCategory"], "category")["Noise"]
    ranked = data["topComplaints"].find { |row| row["title"] == "Late night music" }
    assert_equal true, ranked["anonymous"]
  end

  # --- metrics ------------------------------------------------------------------

  test "supports are not multiplied when counting complaints and the sum matches supports_count" do
    first = make(category: @noise, supporters: [ @supporter, @supporter_two, @supporter_three ])
    Complaint.support!(complaint_id: first.id, by: @supporter) # a repeated support changes nothing
    second = make(category: @noise, supporters: [ @supporter ])
    make(category: @elevators)

    data = data_of(stats(@admin, **WINDOW))

    assert_equal 3, data["totalComplaints"]
    assert_equal 3 + 1, data["supportsSum"]
    assert_equal({ first.id.to_s => 3, second.id.to_s => 1 }, data["topComplaints"].first(2).to_h { |row| [ row["id"], row["affectedCount"] ] })
    assert_equal 3, counts_by(data["byStatus"], "status").values.sum
    assert_equal 3, counts_by(data["byCategory"], "category").values.sum
    assert_equal 3, data["weekly"].sum { |week| week["count"] }
  end

  test "the sum of supports counts a resident once per complaint they support" do
    make(supporters: [ @supporter ])
    make(supporters: [ @supporter ])

    data = data_of(stats(@admin, **WINDOW))

    assert_equal 2, data["totalComplaints"]
    assert_equal 2, data["supportsSum"] # @supporter appears once per complaint; neither author is counted.
  end

  test "statuses report the current status of the complaints created in the period" do
    make(status: :in_review)
    make(status: :in_progress)
    make(status: :in_progress)
    make(at: local(1, month: 5), status: :resolved) # created before the period

    data = data_of(stats(@admin, **WINDOW))

    assert_equal [ "NEW", "IN_REVIEW", "IN_PROGRESS", "RESOLVED" ], data["byStatus"].map { |row| row["status"] }
    assert_equal [ 0, 1, 2, 0 ], data["byStatus"].map { |row| row["count"] }
  end

  test "categories without complaints appear with zero and are ordered by count, name and id" do
    2.times { make(category: @noise) }
    2.times { make(category: @elevators) }
    make(category: @lighting)

    data = data_of(stats(@admin, **WINDOW))

    assert_equal [ [ "Elevators", 2 ], [ "Noise", 2 ], [ "Lighting", 1 ], [ "Gardens", 0 ] ],
                 data["byCategory"].map { |row| [ row.dig("category", "name"), row["count"] ] }
  end

  test "an empty community returns zeros and empty lists" do
    data = data_of(stats(@admin, **WINDOW))

    assert_equal 0, data["totalComplaints"]
    assert_equal 0, data["supportsSum"]
    assert_equal [ 0, 0, 0, 0 ], data["byStatus"].map { |row| row["count"] }
    assert_equal 4, data["byCategory"].size
    assert_equal [ 0 ], data["byCategory"].map { |row| row["count"] }.uniq
    assert_equal [ [ "2026-06-08", "2026-06-14", 0 ], [ "2026-06-15", "2026-06-21", 0 ] ],
                 data["weekly"].map { |week| [ week["weekStart"], week["weekEnd"], week["count"] ] }
    assert_empty data["topComplaints"]
  end

  # --- period, boundaries and time zone ---------------------------------------------

  test "the response states the effective period and the time zone" do
    data = data_of(stats(@admin, from: "2026-06-10", to: "2026-06-12"))

    assert_equal({ "from" => "2026-06-10", "to" => "2026-06-12", "timeZone" => "America/Santiago", "days" => 3 }, data["period"])
  end

  test "without arguments the period is the last 90 days ending today in Santiago" do
    travel_to Time.utc(2026, 6, 16, 2, 30) do # still June 15 in Santiago
      make(at: local(15, 22, 0))
      make(at: local(18, 12, 0, month: 3))   # first day of the period
      make(at: local(17, 23, 59, 59, month: 3)) # one second before it

      data = data_of(stats(@admin))

      assert_equal({ "from" => "2026-03-18", "to" => "2026-06-15", "timeZone" => "America/Santiago", "days" => 90 }, data["period"])
      assert_equal 2, data["totalComplaints"]
    end
  end

  test "with only from the period ends today and with only to it spans 90 days" do
    travel_to Time.utc(2026, 6, 15, 16) do
      assert_equal({ "from" => "2026-06-01", "to" => "2026-06-15", "timeZone" => "America/Santiago", "days" => 15 },
                   data_of(stats(@admin, from: "2026-06-01"))["period"])
      assert_equal({ "from" => "2026-02-01", "to" => "2026-05-01", "timeZone" => "America/Santiago", "days" => 90 },
                   data_of(stats(@admin, to: "2026-05-01"))["period"])
    end
  end

  test "both ends are included and the day after to is excluded" do
    make(at: Time.utc(2026, 6, 10, 3, 59, 59), title: "before from") # June 9, 23:59:59 in Santiago
    make(at: Time.utc(2026, 6, 10, 4, 0, 0), title: "first second")  # June 10, 00:00:00
    make(at: Time.utc(2026, 6, 13, 3, 59, 59), title: "last second") # June 12, 23:59:59
    make(at: Time.utc(2026, 6, 13, 4, 0, 0), title: "after to")      # June 13, 00:00:00

    data = data_of(stats(@admin, from: "2026-06-10", to: "2026-06-12"))

    assert_equal 2, data["totalComplaints"]
    assert_equal [ "first second", "last second" ], data["topComplaints"].map { |row| row["title"] }.sort
  end

  test "a late evening complaint belongs to its Santiago day even when UTC is already the next day" do
    make(at: local(12, 23, 30)) # June 13 03:30 UTC

    assert_equal 1, data_of(stats(@admin, from: "2026-06-12", to: "2026-06-12"))["totalComplaints"]
    assert_equal 0, data_of(stats(@admin, from: "2026-06-13", to: "2026-06-13"))["totalComplaints"]
  end

  test "the week changes on Monday in Santiago and not in UTC" do
    make(at: local(14, 23, 30)) # Sunday night, already Monday in UTC
    make(at: local(15, 0, 30))  # Monday just after midnight

    data = data_of(stats(@admin, **WINDOW))

    assert_equal [ [ "2026-06-08", "2026-06-14", 1 ], [ "2026-06-15", "2026-06-21", 1 ] ],
                 data["weekly"].map { |week| [ week["weekStart"], week["weekEnd"], week["count"] ] }
  end

  test "the end weeks are clipped to the period and empty weeks keep a zero" do
    make(at: local(11))
    make(at: local(26))

    data = data_of(stats(@admin, from: "2026-06-10", to: "2026-06-28"))

    assert_equal [ [ "2026-06-10", "2026-06-14", 1 ], [ "2026-06-15", "2026-06-21", 0 ],
                   [ "2026-06-22", "2026-06-28", 1 ] ],
                 data["weekly"].map { |week| [ week["weekStart"], week["weekEnd"], week["count"] ] }
  end

  test "a 366 day period spans 54 partial weeks with zeros and clipped ends" do
    first_sunday = "2026-01-04"
    last_monday = "2027-01-04"
    make(at: ReportPeriod.zone.local(2026, 1, 4, 23, 0))
    make(at: ReportPeriod.zone.local(2026, 7, 1, 12, 0))
    make(at: ReportPeriod.zone.local(2027, 1, 4, 0, 0))

    data = data_of(stats(@admin, from: first_sunday, to: last_monday))

    assert_equal 366, data["period"]["days"]
    weekly = data["weekly"]
    assert_equal 54, weekly.size
    assert_equal [ first_sunday, first_sunday, 1 ], weekly.first.values_at("weekStart", "weekEnd", "count")
    assert_equal [ last_monday, last_monday, 1 ], weekly.last.values_at("weekStart", "weekEnd", "count")
    assert_equal 3, weekly.sum { |week| week["count"] }
    assert_equal 51, weekly.count { |week| week["count"].zero? }
    assert_equal 366, weekly.sum { |week| (Date.parse(week["weekEnd"]) - Date.parse(week["weekStart"])).to_i + 1 }
  end

  test "the day and the week stay correct when daylight saving time ends" do
    # Chile returns to UTC-4 at the end of Saturday April 4, 2026: that day lasts 25 hours.
    make(at: Time.utc(2026, 4, 5, 3, 59, 59), title: "last second of April 4")
    make(at: Time.utc(2026, 4, 5, 4, 0, 0), title: "first second of April 5")
    make(at: Time.utc(2026, 4, 6, 3, 59, 59), title: "last second of April 5")
    make(at: Time.utc(2026, 4, 6, 4, 0, 0), title: "first second of April 6")

    one_day = data_of(stats(@admin, from: "2026-04-04", to: "2026-04-04"))
    assert_equal [ "last second of April 4" ], one_day["topComplaints"].map { |row| row["title"] }

    weekly = data_of(stats(@admin, from: "2026-04-01", to: "2026-04-12"))["weekly"]
    assert_equal [ [ "2026-04-01", "2026-04-05", 3 ], [ "2026-04-06", "2026-04-12", 1 ] ],
                 weekly.map { |week| [ week["weekStart"], week["weekEnd"], week["count"] ] }
  end

  test "the day and the week stay correct when daylight saving time starts" do
    # Chile moves to UTC-3 at the start of Sunday September 6, 2026: that day lasts 23 hours.
    make(at: Time.utc(2026, 9, 7, 2, 59, 59), title: "last second of September 6")
    make(at: Time.utc(2026, 9, 7, 3, 0, 0), title: "first second of September 7")

    one_day = data_of(stats(@admin, from: "2026-09-06", to: "2026-09-06"))
    assert_equal [ "last second of September 6" ], one_day["topComplaints"].map { |row| row["title"] }

    weekly = data_of(stats(@admin, from: "2026-09-01", to: "2026-09-13"))["weekly"]
    assert_equal [ [ "2026-09-01", "2026-09-06", 1 ], [ "2026-09-07", "2026-09-13", 1 ] ],
                 weekly.map { |week| [ week["weekStart"], week["weekEnd"], week["count"] ] }
  end

  test "the period filters by created_at and not by updated_at" do
    old = make(at: local(1, month: 5))
    old.update!(status: :resolved) # updated_at is now, created_at is far before the period

    assert_equal 0, data_of(stats(@admin, **WINDOW))["totalComplaints"]
  end

  # --- invalid periods -----------------------------------------------------------------

  test "an inverted period is rejected with INVALID_PERIOD" do
    body = stats(@admin, from: "2026-06-12", to: "2026-06-11")

    assert_response :ok
    assert_nil body["data"]
    assert_equal [ "INVALID_PERIOD" ], error_codes(body)
    assert_equal({ "reason" => "inverted" }, body["errors"].first.dig("extensions", "details"))
  end

  test "a period longer than 366 days is rejected and 366 is accepted" do
    too_long = stats(@admin, from: "2026-01-01", to: "2027-01-02")
    assert_equal [ "INVALID_PERIOD" ], error_codes(too_long)
    assert_equal({ "reason" => "too_long" }, too_long["errors"].first.dig("extensions", "details"))

    assert_nil stats(@admin, from: "2026-01-01", to: "2027-01-01")["errors"]
  end

  test "malformed dates are rejected by the date scalar before running" do
    [ "2026-13-40", "hola", "2026-02-30", "" ].each do |value|
      body = stats(@admin, from: value, to: "2026-06-12")

      assert_response :ok, value
      assert_nil body["data"], value
      assert_not_empty body["errors"], value
    end
  end

  test "a numeric or null period argument is not accepted as a date" do
    assert_not_empty stats(@admin, from: 20260101, to: "2026-06-12")["errors"]
    assert_nil stats(@admin, from: nil, to: nil)["errors"] # null means "not given"
  end

  # --- ranking -------------------------------------------------------------------------------

  test "the ranking orders by supports, then newest creation, then highest id" do
    fourth = create_user(building: @building, name: "Fabiola Rojas")
    older_three = make(supporters: [ @supporter, @supporter_two ], at: local(10), title: "older three")
    same_time_first = make(supporters: [ @supporter, @supporter_two ], at: local(12), title: "same time lower id")
    same_time_second = make(supporters: [ @supporter, @supporter_two ], at: local(12), title: "same time higher id")
    newest_three = make(supporters: [ @supporter, @supporter_two ], at: local(14), title: "newest three")
    five = make(supporters: [ @supporter, @supporter_two, @supporter_three, fourth ], at: local(9), title: "five")
    one = make(at: local(20), title: "one")

    data = data_of(stats(@admin, **WINDOW))

    assert_equal [ five, newest_three, same_time_second, same_time_first, older_three, one ].map { |c| c.id.to_s },
                 data["topComplaints"].map { |row| row["id"] }
    assert_equal [ 4, 2, 2, 2, 2, 0 ], data["topComplaints"].map { |row| row["affectedCount"] }
    assert_operator same_time_second.id, :>, same_time_first.id
  end

  test "the ranking has 10 entries by default and topLimit changes it between 1 and 50" do
    12.times { make }

    assert_equal 10, data_of(stats(@admin, **WINDOW))["topComplaints"].size
    assert_equal 3, data_of(stats(@admin, **WINDOW, topLimit: 3))["topComplaints"].size
    assert_equal 1, data_of(stats(@admin, **WINDOW, topLimit: 1))["topComplaints"].size
    assert_equal 12, data_of(stats(@admin, **WINDOW, topLimit: 50))["topComplaints"].size
    assert_equal 10, data_of(stats(@admin, **WINDOW, topLimit: nil))["topComplaints"].size
  end

  test "a topLimit outside 1 to 50 is rejected" do
    [ 0, -1, 51, 1000 ].each do |limit|
      body = stats(@admin, **WINDOW, topLimit: limit)

      assert_nil body["data"], limit
      assert_equal [ "VALIDATION_ERROR" ], error_codes(body), limit
      assert_equal({ "topLimit" => [ "out_of_range" ] }, body["errors"].first.dig("extensions", "details"), limit)
    end
  end

  # --- queries ---------------------------------------------------------------------------------

  test "the number of SQL queries is bounded and does not grow with the data" do
    2.times { make(category: @noise) }
    token = @tokens[@admin.id]
    variables = WINDOW.merge(topLimit: 50)

    small = count_queries { graphql_post(GraphqlHelpers::COMPLAINT_STATS_QUERY, variables: variables, token: token) }

    categories = [ @noise, @elevators, @gardens, @lighting ]
    30.times { |index| make(category: categories[index % 4], at: local(8 + index % 14), supporters: [ @supporter ]) }
    large = count_queries { graphql_post(GraphqlHelpers::COMPLAINT_STATS_QUERY, variables: variables, token: token) }

    assert_equal small, large
    assert_operator large, :<=, 12
    assert_equal 32, data_of(graphql_post(GraphqlHelpers::COMPLAINT_STATS_QUERY, variables: variables, token: token))["totalComplaints"]
  end
end
