# frozen_string_literal: true

module Types
  # A complaint as seen by an administrator of its community. It inherits every
  # field of ComplaintType, `author` included, so the anonymity rule keeps a
  # single definition. The hiding data exists only in this administrative type.
  class AdminComplaintType < Types::ComplaintType
    graphql_name "AdminComplaint"
    description "A complaint with its administrative data. Anonymous complaints hide author and actors."

    field :resolved_at, GraphQL::Types::ISO8601DateTime, null: true
    field :hidden, Boolean, null: false
    field :hidden_at, GraphQL::Types::ISO8601DateTime, null: true
    field :hidden_reason, String, null: true
    field :hidden_by, Types::ComplaintActorType, null: true,
      description: "Null when the complaint is anonymous or not hidden."

    def hidden
      object.hidden_at.present?
    end

    # Anonymous complaints never reveal who acted on them, whoever the actor is.
    def hidden_by
      object.anonymous? ? nil : object.hidden_by
    end
  end
end
