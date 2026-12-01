require "test_helper"

# Integration tests of Query.assemblyReport. Authorization, period and privacy
# rules shared with complaintStats are covered in complaint_stats_test.rb.
class GraphqlAssemblyReportTest < ActionDispatch::IntegrationTest
  WINDOW = { from: "2026-06-08", to: "2026-06-21" }.freeze

  setup do
    @building = create_building(name: "Torres del Sol")
    @other_building = create_building(name: "Vista Verde")
    @elevators = create_category(name: "Elevators")
    @noise = create_category(name: "Noise")
    @gardens = create_category(name: "Gardens")

    @admin = create_user(building: @building, name: "Amadeo Valdivia", role: :admin)
    @other_admin = create_user(building: @other_building, name: "Lucia Herrera", role: :admin)
    @author = create_user(building: @building, name: "Zoilo Quintanilla", unit: "PH-777", email: "zoilo.quintanilla@example.com")
    @supporter = create_user(building: @building, name: "Brunilda Ortega", unit: "PH-888")
    @foreign_resident = create_user(building: @other_building, name: "Ernesto Vera")

    @tokens = [ @admin, @other_admin, @author ].to_h { |user| [ user.id, issue_session(user).last ] }
  end

  def report(user, **variables)
    graphql_post(GraphqlHelpers::ASSEMBLY_REPORT_QUERY, variables: variables, token: @tokens[user.id])
  end

  def report_of(body)
    assert_nil body["errors"], body["errors"].inspect
    body.dig("data", "assemblyReport")
  end

  def local(day, hour = 12)
    ReportPeriod.zone.local(2026, 6, day, hour)
  end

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

  test "the report carries the community, the period, the generation time and the summaries" do
    travel_to Time.utc(2026, 7, 1, 15, 30, 45) do
      make(category: @noise, status: :resolved, supporters: [ @supporter ])
      make(category: @elevators)

      data = report_of(report(@admin, **WINDOW))

      assert_equal({ "id" => @building.id.to_s, "name" => "Torres del Sol" }, data["community"])
      assert_equal({ "from" => "2026-06-08", "to" => "2026-06-21", "timeZone" => "America/Santiago", "days" => 14 }, data["period"])
      assert_equal "2026-07-01T15:30:45Z", data["generatedAt"]
      assert_equal 2, data["totalComplaints"]
      assert_equal [ [ "NEW", 1 ], [ "IN_REVIEW", 0 ], [ "IN_PROGRESS", 0 ], [ "RESOLVED", 1 ] ],
                   data["statusTotals"].map { |row| [ row["status"], row["count"] ] }
      assert_equal [ [ "Elevators", 1 ], [ "Noise", 1 ], [ "Gardens", 0 ] ],
                   data["categories"].map { |row| [ row.dig("category", "name"), row["count"] ] }
    end
  end

  test "prioritized complaints expose title, category, status and affected count only" do
    complaint = make(category: @elevators, status: :in_progress, supporters: [ @supporter ], title: "Stuck elevator")

    entry = report_of(report(@admin, **WINDOW))["prioritizedComplaints"].first

    assert_equal complaint.id.to_s, entry["id"]
    assert_equal "Stuck elevator", entry["title"]
    assert_equal "Elevators", entry.dig("category", "name")
    assert_equal "IN_PROGRESS", entry["status"]
    assert_equal 1, entry["affectedCount"]
    assert_equal [ "affectedCount", "anonymous", "category", "createdAt", "id", "status", "title" ], entry.keys.sort
  end

  test "the list is bounded by topLimit, 10 by default, and ordered by supports" do
    low = make(title: "low")
    high = make(supporters: [ @supporter ], title: "high")
    11.times { make }

    default = report_of(report(@admin, **WINDOW))["prioritizedComplaints"]
    limited = report_of(report(@admin, **WINDOW, topLimit: 2))["prioritizedComplaints"]

    assert_equal 10, default.size
    assert_equal high.id.to_s, default.first["id"]
    assert_equal 2, limited.size
    assert_equal [ 1, 0 ], limited.map { |row| row["affectedCount"] }
    assert_not_equal low.id.to_s, limited.first["id"]
    [ 0, 51 ].each do |limit|
      assert_equal [ "VALIDATION_ERROR" ], error_codes(report(@admin, **WINDOW, topLimit: limit))
    end
  end

  test "hidden complaints are excluded and anonymous ones are included without identity" do
    make(category: @noise, anonymous: true, supporters: [ @supporter ], title: "Late night music")
    hide(make(category: @gardens, supporters: [ @supporter ], status: :resolved, title: "Hidden one"))

    body = report(@admin, **WINDOW)
    data = report_of(body)

    assert_equal 1, data["totalComplaints"]
    assert_equal [ "Late night music" ], data["prioritizedComplaints"].map { |row| row["title"] }
    assert_equal true, data["prioritizedComplaints"].first["anonymous"]
    assert_equal 0, data["categories"].find { |row| row.dig("category", "name") == "Gardens" }["count"]
    [ "Zoilo", "Quintanilla", "PH-777", "zoilo.quintanilla@example.com", "Brunilda", "Ortega", "PH-888" ].each do |marker|
      assert_not_includes response.body, marker
    end
  end

  test "each administrator gets the report of their own community" do
    make(category: @noise)
    make(author: @foreign_resident, category: @elevators, at: local(11))
    make(author: @foreign_resident, category: @elevators, at: local(12))

    mine = report_of(report(@admin, **WINDOW))
    theirs = report_of(report(@other_admin, **WINDOW))

    assert_equal [ "Torres del Sol", 1 ], [ mine.dig("community", "name"), mine["totalComplaints"] ]
    assert_equal [ "Vista Verde", 2 ], [ theirs.dig("community", "name"), theirs["totalComplaints"] ]
  end

  test "an empty community returns zeros and an empty list" do
    data = report_of(report(@admin, **WINDOW))

    assert_equal 0, data["totalComplaints"]
    assert_equal [ 0, 0, 0, 0 ], data["statusTotals"].map { |row| row["count"] }
    assert_equal [ 0 ], data["categories"].map { |row| row["count"] }.uniq
    assert_empty data["prioritizedComplaints"]
  end

  test "totals, statuses, categories and ranking match complaintStats, even in one request" do
    make(category: @noise, status: :in_review, supporters: [ @supporter ])
    make(category: @elevators, status: :resolved)
    make(category: @elevators, anonymous: true, supporters: [ @supporter ])
    hide(make(category: @gardens))
    make(at: ReportPeriod.zone.local(2026, 5, 1)) # outside the period

    query = <<~GRAPHQL
      query($from: ISO8601Date, $to: ISO8601Date) {
        complaintStats(from: $from, to: $to) {
          totalComplaints byStatus { status count } byCategory { category { id } count }
          topComplaints { id affectedCount } period { from to timeZone days }
        }
        assemblyReport(from: $from, to: $to) {
          totalComplaints statusTotals { status count } categories { category { id } count }
          prioritizedComplaints { id affectedCount } period { from to timeZone days }
        }
      }
    GRAPHQL
    body = graphql_post(query, variables: WINDOW, token: @tokens[@admin.id])
    stats = body.dig("data", "complaintStats")
    assembly = body.dig("data", "assemblyReport")

    assert_nil body["errors"]
    assert_equal 3, stats["totalComplaints"]
    assert_equal stats["totalComplaints"], assembly["totalComplaints"]
    assert_equal stats["byStatus"], assembly["statusTotals"]
    assert_equal stats["byCategory"], assembly["categories"]
    assert_equal stats["topComplaints"], assembly["prioritizedComplaints"]
    assert_equal stats["period"], assembly["period"]
  end

  test "the number of SQL queries is bounded and does not grow with the data" do
    make
    token = @tokens[@admin.id]
    variables = WINDOW.merge(topLimit: 50)

    small = count_queries { graphql_post(GraphqlHelpers::ASSEMBLY_REPORT_QUERY, variables: variables, token: token) }
    categories = [ @noise, @elevators, @gardens ]
    30.times { |index| make(category: categories[index % 3], supporters: [ @supporter ]) }
    large = count_queries { graphql_post(GraphqlHelpers::ASSEMBLY_REPORT_QUERY, variables: variables, token: token) }

    assert_equal small, large
    assert_operator large, :<=, 12
  end
end
