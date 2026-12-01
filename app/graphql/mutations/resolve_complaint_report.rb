# frozen_string_literal: true

module Mutations
  class ResolveComplaintReport < BaseMutation
    description "Resolves one pending report in the administrator's community. Upholding also hides the complaint."

    argument :report_id, ID, required: true
    argument :decision, Types::ComplaintReportDecisionEnum, required: true

    field :report, Types::ComplaintReportType, null: false
    field :complaint, Types::AdminComplaintType, null: false

    def resolve(report_id:, decision:)
      Complaint.resolve_report!(report_id: Ids.parse(report_id), decision: decision, by: context[:current_user]).to_h
    rescue ActiveRecord::RecordNotFound
      raise Errors.report_not_found
    rescue Complaint::AdminRequiredError
      raise Errors.admin_action_required
    rescue ComplaintFlag::AlreadyResolvedError
      raise Errors.report_already_resolved
    end
  end
end
