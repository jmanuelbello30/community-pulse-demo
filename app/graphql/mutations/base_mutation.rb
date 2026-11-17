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

    class << self
      # Opt-in: restricts a mutation to residents. Mutations that do not call
      # it (signIn, signOut) stay available to every authenticated user.
      def resident_only
        @resident_only = true
      end

      def resident_only?
        @resident_only == true
      end
    end

    # Runs before the mutation resolves, so a forbidden role never reaches the
    # lookup of the target records.
    def ready?(**args)
      raise Errors.forbidden if self.class.resident_only? && !context[:current_user].resident?

      super
    end
  end
end
