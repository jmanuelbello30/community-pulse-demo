require "test_helper"
require_relative "../../support/admin_complaint_setup"

# Hiding removes a complaint from every public list, statistic, ranking and
# report of the community (increment 4); restoring brings it back.
class GraphqlAdminComplaintMetricsTest < ActionDispatch::IntegrationTest
  include AdminComplaintSetup

  setup do
    build_admin_world
    @keep = open_complaint(title: "Kept complaint")
    @target = open_complaint(title: "Target complaint", category: @other_category)
    Complaint.support!(complaint_id: @target.id, by: @supporter)
  end

  def stats
    body = gql(GraphqlHelpers::COMPLAINT_STATS_QUERY, {})
    assert_nil body["errors"], body["errors"].inspect
    body.dig("data", "complaintStats")
  end

  def report
    body = gql(GraphqlHelpers::ASSEMBLY_REPORT_QUERY, {})
    assert_nil body["errors"], body["errors"].inspect
    body.dig("data", "assemblyReport")
  end

  def public_list_ids
    graphql_post(GraphqlHelpers::COMPLAINTS_QUERY, token: token_for(@resident)).dig("data", "complaints", "nodes").map { |node| node["id"].to_i }
  end

  def by_status(figures, key)
    figures.fetch(key).to_h { |row| [ row["status"], row["count"] ] }
  end

  def by_category(figures, key)
    figures.fetch(key).to_h { |row| [ row.dig("category", "id").to_i, row["count"] ] }
  end

  test "hiding removes the complaint from lists, statistics, rankings and the report" do
    assert_equal 2, stats["totalComplaints"]
    assert_equal 1, stats["supportsSum"]
    assert_equal [ @target.id, @keep.id ], stats["topComplaints"].map { |row| row["id"].to_i }

    hide(@target)

    assert_equal [ @keep.id ], public_list_ids
    figures = stats
    assert_equal 1, figures["totalComplaints"]
    assert_equal 0, figures["supportsSum"]
    assert_equal [ @keep.id ], figures["topComplaints"].map { |row| row["id"].to_i }
    assert_equal 0, by_category(figures, "byCategory").fetch(@other_category.id)
    assert_equal 1, by_status(figures, "byStatus").fetch("NEW")
    assert_equal 1, figures["weekly"].sum { |week| week["count"] }

    summary = report
    assert_equal 1, summary["totalComplaints"]
    assert_equal [ @keep.id ], summary["prioritizedComplaints"].map { |row| row["id"].to_i }
    assert_equal 0, by_category(summary, "categories").fetch(@other_category.id)
    assert_equal 1, by_status(summary, "statusTotals").fetch("NEW")
  end

  test "restoring brings the complaint back with its supports" do
    hide(@target)
    restore(@target)

    assert_equal [ @target.id, @keep.id ], public_list_ids
    figures = stats
    assert_equal 2, figures["totalComplaints"]
    assert_equal 1, figures["supportsSum"]
    assert_equal [ @target.id, @keep.id ], figures["topComplaints"].map { |row| row["id"].to_i }
    assert_equal 1, by_category(figures, "byCategory").fetch(@other_category.id)
    assert_equal 2, report["totalComplaints"]
  end

  test "restoring a complaint outside the period filters keeps it out" do
    @target.update_columns(created_at: 200.days.ago)
    hide(@target)
    restore(@target)

    assert_equal 1, stats["totalComplaints"]
    assert_equal [ @keep.id, @target.id ], public_list_ids
  end

  test "a status change is reflected in the statistics and in the report" do
    update_status(@target, "RESOLVED", note: "Fixed")

    assert_equal({ "NEW" => 1, "IN_REVIEW" => 0, "IN_PROGRESS" => 0, "RESOLVED" => 1 }, by_status(stats, "byStatus"))
    assert_equal({ "NEW" => 1, "IN_REVIEW" => 0, "IN_PROGRESS" => 0, "RESOLVED" => 1 }, by_status(report, "statusTotals"))
  end

  test "changing the status of a hidden complaint does not bring it into the statistics" do
    hide(@target)
    update_status(@target, "RESOLVED", note: "Fixed")

    assert_equal 1, stats["totalComplaints"]
    assert_equal 0, by_status(stats, "byStatus").fetch("RESOLVED")
    restore(@target)
    assert_equal 1, by_status(stats, "byStatus").fetch("RESOLVED")
  end

  test "another community statistics are never affected" do
    foreign = open_complaint(author: @foreign_resident)
    before = gql(GraphqlHelpers::COMPLAINT_STATS_QUERY, {}, as: @foreign_admin).dig("data", "complaintStats", "totalComplaints")

    hide(@target)
    assert_not_found hide(foreign, "Not mine")

    assert_equal before, gql(GraphqlHelpers::COMPLAINT_STATS_QUERY, {}, as: @foreign_admin).dig("data", "complaintStats", "totalComplaints")
    assert_nil foreign.reload.hidden_at
  end
end
