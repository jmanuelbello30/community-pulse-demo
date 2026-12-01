require "test_helper"

class GraphqlSchemaSurfaceTest < ActionDispatch::IntegrationTest
  test "root fields are limited to the real entry points" do
    assert_equal [ "adminComplaint", "adminComplaints", "assemblyReport", "categories", "complaint", "complaintStats", "complaints", "me", "similarComplaints", "suggestedCategory", "usageStats" ], CommunityPulseSchema.query.fields.keys.sort
    assert_equal [ "createComplaint", "hideComplaint", "reportComplaint", "resolveComplaintReport", "restoreComplaint", "signIn", "signOut", "supportComplaint", "updateComplaintStatus" ], CommunityPulseSchema.mutation.fields.keys.sort
  end

  test "direct page is an optional integer exposed only by complaints" do
    fields = object_types.flat_map { |type| type.fields.values }.select { |field| field.arguments.key?("page") }

    assert_equal [ "Query.complaints" ], fields.map(&:path)
    assert_equal "Int", fields.first.arguments.fetch("page").type.to_type_signature
  end

  test "User is reachable only from Query.me and SignInPayload.user" do
    user_fields = object_types.flat_map do |type|
      type.fields.values.select { |field| field.type.unwrap == Types::UserType }.map { |field| "#{type.graphql_name}.#{field.graphql_name}" }
    end

    assert_equal [ "Query.me", "SignInPayload.user" ], user_fields.sort
  end

  test "Complaint reaches neither User nor any supporter identity" do
    reachable = reachable_object_types_from(Types::ComplaintType).map(&:graphql_name)

    assert_equal [ "Category", "Complaint", "ComplaintAuthor" ], reachable.sort
    assert_not_includes reachable, "User"
    assert_not_includes reachable, "ComplaintSupport"
    assert_equal [ "anonymous", "author", "category", "createdAt", "description", "hasPendingReports", "id", "resolution", "status", "supportsCount", "title", "viewerHasPendingReport", "viewerHasReported", "viewerHasSupported", "viewerIsAuthor" ],
                 Types::ComplaintType.fields.keys.sort
    assert_equal "String", Types::ComplaintType.fields.fetch("resolution").type.to_type_signature
    assert_equal "Boolean!", Types::ComplaintType.fields.fetch("viewerHasSupported").type.to_type_signature
    assert_equal "Boolean!", Types::ComplaintType.fields.fetch("viewerIsAuthor").type.to_type_signature
    assert_equal [ "name", "unit" ], Types::ComplaintAuthorType.fields.keys.sort
  end

  test "complaint mutation payloads expose only the complaint" do
    [ "CreateComplaintPayload", "SupportComplaintPayload", "ReportComplaintPayload" ].each do |payload|
      body = graphql_post("query { __type(name: \"#{payload}\") { fields { name } } }")

      assert_equal [ "complaint" ], body.dig("data", "__type", "fields").map { |field| field["name"] }
    end
  end

  test "complaint mutations accept only client-controlled arguments" do
    arguments = lambda do |mutation|
      CommunityPulseSchema.mutation.fields.fetch(mutation).arguments.keys.sort
    end

    assert_equal [ "anonymous", "categoryId", "description", "title" ], arguments.("createComplaint")
    assert_equal [ "complaintId" ], arguments.("supportComplaint")
  end

  test "every root field requires authentication except signIn" do
    root_fields = CommunityPulseSchema.query.fields.values + CommunityPulseSchema.mutation.fields.values

    assert(root_fields.all? { |field| field.is_a?(Types::RootField) })
    assert_equal [ "signIn" ], root_fields.reject(&:authenticated?).map(&:graphql_name)
  end

  test "only the report and management fields are admin-only" do
    admin_only = CommunityPulseSchema.query.fields.values.select(&:admin_only?).map(&:graphql_name)
    admin_mutations = CommunityPulseSchema.mutation.fields.values.select(&:admin_only?).map(&:graphql_name)

    assert_equal [ "adminComplaint", "adminComplaints", "assemblyReport", "complaintStats", "usageStats" ], admin_only.sort
    assert_equal [ "hideComplaint", "resolveComplaintReport", "restoreComplaint", "updateComplaintStatus" ], admin_mutations.sort
  end

  test "administrative types add the hiding data and reach no User or supporter" do
    %w[AdminComplaint AdminComplaintDetail].each do |name|
      type = CommunityPulseSchema.types.fetch(name)
      reachable = reachable_object_types_from(type).map(&:graphql_name)

      assert_not_includes reachable, "User"
      assert_not_includes reachable, "ComplaintSupport"
      assert_equal Types::ComplaintAuthorType, type.fields.fetch("author").type.unwrap
    end
    assert_equal [ "hidden", "hiddenAt", "hiddenBy", "hiddenReason", "resolvedAt" ],
                 (Types::AdminComplaintType.fields.keys - Types::ComplaintType.fields.keys).sort
    assert_equal [ "reports", "statusHistory" ], (Types::AdminComplaintDetailType.fields.keys - Types::AdminComplaintType.fields.keys).sort
    assert_equal [ "name" ], Types::ComplaintActorType.fields.keys
    assert_equal [ "changedBy", "createdAt", "fromStatus", "id", "note", "toStatus" ], Types::AdminStatusChangeType.fields.keys.sort
    assert_not_includes Types::ComplaintType.fields.keys, "hiddenAt"
  end

  test "management mutations take only client-controlled arguments" do
    mutations = CommunityPulseSchema.mutation.fields

    assert_equal [ "complaintId", "note", "status" ], mutations.fetch("updateComplaintStatus").arguments.keys.sort
    assert_equal [ "complaintId", "reason" ], mutations.fetch("hideComplaint").arguments.keys.sort
    assert_equal [ "complaintId" ], mutations.fetch("restoreComplaint").arguments.keys.sort
    assert_equal [ "complaintId", "status" ].sort,
                 CommunityPulseSchema.mutation.fields.fetch("updateComplaintStatus").arguments.select { |_, a| a.type.non_null? }.keys.sort
  end

  test "report types never reach User, authors or supporters" do
    [ Types::ComplaintStatsType, Types::AssemblyReportType ].each do |root|
      reachable = reachable_object_types_from(root).map(&:graphql_name)

      assert_not_includes reachable, "User"
      assert_not_includes reachable, "ComplaintAuthor"
      assert_not_includes reachable, "Complaint"
      assert_not_includes reachable, "ComplaintSupport"
    end
    assert_equal [ "affectedCount", "anonymous", "category", "createdAt", "hasPendingReports", "id", "status", "title" ],
                 Types::RankedComplaintType.fields.keys.sort
  end

  test "complaint report contract exposes no identities or extra mutation inputs" do
    mutations = CommunityPulseSchema.mutation.fields
    assert_equal({ "complaintId" => "ID!", "reason" => "ComplaintFlagReason!" }, mutations.fetch("reportComplaint").arguments.transform_values { |a| a.type.to_type_signature })
    resolve = mutations.fetch("resolveComplaintReport")
    assert_equal({ "reportId" => "ID!", "decision" => "ComplaintReportDecision!" }, resolve.arguments.transform_values { |a| a.type.to_type_signature })
    assert_equal({ "report" => "ComplaintReport!", "complaint" => "AdminComplaint!" }, resolve.type.unwrap.fields.transform_values { |f| f.type.to_type_signature })
    [ Types::ComplaintType, Types::RankedComplaintType, Types::AdminComplaintType ].each do |type|
      assert_equal "Boolean!", type.fields.fetch("hasPendingReports").type.to_type_signature
    end
    assert_equal "Boolean!", Types::ComplaintType.fields.fetch("viewerHasReported").type.to_type_signature
    assert_equal "Boolean!", Types::ComplaintType.fields.fetch("viewerHasPendingReport").type.to_type_signature
    assert_equal "Boolean", CommunityPulseSchema.query.fields.fetch("adminComplaints").arguments.fetch("hasPendingReports").type.to_type_signature
    reports = Types::AdminComplaintDetailType.fields.fetch("reports")
    assert_equal %w[after before first last], reports.arguments.keys.sort
    assert_equal %w[createdAt id reason resolvedAt status], Types::ComplaintReportType.fields.keys.sort
    assert_equal %w[INAPPROPRIATE_LANGUAGE MISUSE], Types::ComplaintFlagReasonEnum.values.keys.sort
    assert_equal %w[DISMISSED PENDING UPHELD], Types::ComplaintReportStatusEnum.values.keys.sort
    assert_equal %w[DISMISS UPHOLD_AND_HIDE], Types::ComplaintReportDecisionEnum.values.keys.sort
  end

  test "report arguments are limited to the period and the ranking size" do
    [ "complaintStats", "assemblyReport" ].each do |name|
      assert_equal [ "from", "to", "topLimit" ], CommunityPulseSchema.query.fields.fetch(name).arguments.keys.sort
    end
  end

  test "usage statistics expose only aggregates and reach no User or event" do
    reachable = reachable_object_types_from(Types::UsageStatsType).map(&:graphql_name)

    assert_equal [ "ReportPeriod", "UsageStats", "UsageWeekly" ], reachable.sort
    assert_equal [ "firstRecordedOn", "newSupports", "participatingResidents", "period", "publications", "weekly" ], Types::UsageStatsType.fields.keys.sort
    assert_equal [ "newSupports", "participatingResidents", "publications", "weekEnd", "weekStart" ], Types::UsageWeeklyType.fields.keys.sort
    assert_equal [ "from", "to" ], CommunityPulseSchema.query.fields.fetch("usageStats").arguments.keys.sort
    assert_equal [], CommunityPulseSchema.types.keys.grep(/usageevent|event/i)
  end

  test "generator entry points were removed" do
    {
      "query { testField }" => "testField",
      "query { node(id: \"gid://community-pulse/User/1\") { id } }" => "node",
      "query { nodes(ids: [\"gid://community-pulse/User/1\"]) { id } }" => "nodes",
      "mutation { testField }" => "testField"
    }.each do |query, field_name|
      body = graphql_post(query)

      assert_response :ok
      assert_nil body["data"]
      assert_match(/Field '#{field_name}' doesn't exist/, body["errors"].first["message"])
    end
  end

  test "object identification hooks of the generator are gone" do
    assert_not CommunityPulseSchema.singleton_methods(false).include?(:object_from_id)
    assert_not CommunityPulseSchema.singleton_methods(false).include?(:id_from_object)
    assert_not CommunityPulseSchema.singleton_methods(false).include?(:resolve_type)
  end

  test "introspection stays available" do
    body = graphql_post("query { __schema { queryType { name } mutationType { name } } }")

    assert_response :ok
    assert_nil body["errors"]
    assert_equal({ "queryType" => { "name" => "Query" }, "mutationType" => { "name" => "Mutation" } }, body.dig("data", "__schema"))
  end

  test "mutations use flat arguments and generated payload types" do
    body = graphql_post("query { __type(name: \"SignInPayload\") { fields { name } } }")

    assert_equal [ "expiresAt", "token", "user" ], body.dig("data", "__type", "fields").map { |field| field["name"] }.sort
  end

  private

  # Every object type of the schema, excluding introspection types.
  def object_types
    CommunityPulseSchema.types.values.select do |type|
      type.kind.object? && !type.graphql_name.start_with?("__")
    end
  end

  # Object types reachable by following field return types, starting at +type+.
  def reachable_object_types_from(type)
    seen = {}
    queue = [ type ]
    until queue.empty?
      current = queue.shift
      next if seen.key?(current.graphql_name)

      seen[current.graphql_name] = current
      current.fields.each_value do |field|
        target = field.type.unwrap
        queue << target if target.kind.object?
      end
    end
    seen.values
  end
end
