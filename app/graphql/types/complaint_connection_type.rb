# frozen_string_literal: true

module Types
  class ComplaintConnectionType < Types::BaseConnection
    graphql_name "ComplaintConnection"
    edge_type Types::ComplaintType.edge_type

    field :total_count, Integer, null: false, description: "Number of matching complaints before pagination."
    field :range_start, Integer, null: true, description: "One-based position of the first node, or null on an empty page."
    field :range_end, Integer, null: true, description: "One-based position of the last node, or null on an empty page."
  end
end
