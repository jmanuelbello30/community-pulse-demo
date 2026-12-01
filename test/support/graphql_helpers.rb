# Helpers for integration tests that call POST /graphql.
module GraphqlHelpers
  ME_QUERY = "query { me { id name email role unit building { id name } } }".freeze
  SIGN_IN_MUTATION = <<~GRAPHQL.freeze
    mutation SignIn($email: String!, $password: String!) {
      signIn(email: $email, password: $password) {
        token
        expiresAt
        user { id name email role unit building { id name } }
      }
    }
  GRAPHQL
  SIGN_OUT_MUTATION = "mutation { signOut { success } }".freeze

  COMPLAINT_FIELDS = <<~GRAPHQL.freeze
    id title description status anonymous supportsCount viewerIsAuthor createdAt
    category { id name slug }
    author { name unit }
  GRAPHQL
  CREATE_COMPLAINT_MUTATION = <<~GRAPHQL.freeze
    mutation($title: String!, $description: String!, $categoryId: ID!, $anonymous: Boolean) {
      createComplaint(title: $title, description: $description, categoryId: $categoryId, anonymous: $anonymous) {
        complaint { #{COMPLAINT_FIELDS} viewerHasSupported }
      }
    }
  GRAPHQL
  SUPPORT_COMPLAINT_MUTATION = <<~GRAPHQL.freeze
    mutation($complaintId: ID!) {
      supportComplaint(complaintId: $complaintId) { complaint { #{COMPLAINT_FIELDS} viewerHasSupported viewerHasPendingReport } }
    }
  GRAPHQL
  REPORT_FIELDS = "id reason status createdAt resolvedAt".freeze
  REPORT_COMPLAINT_MUTATION = <<~GRAPHQL.freeze
    mutation($complaintId: ID!, $reason: ComplaintFlagReason!) {
      reportComplaint(complaintId: $complaintId, reason: $reason) {
        complaint { #{COMPLAINT_FIELDS} viewerHasReported hasPendingReports viewerHasSupported viewerHasPendingReport }
      }
    }
  GRAPHQL
  RESOLVE_COMPLAINT_REPORT_MUTATION = <<~GRAPHQL.freeze
    mutation($reportId: ID!, $decision: ComplaintReportDecision!) {
      resolveComplaintReport(reportId: $reportId, decision: $decision) {
        report { #{REPORT_FIELDS} }
        complaint { id author { name unit } status supportsCount hasPendingReports hidden hiddenAt hiddenBy { name } hiddenReason }
      }
    }
  GRAPHQL
  COMPLAINT_QUERY = "query($id: ID!) { complaint(id: $id) { #{COMPLAINT_FIELDS} } }".freeze
  COMPLAINTS_QUERY = <<~GRAPHQL.freeze
    query($categoryId: ID, $status: ComplaintStatus, $search: String, $first: Int, $after: String, $last: Int, $before: String, $page: Int) {
      complaints(categoryId: $categoryId, status: $status, search: $search, first: $first, after: $after, last: $last, before: $before, page: $page) {
        totalCount rangeStart rangeEnd
        nodes { #{COMPLAINT_FIELDS} }
        pageInfo { hasNextPage hasPreviousPage endCursor startCursor }
      }
    }
  GRAPHQL
  CATEGORIES_QUERY = "query { categories { id name slug } }".freeze
  SUGGESTED_CATEGORY_QUERY = "query($text: String!) { suggestedCategory(text: $text) { id name slug } }".freeze
  SIMILAR_COMPLAINTS_QUERY = <<~GRAPHQL.freeze
    query($text: String!, $first: Int, $after: String, $last: Int, $before: String) {
      similarComplaints(text: $text, first: $first, after: $after, last: $last, before: $before) {
        totalCount rangeStart rangeEnd
        nodes { #{COMPLAINT_FIELDS} }
        pageInfo { hasNextPage hasPreviousPage endCursor startCursor }
      }
    }
  GRAPHQL

  ADMIN_COMPLAINT_FIELDS = <<~GRAPHQL.freeze
    #{COMPLAINT_FIELDS}
    resolvedAt hidden hiddenAt hiddenReason hiddenBy { name }
  GRAPHQL
  STATUS_CHANGE_FIELDS = "id fromStatus toStatus note createdAt changedBy { name }".freeze
  UPDATE_COMPLAINT_STATUS_MUTATION = <<~GRAPHQL.freeze
    mutation($complaintId: ID!, $status: ComplaintStatus!, $note: String) {
      updateComplaintStatus(complaintId: $complaintId, status: $status, note: $note) {
        complaint { #{ADMIN_COMPLAINT_FIELDS} }
        statusChange { #{STATUS_CHANGE_FIELDS} }
      }
    }
  GRAPHQL
  HIDE_COMPLAINT_MUTATION = <<~GRAPHQL.freeze
    mutation($complaintId: ID!, $reason: String!) {
      hideComplaint(complaintId: $complaintId, reason: $reason) { complaint { #{ADMIN_COMPLAINT_FIELDS} } }
    }
  GRAPHQL
  RESTORE_COMPLAINT_MUTATION = <<~GRAPHQL.freeze
    mutation($complaintId: ID!) {
      restoreComplaint(complaintId: $complaintId) { complaint { #{ADMIN_COMPLAINT_FIELDS} } }
    }
  GRAPHQL
  ADMIN_COMPLAINTS_QUERY = <<~GRAPHQL.freeze
    query($categoryId: ID, $status: ComplaintStatus, $visibility: ComplaintVisibility, $first: Int, $after: String, $last: Int, $before: String) {
      adminComplaints(categoryId: $categoryId, status: $status, visibility: $visibility, first: $first, after: $after, last: $last, before: $before) {
        nodes { #{ADMIN_COMPLAINT_FIELDS} }
        pageInfo { hasNextPage hasPreviousPage endCursor startCursor }
      }
    }
  GRAPHQL
  ADMIN_COMPLAINT_QUERY = <<~GRAPHQL.freeze
    query($id: ID!, $first: Int, $after: String, $last: Int, $before: String) {
      adminComplaint(id: $id) {
        #{ADMIN_COMPLAINT_FIELDS}
        statusHistory(first: $first, after: $after, last: $last, before: $before) {
          nodes { #{STATUS_CHANGE_FIELDS} }
          pageInfo { hasNextPage hasPreviousPage endCursor startCursor }
        }
      }
    }
  GRAPHQL

  PERIOD_FIELDS = "period { from to timeZone days }".freeze
  STATUS_COUNT_FIELDS = "status count".freeze
  CATEGORY_COUNT_FIELDS = "category { id name slug } count".freeze
  RANKED_COMPLAINT_FIELDS = "id title status anonymous createdAt affectedCount category { id name slug }".freeze
  COMPLAINT_STATS_QUERY = <<~GRAPHQL.freeze
    query($from: ISO8601Date, $to: ISO8601Date, $topLimit: Int) {
      complaintStats(from: $from, to: $to, topLimit: $topLimit) {
        #{PERIOD_FIELDS}
        totalComplaints supportsSum
        byStatus { #{STATUS_COUNT_FIELDS} }
        byCategory { #{CATEGORY_COUNT_FIELDS} }
        weekly { weekStart weekEnd count }
        topComplaints { #{RANKED_COMPLAINT_FIELDS} }
      }
    }
  GRAPHQL
  USAGE_STATS_QUERY = <<~GRAPHQL.freeze
    query($from: ISO8601Date, $to: ISO8601Date) {
      usageStats(from: $from, to: $to) {
        #{PERIOD_FIELDS}
        publications newSupports participatingResidents firstRecordedOn
        weekly { weekStart weekEnd publications newSupports participatingResidents }
      }
    }
  GRAPHQL
  ASSEMBLY_REPORT_QUERY = <<~GRAPHQL.freeze
    query($from: ISO8601Date, $to: ISO8601Date, $topLimit: Int) {
      assemblyReport(from: $from, to: $to, topLimit: $topLimit) {
        community { id name }
        #{PERIOD_FIELDS}
        generatedAt totalComplaints
        statusTotals { #{STATUS_COUNT_FIELDS} }
        categories { #{CATEGORY_COUNT_FIELDS} }
        prioritizedComplaints { #{RANKED_COMPLAINT_FIELDS} }
      }
    }
  GRAPHQL

  # Posts a GraphQL operation as JSON and returns the parsed response body.
  # The HTTP status stays available through assert_response.
  def graphql_post(query, variables: nil, token: nil, headers: {}, operation_name: nil)
    request_headers = headers.dup
    request_headers["Authorization"] = "Bearer #{token}" if token

    body = { query: query }
    body[:variables] = variables unless variables.nil?
    body[:operationName] = operation_name if operation_name

    post "/graphql", params: body, headers: request_headers, as: :json
    JSON.parse(response.body)
  end

  def sign_in_via_graphql(email:, password:)
    graphql_post(SIGN_IN_MUTATION, variables: { email: email, password: password })
  end

  # Creates a session straight in the database and returns [auth_token, plain_token].
  def issue_session(user)
    AuthToken.issue_for(user)
  end

  # Counts the SQL statements issued by the block, ignoring schema and
  # transaction bookkeeping. Optionally restrict the count to matching SQL.
  def count_queries(matching: nil)
    count = 0
    counter = lambda do |*, payload|
      sql = payload[:sql]
      next if payload[:name] == "SCHEMA" || sql.match?(/\A\s*(BEGIN|COMMIT|ROLLBACK|SAVEPOINT|RELEASE)/i)
      next if matching && !matching.match?(sql)

      count += 1
    end
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { yield }
    count
  end

  def error_codes(body)
    Array(body["errors"]).map { |error| error.dig("extensions", "code") }
  end

  def assert_unauthenticated(body)
    assert_response :ok
    assert_nil body["data"]
    assert_not_empty body["errors"]
    assert_equal [ "UNAUTHENTICATED" ], error_codes(body).uniq
    assert_equal "Debes iniciar sesión para continuar.", body["errors"].first["message"]
  end
end
