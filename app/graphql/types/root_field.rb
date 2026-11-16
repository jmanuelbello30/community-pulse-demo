# frozen_string_literal: true

module Types
  # Field class for the Query and Mutation roots. Every root field requires an
  # authenticated session unless it opts out with `authenticated: false`.
  # The check runs when the field resolves, so aliases, fragments and nested
  # selections cannot bypass it. Fields inside payloads and object types use
  # BaseField and are not checked individually: they are reachable only through
  # a root field that was already authorized.
  class RootField < BaseField
    def initialize(*args, authenticated: true, **kwargs, &block)
      @authenticated = authenticated
      super(*args, **kwargs, &block)
    end

    def authenticated?
      @authenticated
    end

    def resolve(object, args, query_ctx)
      raise Errors.unauthenticated if authenticated? && query_ctx[:current_user].nil?

      super
    end
  end
end
