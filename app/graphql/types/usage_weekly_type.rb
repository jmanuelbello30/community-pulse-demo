# frozen_string_literal: true

module Types
  class UsageWeeklyType < Types::BaseObject
    description "Participation recorded in one Monday-to-Sunday week (Santiago time), clipped to the report period."

    field :week_start, GraphQL::Types::ISO8601Date, null: false, description: "Monday of the week, or the first day of the period."
    field :week_end, GraphQL::Types::ISO8601Date, null: false, description: "Sunday of the week, or the last day of the period."
    field :publications, Integer, null: false
    field :new_supports, Integer, null: false
    field :participating_residents, Integer, null: false, description: "Distinct residents of this week."
  end
end
