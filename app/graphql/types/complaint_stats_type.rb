# frozen_string_literal: true

module Types
  # Backed by a ComplaintReport. See the README for the exact metric definitions.
  class ComplaintStatsType < Types::BaseObject
    description "Statistics of the visible complaints created in the period."

    field :period, Types::ReportPeriodType, null: false
    field :total_complaints, Integer, null: false, description: "Number of complaints."
    field :supports_sum, Integer, null: false,
      description: "Sum of supports across complaints. A resident supporting several complaints counts once per complaint: this is not a unique-resident count."
    field :by_status, [ Types::StatusCountType ], null: false, method: :status_counts,
      description: "The four statuses, zeros included. Current status of the complaints created in the period."
    field :by_category, [ Types::CategoryCountType ], null: false, method: :category_counts,
      description: "The whole catalog ordered by count descending, zeros included."
    field :weekly, [ Types::WeeklyCountType ], null: false, method: :weekly_counts,
      description: "Complaints created per week, empty weeks included."
    field :top_complaints, [ Types::RankedComplaintType ], null: false,
      description: "Most supported complaints, ties broken by newest creation and highest id."
  end
end
