# frozen_string_literal: true

module Types
  class UserType < Types::BaseObject
    description "A resident or administrator of a community."

    field :id, ID, null: false
    field :name, String, null: false
    field :email, String, null: false
    field :role, String, null: false, description: "Either `resident` or `admin`."
    field :unit, String, null: true, description: "The user's own unit, if any."
    field :building, Types::BuildingType, null: false, description: "The user's community."
  end
end
