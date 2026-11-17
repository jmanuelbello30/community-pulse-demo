# frozen_string_literal: true

class CommunityPulseSchema < GraphQL::Schema
  mutation(Types::MutationType)
  query(Types::QueryType)

  # For batch-loading (see https://graphql-ruby.org/dataloader/overview.html)
  use GraphQL::Dataloader

  # GraphQL-Ruby calls this when something goes wrong while running a query:
  def self.type_error(err, context)
    # if err.is_a?(GraphQL::InvalidNullError)
    #   # report to your bug tracker here
    #   return nil
    # end
    super
  end

  # Limit the depth and size of incoming queries:
  max_depth(15)
  max_query_string_tokens(5000)

  # Stop validating when it encounters this many errors:
  validate_max_errors(100)

  # Every connection is bounded: 20 items by default, 50 at most.
  default_page_size(20)
  default_max_page_size(50)
  connections.add(ActiveRecord::Relation, StrictRelationConnection)

  # Relay-style object identification (node/nodes) is intentionally absent: no
  # type implements Node, and a generic GlobalID lookup would bypass
  # authorization and community scoping. Add it back only together with
  # per-type authorization if a real use appears.
end
