# frozen_string_literal: true

module Types
  class BuildingType < Types::BaseObject
    description "A community (condominium)."

    field :id, ID, null: false
    field :name, String, null: false
  end
end
