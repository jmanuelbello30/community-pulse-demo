# frozen_string_literal: true

module Types
  class MutationType < Types::BaseObject
    # Root fields require an authenticated session by default (see RootField).
    field_class Types::RootField

    field :sign_in, mutation: Mutations::SignIn, authenticated: false
    field :sign_out, mutation: Mutations::SignOut
    field :create_complaint, mutation: Mutations::CreateComplaint
    field :support_complaint, mutation: Mutations::SupportComplaint
  end
end
