require "test_helper"
require_relative "../../support/admin_complaint_setup"

# usageStats: aggregates of the participation events, administrators only.
class GraphqlUsageStatsTest < ActionDispatch::IntegrationTest
  include AdminComplaintSetup

  SANTIAGO = ReportPeriod.zone

  setup do
    build_admin_world
    @third = create_user(building: @building, name: "Tercer Residente")
    @tokens[@third.id] = issue_session(@third).last
  end

  # Records an event on a Santiago day, through the same write path as the app.
  def event(type, user, year, month, day, hour = 12)
    UsageEvent.record!(type, user: user, at: SANTIAGO.local(year, month, day, hour))
  end

  def created(user, *date)
    event(UsageEvent::COMPLAINT_CREATED, user, *date)
  end

  def supported(user, *date)
    event(UsageEvent::COMPLAINT_SUPPORTED, user, *date)
  end

  def usage(from: nil, to: nil, as: @admin)
    body = gql(GraphqlHelpers::USAGE_STATS_QUERY, { from: from, to: to }.compact, as: as)
    assert_nil body["errors"], body["errors"].inspect
    body.dig("data", "usageStats")
  end

  def weeks(stats)
    stats["weekly"].map { |week| [ week["weekStart"], week["publications"], week["newSupports"], week["participatingResidents"] ] }
  end

  def seed_example
    created(@resident, 2026, 11, 3)
    created(@resident, 2026, 11, 10)
    supported(@resident, 2026, 11, 4)
    supported(@supporter, 2026, 11, 4)
    supported(@supporter, 2026, 11, 11)
    created(@third, 2026, 11, 20)
    created(@foreign_resident, 2026, 11, 3) # another community
  end

  # --- formulas ------------------------------------------------------------------

  test "publications, new supports and unique participating residents, with weekly series" do
    seed_example

    stats = usage(from: "2026-11-02", to: "2026-11-29")

    assert_equal [ 3, 3, 3 ], stats.values_at("publications", "newSupports", "participatingResidents")
    assert_equal [ [ "2026-11-02", 1, 2, 2 ], [ "2026-11-09", 1, 1, 2 ], [ "2026-11-16", 1, 0, 1 ], [ "2026-11-23", 0, 0, 0 ] ], weeks(stats)
    assert_equal 3, stats["participatingResidents"]
    assert_equal 5, stats["weekly"].sum { |week| week["participatingResidents"] }, "weekly residents are unique per week and do not add up"
    assert_equal({ "from" => "2026-11-02", "to" => "2026-11-29", "timeZone" => "America/Santiago", "days" => 28 }, stats["period"])
  end

  test "a resident who publishes and supports counts once, and a support is not a publication" do
    created(@resident, 2026, 11, 3)
    supported(@resident, 2026, 11, 3)
    supported(@resident, 2026, 11, 4)

    stats = usage(from: "2026-11-02", to: "2026-11-08")

    assert_equal [ 1, 2, 1 ], stats.values_at("publications", "newSupports", "participatingResidents")
  end

  test "weeks are chronological, empty ones are zero and partial ones are clipped to the period" do
    created(@resident, 2026, 11, 4)

    stats = usage(from: "2026-11-04", to: "2026-11-18") # Wednesday to Wednesday

    assert_equal [ "2026-11-04", "2026-11-09", "2026-11-16" ], stats["weekly"].map { |week| week["weekStart"] }
    assert_equal [ "2026-11-08", "2026-11-15", "2026-11-18" ], stats["weekly"].map { |week| week["weekEnd"] }
    assert_equal [ 1, 0, 0 ], stats["weekly"].map { |week| week["publications"] }
  end

  test "a period without events is all zeros and still lists every week" do
    stats = usage(from: "2026-11-02", to: "2026-11-15")

    assert_equal [ 0, 0, 0 ], stats.values_at("publications", "newSupports", "participatingResidents")
    assert_equal [ [ "2026-11-02", 0, 0, 0 ], [ "2026-11-09", 0, 0, 0 ] ], weeks(stats)
    assert_nil stats["firstRecordedOn"]
  end

  test "the default period is the last 90 days like the other reports" do
    assert_equal({ "from" => ReportPeriod.new.from.iso8601, "to" => ReportPeriod.new.to.iso8601, "timeZone" => "America/Santiago", "days" => 90 }, usage["period"])
  end

  # --- period borders and clock changes ------------------------------------------------

  test "the first and the last day of the period are inside and the days around it outside" do
    created(@resident, 2026, 11, 1, 23)
    created(@resident, 2026, 11, 2, 0)
    created(@resident, 2026, 11, 8, 23)
    created(@resident, 2026, 11, 9, 0)

    stats = usage(from: "2026-11-02", to: "2026-11-08")

    assert_equal 2, stats["publications"]
    assert_equal [ [ "2026-11-02", 2, 0, 1 ] ], weeks(stats)
  end

  test "days of 23 and 25 hours are placed correctly (spring forward and fall back in Santiago)" do
    [ 5, 6, 7 ].each { |day| created(@resident, 2026, 9, day) } # Sunday the 6th lasts 23 hours
    [ 4, 5, 6 ].each { |day| supported(@supporter, 2026, 4, day) } # Saturday the 4th lasts 25 hours

    spring = usage(from: "2026-09-01", to: "2026-09-13")
    fall = usage(from: "2026-03-30", to: "2026-04-12")

    assert_equal [ [ "2026-09-01", 2, 0, 1 ], [ "2026-09-07", 1, 0, 1 ] ], weeks(spring).first(2)
    assert_equal [ [ "2026-03-30", 0, 2, 1 ], [ "2026-04-06", 0, 1, 1 ] ], weeks(fall).first(2)
    assert_equal 3, spring["publications"]
    assert_equal 3, fall["newSupports"]
  end

  # --- access, isolation, errors -------------------------------------------------------

  test "an administrator sees only the events of the own community" do
    seed_example

    own = usage(from: "2026-11-02", to: "2026-11-29")
    foreign = usage(from: "2026-11-02", to: "2026-11-29", as: @foreign_admin)

    assert_equal 3, own["publications"]
    assert_equal [ 1, 0, 1 ], foreign.values_at("publications", "newSupports", "participatingResidents")
    assert_equal "2026-11-03", foreign["firstRecordedOn"]
  end

  test "residents get FORBIDDEN and anonymous requests UNAUTHENTICATED" do
    body = gql(GraphqlHelpers::USAGE_STATS_QUERY, {}, as: @resident)
    assert_nil body["data"]
    assert_equal [ "FORBIDDEN" ], error_codes(body)

    assert_unauthenticated graphql_post(GraphqlHelpers::USAGE_STATS_QUERY)
  end

  test "an inverted or too long period is INVALID_PERIOD" do
    inverted = gql(GraphqlHelpers::USAGE_STATS_QUERY, { from: "2026-11-10", to: "2026-11-02" })
    too_long = gql(GraphqlHelpers::USAGE_STATS_QUERY, { from: "2025-01-01", to: "2026-11-02" })

    assert_equal [ "INVALID_PERIOD" ], error_codes(inverted)
    assert_equal "inverted", inverted["errors"].first.dig("extensions", "details", "reason")
    assert_equal "too_long", too_long["errors"].first.dig("extensions", "details", "reason")
  end

  # --- first recorded day -----------------------------------------------------------------

  test "firstRecordedOn is the earliest participation event of the community whatever the period" do
    supported(@supporter, 2026, 11, 11)
    created(@resident, 2026, 11, 20)
    create_usage_event(user: @resident, event_type: "login", created_at: SANTIAGO.local(2026, 1, 1)) # another type
    created(@foreign_resident, 2026, 2, 1) # another community

    assert_equal "2026-11-11", usage(from: "2026-11-15", to: "2026-11-30")["firstRecordedOn"]
    assert_equal "2026-11-11", usage(from: "2020-12-01", to: "2020-12-31")["firstRecordedOn"], "independent of the period"
    assert_equal "2026-02-01", usage(as: @foreign_admin)["firstRecordedOn"]
  end

  test "firstRecordedOn is null when the community has no participation events" do
    create_usage_event(user: @resident, event_type: "login")
    created(@foreign_resident, 2026, 2, 1)

    assert_nil usage["firstRecordedOn"]
  end

  # --- hiding keeps the usage history -----------------------------------------------------

  test "hiding and restoring complaints never change the usage statistics, unlike the complaint statistics" do
    first = open_complaint(title: "First complaint")
    open_complaint(title: "Second complaint")
    Complaint.support!(complaint_id: first.id, by: @supporter)
    before = usage
    complaints_before = gql(GraphqlHelpers::COMPLAINT_STATS_QUERY, {}).dig("data", "complaintStats", "totalComplaints")

    assert_nil hide(first)["errors"]
    hidden_usage = usage
    complaints_hidden = gql(GraphqlHelpers::COMPLAINT_STATS_QUERY, {}).dig("data", "complaintStats", "totalComplaints")
    assert_nil gql(GraphqlHelpers::RESTORE_COMPLAINT_MUTATION, { complaintId: first.id.to_s })["errors"]

    assert_equal [ 2, 1, 2 ], before.values_at("publications", "newSupports", "participatingResidents")
    assert_equal before, hidden_usage, "hiding keeps the history"
    assert_equal before, usage, "restoring does not replay it"
    assert_equal [ 2, 1 ], [ complaints_before, complaints_hidden ], "the operational panel does drop the hidden complaint"
  end

  test "the resolution figures come from complaintStats, not from the usage statistics" do
    complaint = open_complaint
    open_complaint(title: "Another one")
    update_status(complaint, "RESOLVED", note: "Fixed")

    stats = gql(GraphqlHelpers::COMPLAINT_STATS_QUERY, {}).dig("data", "complaintStats")

    assert_equal [ 1, 2 ], [ stats["byStatus"].find { |row| row["status"] == "RESOLVED" }["count"], stats["totalComplaints"] ]
    assert_nil gql("query { usageStats { resolved } }", {})["data"]
  end

  # --- no writes, bounded queries ------------------------------------------------------------

  test "querying writes nothing" do
    seed_example
    snapshot = lambda do
      [ UsageEvent.order(:id).pluck(:id, :event_type, :user_id, :created_at, :updated_at), Complaint.count, ComplaintSupport.count,
        StatusChange.count, ModerationIncident.count, UserSanction.count ]
    end

    before = snapshot.call
    usage(from: "2026-11-02", to: "2026-11-29")

    assert_equal before, snapshot.call
  end

  test "the number of SQL queries does not depend on the number of events or weeks" do
    created(@resident, 2026, 11, 3)
    variables = { from: "2026-11-02", to: "2026-11-29" }
    small = count_queries { gql(GraphqlHelpers::USAGE_STATS_QUERY, variables) }

    60.times { |index| supported(@supporter, 2026, 11, 2 + (index % 28)) }
    created(@third, 2026, 11, 12)
    large = count_queries { gql(GraphqlHelpers::USAGE_STATS_QUERY, variables) }

    assert_equal small, large
    assert_operator large, :<=, 8
  end

  test "events are filtered by community and approved types in SQL" do
    sql = []
    subscriber = ->(*, payload) { sql << payload[:sql] if payload[:name] != "SCHEMA" && payload[:sql].include?("usage_events") }
    ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") { usage(from: "2026-11-02", to: "2026-11-29") }

    assert_not_empty sql
    sql.each do |statement|
      assert_match(/"usage_events"\."building_id" = /, statement)
      assert_match(/"usage_events"\."event_type" IN \('complaint_created', 'complaint_supported'\)/, statement)
    end
  end
end
