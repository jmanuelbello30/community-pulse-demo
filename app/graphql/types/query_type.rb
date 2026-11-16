# frozen_string_literal: true

module Types
  class QueryType < Types::BaseObject
    # Root fields require an authenticated session by default (see RootField).
    field_class Types::RootField

    field :me, Types::UserType, null: false,
      description: "The authenticated user."

    def me
      context[:current_user]
    end
  end
end
