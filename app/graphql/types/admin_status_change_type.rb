# frozen_string_literal: true

module Types
  class AdminStatusChangeType < Types::BaseObject
    graphql_name "AdminStatusChange"
    description "One entry of the status history of a complaint."

    field :id, ID, null: false
    field :from_status, Types::ComplaintStatusEnum, null: false
    field :to_status, Types::ComplaintStatusEnum, null: false
    field :note, String, null: true
    field :created_at, GraphQL::Types::ISO8601DateTime, null: false
    field :changed_by, Types::ComplaintActorType, null: true,
      description: "Null when the complaint is anonymous."

    # The complaint comes from the association's inverse, so it costs no query.
    def changed_by
      object.complaint.anonymous? ? nil : object.changed_by
    end
  end
end
