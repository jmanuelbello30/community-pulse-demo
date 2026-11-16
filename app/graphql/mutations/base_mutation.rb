# frozen_string_literal: true

module Mutations
  # Plain mutations: arguments are flat (no `input:` wrapper) and the payload
  # type is generated from the mutation name, e.g. SignInPayload.
  class BaseMutation < GraphQL::Schema::Mutation
    argument_class Types::BaseArgument
    field_class Types::BaseField
    object_class Types::BaseObject

    # Payloads are non-null: a failed operation returns `data: null` plus errors.
    null false
  end
end
