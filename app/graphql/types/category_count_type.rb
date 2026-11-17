# frozen_string_literal: true

module Types
  class CategoryCountType < Types::BaseObject
    description "Number of complaints in one category; categories without complaints report 0."

    field :category, Types::CategoryType, null: false
    field :count, Integer, null: false
  end
end
