# frozen_string_literal: true

module Mutations
  class SignIn < BaseMutation
    description "Starts a new session. The token is returned only here and only once."

    argument :email, String, required: true
    argument :password, String, required: true

    field :token, String, null: false, description: "Bearer token for the Authorization header."
    field :expires_at, GraphQL::Types::ISO8601DateTime, null: false
    field :user, Types::UserType, null: false

    def resolve(email:, password:)
      # authenticate_by applies User's email normalization and spends the same
      # hashing time whether or not the account exists.
      user = User.authenticate_by(email: email, password: password)
      raise Errors.invalid_credentials if user.nil?

      auth_token, plain_token = AuthToken.issue_for(user)
      # The response may show the user's own private fields (activeSanction),
      # but the request stays unauthenticated: current_user is not set, so no
      # other field of the operation gains an identity.
      (context[:signed_in_user_ids] ||= []) << user.id
      { token: plain_token, expires_at: auth_token.expires_at, user: user }
    end
  end
end
