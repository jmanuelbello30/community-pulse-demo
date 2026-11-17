# frozen_string_literal: true

module Types
  class WeeklyCountType < Types::BaseObject
    description "Complaints created in one Monday-to-Sunday week (Santiago time), clipped to the report period."

    field :week_start, GraphQL::Types::ISO8601Date, null: false, description: "Monday of the week, or the first day of the period."
    field :week_end, GraphQL::Types::ISO8601Date, null: false, description: "Sunday of the week, or the last day of the period."
    field :count, Integer, null: false
  end
end
