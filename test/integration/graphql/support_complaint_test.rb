require "test_helper"

class GraphqlSupportComplaintTest < ActionDispatch::IntegrationTest
  setup do
    @building = create_building(name: "Torres del Sol")
    @other_building = create_building(name: "Vista Verde")
    @category = create_category
    @author = create_user(building: @building, name: "Zoilo Quintanilla", unit: "PH-777")
    @neighbor = create_user(building: @building, name: "Brunilda Ortega", unit: "PH-888")
    @admin = create_user(building: @building, role: :admin)
    @outsider = create_user(building: @other_building)
    @tokens = [ @author, @neighbor, @admin, @outsider ].to_h { |user| [ user.id, issue_session(user).last ] }
    @complaint = Complaint.open_for!(author: @author, category: @category, title: "Water leak", description: "The lobby floor is wet")
  end

  def support_via_graphql(complaint_id, user: @neighbor)
    graphql_post(GraphqlHelpers::SUPPORT_COMPLAINT_MUTATION,
                 variables: { complaintId: complaint_id.to_s }, token: user && @tokens[user.id])
  end

  def hide(complaint)
    complaint.update!(hidden_at: Time.current, hidden_by: @admin, hidden_reason: "Duplicate")
  end

  def assert_supports_unchanged(complaint, expected_count)
    assert_equal expected_count, complaint.reload.supports_count
    assert_equal expected_count, ComplaintSupport.where(complaint_id: complaint.id).count
  end

  test "requires authentication" do
    assert_no_difference "ComplaintSupport.count" do
      assert_unauthenticated support_via_graphql(@complaint.id, user: nil)
    end
  end

  test "support status belongs to the viewer and detail reflects a recorded support" do
    detail = "query($id: ID!) { complaint(id: $id) { id supportsCount viewerHasSupported viewerIsAuthor } }"
    query_detail = ->(user) do
      result = graphql_post(detail, variables: { id: @complaint.id.to_s }, token: @tokens.fetch(user.id))
      assert_nil result["errors"]
      result.dig("data", "complaint")
    end

    expected = { "id" => @complaint.id.to_s, "supportsCount" => 0, "viewerHasSupported" => false }
    assert_equal expected.merge("viewerIsAuthor" => true), query_detail.call(@author)
    assert_equal expected.merge("viewerIsAuthor" => false), query_detail.call(@neighbor)

    body = support_via_graphql(@complaint.id)

    assert_response :ok
    assert_nil body["errors"]
    supported = expected.merge("supportsCount" => 1, "viewerHasSupported" => true, "viewerIsAuthor" => false)
    assert_equal supported, body.dig("data", "supportComplaint", "complaint").slice(*supported.keys)
    assert_equal supported, query_detail.call(@neighbor)
    assert_supports_unchanged(@complaint, 1)
    assert ComplaintSupport.exists?(complaint_id: @complaint.id, user_id: @neighbor.id)
  end

  test "repeating a support succeeds without duplicating or counting again" do
    support_via_graphql(@complaint.id)

    assert_no_difference "ComplaintSupport.count" do
      3.times do
        body = support_via_graphql(@complaint.id)

        assert_nil body["errors"]
        assert_equal 1, body.dig("data", "supportComplaint", "complaint", "supportsCount")
        assert_equal true, body.dig("data", "supportComplaint", "complaint", "viewerHasSupported")
      end
    end
    assert_supports_unchanged(@complaint, 1)
  end

  test "rejects the author's support without writing a support or usage event" do
    assert_no_difference [ "ComplaintSupport.count", "UsageEvent.count" ] do
      body = support_via_graphql(@complaint.id, user: @author)

      assert_response :ok
      assert_nil body["data"]
      assert_equal [ "OWN_COMPLAINT" ], error_codes(body)
      assert_equal "No puedes apoyar tu propio reclamo.", body.dig("errors", 0, "message")
    end
    assert_supports_unchanged(@complaint, 0)
  end

  test "malformed ID, sanction and visibility take precedence over authorship" do
    hide(@complaint)
    assert_equal [ "NOT_FOUND" ], error_codes(support_via_graphql(@complaint.id, user: @author))

    Complaint.restore!(complaint_id: @complaint.id, by: @admin)
    create_user_sanction(user: @author)
    assert_equal [ "USER_SANCTIONED" ], error_codes(support_via_graphql(@complaint.id, user: @author))
    assert_equal [ "NOT_FOUND" ], error_codes(support_via_graphql("#{@complaint.id}abc", user: @author))
    assert_supports_unchanged(@complaint, 0)
  end

  test "administrators cannot support, even complaints that do not exist" do
    [ @complaint.id, 0, "abc" ].each do |id|
      body = support_via_graphql(id, user: @admin)

      assert_response :ok
      assert_nil body["data"]
      assert_equal [ "FORBIDDEN" ], error_codes(body)
    end
    assert_supports_unchanged(@complaint, 0)
  end

  test "unknown, hidden, other-community and malformed IDs all produce the same not found result" do
    hidden = Complaint.open_for!(author: @author, category: @category, title: "Hidden one", description: "Hidden")
    hide(hidden)
    reference = support_via_graphql(0)

    assert_nil reference["data"]
    assert_equal [ "NOT_FOUND" ], error_codes(reference)
    assert_equal "Reclamo no encontrado.", reference.dig("errors", 0, "message")

    {
      "hidden" => hidden.id,
      "other community" => @complaint.id,
      "digits followed by letters" => "#{@complaint.id}abc",
      "padded" => " #{@complaint.id}",
      "decimal" => "#{@complaint.id}.0",
      "negative" => "-#{@complaint.id}",
      "text" => "abc",
      "empty" => "",
      "huge" => "9" * 40
    }.each do |label, id|
      user = label == "other community" ? @outsider : @neighbor
      body = support_via_graphql(id, user: user)

      assert_response :ok
      assert_equal reference, body, "#{label} should be indistinguishable from an unknown complaint"
    end

    assert_supports_unchanged(@complaint, 0)
    assert_supports_unchanged(hidden, 0)
  end

  test "a malformed ID never supports the complaint whose number it starts with" do
    support_via_graphql("#{@complaint.id}abc")

    assert_supports_unchanged(@complaint, 0)
  end

  test "supports of different residents accumulate" do
    other = create_user(building: @building)
    @tokens[other.id] = issue_session(other).last

    support_via_graphql(@complaint.id)
    support_via_graphql(@complaint.id, user: other)

    assert_supports_unchanged(@complaint, 2)
  end

  test "rolls back the support when the counter update fails" do
    Complaint.define_singleton_method(:update_counters) { |*| raise "forced counter failure" }

    begin
      assert_raises(RuntimeError) { support_via_graphql(@complaint.id) }
    ensure
      Complaint.singleton_class.send(:remove_method, :update_counters)
    end

    assert_supports_unchanged(@complaint, 0)
  end
end
