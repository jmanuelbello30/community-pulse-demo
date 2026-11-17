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
    field :active_sanction, Types::ActiveSanctionType, null: true,
      description: "The temporary sanction blocking the user right now, or null. Only the user's own identity " \
                   "(the session of the request or the account just signed in) can read it."

    def active_sanction
      own_ids = [ context[:current_user]&.id, *context[:signed_in_user_ids] ].compact
      return nil unless own_ids.include?(object.id)

      UserSanction.active_for(object, Time.current)
    end
  end
end
