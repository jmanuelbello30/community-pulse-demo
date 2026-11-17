# frozen_string_literal: true

module Types
  class ReportPeriodType < Types::BaseObject
    description "The effective period of a report: calendar days, both ends included."

    field :from, GraphQL::Types::ISO8601Date, null: false, description: "First day, in the report time zone."
    field :to, GraphQL::Types::ISO8601Date, null: false, description: "Last day, in the report time zone."
    field :time_zone, String, null: false, description: "IANA time zone used to read the days."
    field :days, Integer, null: false, description: "Number of calendar days, both ends included."
  end
end
