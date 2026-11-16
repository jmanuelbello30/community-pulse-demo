require "test_helper"

class GraphqlSchemaSurfaceTest < ActionDispatch::IntegrationTest
  test "root fields are limited to the real entry points" do
    assert_equal [ "me" ], CommunityPulseSchema.query.fields.keys
    assert_equal [ "signIn", "signOut" ], CommunityPulseSchema.mutation.fields.keys.sort
  end

  test "every root field requires authentication except signIn" do
    root_fields = CommunityPulseSchema.query.fields.values + CommunityPulseSchema.mutation.fields.values

    assert(root_fields.all? { |field| field.is_a?(Types::RootField) })
    assert_equal [ "signIn" ], root_fields.reject(&:authenticated?).map(&:graphql_name)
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
end
