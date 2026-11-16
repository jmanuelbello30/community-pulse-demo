# frozen_string_literal: true

module Mutations
  class SignOut < BaseMutation
    description "Revokes the current session only; the other sessions of the user stay valid."

    field :success, Boolean, null: false

    def resolve
      context[:current_auth_token].destroy!

      # Later root fields in the same operation must not reuse the revoked session.
      context[:current_auth_token] = nil
      context[:current_user] = nil

      { success: true }
    end
  end
end
