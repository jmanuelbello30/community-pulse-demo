# frozen_string_literal: true

module Types
  # Backed by the same ComplaintReport as complaintStats, so totals match.
  class AssemblyReportType < Types::BaseObject
    description "Summary ready to print for the community assembly."

    field :community, Types::BuildingType, null: false
    field :period, Types::ReportPeriodType, null: false
    field :generated_at, GraphQL::Types::ISO8601DateTime, null: false
    field :total_complaints, Integer, null: false
    field :status_totals, [ Types::StatusCountType ], null: false, method: :status_counts
    field :categories, [ Types::CategoryCountType ], null: false, method: :category_counts,
      description: "Ordered by number of complaints, zeros included."
    field :prioritized_complaints, [ Types::RankedComplaintType ], null: false, method: :top_complaints,
      description: "Complaints ordered by supports from residents other than their authors."

    def community
      context[:current_user].building
    end
  end
end
