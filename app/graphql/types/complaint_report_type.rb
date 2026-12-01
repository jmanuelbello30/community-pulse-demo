# frozen_string_literal: true

module Types
  class ComplaintReportType < Types::BaseObject
    description "An administrative report record without reporter or reviewer identity."

    field :id, ID, null: false
    field :reason, Types::ComplaintFlagReasonEnum, null: false
    field :status, Types::ComplaintReportStatusEnum, null: false
    field :created_at, GraphQL::Types::ISO8601DateTime, null: false
    field :resolved_at, GraphQL::Types::ISO8601DateTime, null: true
  end
end
