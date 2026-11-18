# frozen_string_literal: true

module Types
  # Backed by a UsageReport. Aggregates only: no events, users, units or rankings.
  class UsageStatsType < Types::BaseObject
    description "Successful participation of the community recorded in the period (events exist only since the first record)."

    field :period, Types::ReportPeriodType, null: false
    field :publications, Integer, null: false,
      description: "Complaints published in the period, hidden ones included (complaint_created events)."
    field :new_supports, Integer, null: false,
      description: "Supports added to existing complaints, the author's first support excluded (complaint_supported events)."
    field :participating_residents, Integer, null: false,
      description: "Distinct residents who published or newly supported in the period. Not a count of readers."
    field :weekly, [ Types::UsageWeeklyType ], null: false,
      description: "The same three figures per Monday-to-Sunday week, empty weeks included. Weekly residents are unique per week, so they do not add up to the total."
    field :first_recorded_on, GraphQL::Types::ISO8601Date, null: true,
      description: "Day (America/Santiago) of the earliest publication or support event of the community, whatever the period; null without events. Not an activation date."
  end
end
