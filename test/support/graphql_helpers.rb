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
