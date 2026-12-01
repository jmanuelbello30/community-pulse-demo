require "test_helper"
require_relative "../../support/admin_complaint_setup"

class GraphqlAdminComplaintQueriesTest < ActionDispatch::IntegrationTest
  include AdminComplaintSetup

  setup do
    build_admin_world
  end

  # Complaints are placed at distinct instants so the newest-first order is known.
  def make(age_days:, **attrs)
    complaint = open_complaint(**attrs)
    complaint.update_columns(created_at: age_days.days.ago)
    complaint
  end

  def listed(**variables)
    body = gql(GraphqlHelpers::ADMIN_COMPLAINTS_QUERY, variables)
    assert_nil body["errors"], body["errors"].inspect
    body.dig("data", "adminComplaints", "nodes").map { |node| node["id"].to_i }
  end

  def detail(complaint, **variables)
    gql(GraphqlHelpers::ADMIN_COMPLAINT_QUERY, { id: complaint.id.to_s }.merge(variables)).dig("data", "adminComplaint")
  end

  def add_history(complaint, count, at: nil, admin: @admin)
    Array.new(count) do |index|
      create_status_change(complaint: complaint, changed_by: admin, from_status: :new, to_status: :in_review,
                           note: "change #{index}", **(at ? { created_at: at } : {}))
    end
  end

  test "the list includes hidden complaints by default, newest first, and only of the community" do
    newest = make(age_days: 1)
    hidden = make(age_days: 2)
    oldest = make(age_days: 3)
    make(age_days: 1, author: @foreign_resident)
    hide(hidden)

    assert_equal [ newest.id, hidden.id, oldest.id ], listed
  end

  test "visibility filters, and null means the same as omitting it" do
    visible = make(age_days: 1)
    hidden = make(age_days: 2)
    hide(hidden)

    assert_equal [ visible.id ], listed(visibility: "VISIBLE")
    assert_equal [ hidden.id ], listed(visibility: "HIDDEN")
    assert_equal [ visible.id, hidden.id ], listed(visibility: "ALL")
    assert_equal [ visible.id, hidden.id ], listed
    assert_equal [ visible.id, hidden.id ], listed(visibility: nil)
  end

  test "category and status filters combine with visibility" do
    wanted = make(age_days: 1, category: @other_category)
    hidden_wanted = make(age_days: 2, category: @other_category)
    other = make(age_days: 3)
    update_status(wanted, "RESOLVED", note: "Fixed")
    update_status(hidden_wanted, "RESOLVED", note: "Fixed")
    update_status(other, "RESOLVED", note: "Fixed")
    hide(hidden_wanted)

    assert_equal [ wanted.id, hidden_wanted.id ], listed(categoryId: @other_category.id.to_s, status: "RESOLVED")
    assert_equal [ hidden_wanted.id ], listed(categoryId: @other_category.id.to_s, status: "RESOLVED", visibility: "HIDDEN")
    assert_equal [], listed(categoryId: "abc")
    assert_equal [], listed(status: "IN_REVIEW")
  end

  test "pagination reuses the existing cursors, limits and errors" do
    complaints = Array.new(5) { |index| make(age_days: index + 1) }

    body = gql(GraphqlHelpers::ADMIN_COMPLAINTS_QUERY, { first: 2 })
    page = body.dig("data", "adminComplaints")
    assert_equal complaints.first(2).map { |c| c.id.to_s }, page["nodes"].map { |node| node["id"] }
    assert page.dig("pageInfo", "hasNextPage")

    next_page = gql(GraphqlHelpers::ADMIN_COMPLAINTS_QUERY, { first: 10, after: page.dig("pageInfo", "endCursor") })
    assert_equal complaints.drop(2).map { |c| c.id.to_s }, next_page.dig("data", "adminComplaints", "nodes").map { |node| node["id"] }

    [ { first: -1 }, { last: -1 }, { after: "not-a-cursor" } ].each do |variables|
      assert_equal [ "INVALID_PAGINATION" ], error_codes(gql(GraphqlHelpers::ADMIN_COMPLAINTS_QUERY, variables)).uniq
    end
  end

  test "the page size is capped at 50 and defaults to 20" do
    complaint = open_complaint
    rows = Array.new(55) { |index| { complaint_id: complaint.id, changed_by_id: @admin.id, from_status: 0, to_status: 1, created_at: Time.current + index, updated_at: Time.current } }
    StatusChange.insert_all!(rows)

    assert_equal 20, detail(complaint).dig("statusHistory", "nodes").size
    assert_equal 50, detail(complaint, first: 100).dig("statusHistory", "nodes").size
  end

  test "the detail exposes the hiding data of a hidden complaint" do
    complaint = make(age_days: 1)
    hide(complaint, "Duplicate", as: @admin_two)

    node = detail(complaint)

    assert_equal true, node["hidden"]
    assert_equal "Duplicate", node["hiddenReason"]
    assert_equal({ "name" => "Bruno Admin" }, node["hiddenBy"])
    assert_not_nil node["hiddenAt"]
    assert_equal({ "name" => AdminComplaintSetup::AUTHOR_NAME, "unit" => AdminComplaintSetup::AUTHOR_UNIT }, node["author"])
  end

  test "the status history is oldest first with a stable tie-break and is paginated" do
    complaint = open_complaint
    same_instant = Time.current.change(usec: 0)
    first = add_history(complaint, 3, at: same_instant)
    later = create_status_change(complaint: complaint, changed_by: @admin_two, from_status: :in_review, to_status: :resolved,
                                 note: "last", created_at: same_instant + 1.minute)
    earlier = create_status_change(complaint: complaint, changed_by: @admin, from_status: :new, to_status: :new,
                                   note: "earliest", created_at: same_instant - 1.minute)
    expected = ([ earlier ] + first + [ later ]).map { |change| change.id.to_s }

    all = detail(complaint, first: 50)["statusHistory"]
    assert_equal expected, all["nodes"].map { |node| node["id"] }

    page = detail(complaint, first: 2)["statusHistory"]
    assert_equal expected.first(2), page["nodes"].map { |node| node["id"] }
    assert page.dig("pageInfo", "hasNextPage")
    rest = detail(complaint, first: 50, after: page.dig("pageInfo", "endCursor"))["statusHistory"]
    assert_equal expected.drop(2), rest["nodes"].map { |node| node["id"] }
    assert_equal [ "INVALID_PAGINATION" ], error_codes(gql(GraphqlHelpers::ADMIN_COMPLAINT_QUERY, { id: complaint.id.to_s, first: -3 })).uniq
  end

  test "the history shows administrator names, states, note and date, nothing else" do
    complaint = open_complaint
    update_status(complaint, "IN_REVIEW", note: "Looking", as: @admin_two)

    entry = detail(complaint).dig("statusHistory", "nodes").sole

    assert_equal({ "fromStatus" => "NEW", "toStatus" => "IN_REVIEW", "note" => "Looking", "changedBy" => { "name" => "Bruno Admin" } },
                 entry.slice("fromStatus", "toStatus", "note", "changedBy"))
    assert_not_nil entry["createdAt"]
    %w[email role unit id].each do |field|
      body = gql("query($id: ID!) { adminComplaint(id: $id) { statusHistory { nodes { changedBy { #{field} } } } } }", { id: complaint.id.to_s })
      assert_match(/doesn't exist on type 'ComplaintActor'/, body["errors"].first["message"])
    end
  end

  test "the list has no history field" do
    body = gql("query { adminComplaints { nodes { statusHistory { nodes { id } } } } }")

    assert_match(/Field 'statusHistory' doesn't exist on type 'AdminComplaint'/, body["errors"].first["message"])
  end

  test "the list needs the same queries for a few and for many complaints" do
    admins = [ @admin, @admin_two ]
    few = Array.new(2) { |index| make(age_days: index + 1, anonymous: index.odd?) }
    few.each { |complaint| hide(complaint, as: admins.sample) }
    gql(GraphqlHelpers::ADMIN_COMPLAINTS_QUERY, {}) # warms constants and caches
    queries_for_few = count_queries { gql(GraphqlHelpers::ADMIN_COMPLAINTS_QUERY, {}) }

    many = Array.new(12) { |index| make(age_days: index + 3, anonymous: index.even?, category: [ @category, @other_category ].sample, author: [ @resident, @supporter ].sample) }
    many.each_with_index { |complaint, index| hide(complaint, as: admins[index % 2]) if index.even? }
    queries_for_many = count_queries { gql(GraphqlHelpers::ADMIN_COMPLAINTS_QUERY, {}) }

    assert_equal 14, gql(GraphqlHelpers::ADMIN_COMPLAINTS_QUERY, {}).dig("data", "adminComplaints", "nodes").size
    assert_equal queries_for_few, queries_for_many
  end

  test "the history needs the same queries for a small and for a large page" do
    small = open_complaint(title: "Small history")
    large = open_complaint(title: "Large history", anonymous: true)
    add_history(small, 3)
    add_history(large, 45, admin: @admin_two)
    [ small, large ].each { |complaint| detail(complaint, first: 1) } # warm up

    small_queries = count_queries { detail(small, first: 2) }
    large_queries = count_queries { detail(large, first: 40) }

    assert_equal 2, detail(small, first: 2).dig("statusHistory", "nodes").size
    assert_equal 40, detail(large, first: 40).dig("statusHistory", "nodes").size
    assert_equal small_queries, large_queries
  end
end
