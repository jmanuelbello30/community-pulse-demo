# frozen_string_literal: true

module Types
  # A complaint as listed in a ranking. It has no author, no description and no
  # path to User or to the supporters, so anonymous complaints cannot leak an
  # identity through the reports.
  class RankedComplaintType < Types::BaseObject
    description "A complaint in a ranking, without author or description."

    field :id, ID, null: false
    field :title, String, null: false
    field :category, Types::CategoryType, null: false
    field :status, Types::ComplaintStatusEnum, null: false
    field :anonymous, Boolean, null: false
    field :created_at, GraphQL::Types::ISO8601DateTime, null: false
    field :affected_count, Integer, null: false,
      description: "Unique supporters of this complaint, its author included (supports_count)."

    def affected_count
      object.supports_count
    end
  end
end
