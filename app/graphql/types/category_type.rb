# frozen_string_literal: true

module Types
  class CategoryType < Types::BaseObject
    description "An entry of the global complaint catalog."

    field :id, ID, null: false
    field :name, String, null: false
    field :slug, String, null: false
  end
end
