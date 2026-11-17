# frozen_string_literal: true

module Types
  # The user's own current sanction. Deliberately has no reason, incidents,
  # expressions or text, and is reachable only through UserType.activeSanction,
  # which resolves it for the authenticated identity alone.
  class ActiveSanctionType < Types::BaseObject
    description "A temporary sanction that blocks creating and supporting complaints."

    field :starts_at, GraphQL::Types::ISO8601DateTime, null: false
    field :ends_at, GraphQL::Types::ISO8601DateTime, null: false,
      description: "When the blocking ends (the sanction is active until this instant, exclusive)."

    def starts_at
      ReportPeriod.zone.at(object.starts_at)
    end

    def ends_at
      ReportPeriod.zone.at(object.effective_ends_at)
    end
  end
end
