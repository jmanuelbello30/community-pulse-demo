# frozen_string_literal: true

module Types
  # Field class for the Query and Mutation roots. Every root field requires an
  # authenticated session unless it opts out with `authenticated: false`.
  # The check runs when the field resolves, so aliases, fragments and nested
  # selections cannot bypass it. Fields inside payloads and object types use
  # BaseField and are not checked individually: they are reachable only through
  # a root field that was already authorized.
  class RootField < BaseField
    # +admin_only+ additionally requires the admin role, checked after the
    # session so an anonymous request still gets UNAUTHENTICATED.
    def initialize(*args, authenticated: true, admin_only: false, **kwargs, &block)
      @authenticated = authenticated
      @admin_only = admin_only
      super(*args, **kwargs, &block)
    end

    def authenticated?
      @authenticated
    end

    def admin_only?
      @admin_only
    end

    def resolve(object, args, query_ctx)
      raise Errors.unauthenticated if authenticated? && query_ctx[:current_user].nil?
      raise admin_error if admin_only? && !query_ctx[:current_user]&.admin?

      super
    end

    private

    # Queries keep their "consult" wording; mutations get the "action" wording.
    def admin_error
      owner.graphql_name == "Mutation" ? Errors.admin_action_required : Errors.admin_required
    end
  end
end
