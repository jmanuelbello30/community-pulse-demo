# frozen_string_literal: true

module Mutations
  class ReportComplaint < BaseMutation
    description "Reports another resident's visible complaint in the same community. One report per resident, even after review. Resolved complaints accept no new reports."

    resident_only

    argument :complaint_id, ID, required: true
    argument :reason, Types::ComplaintFlagReasonEnum, required: true

    field :complaint, Types::ComplaintType, null: false

    def resolve(complaint_id:, reason:)
      { complaint: Complaint.report!(complaint_id: Ids.parse(complaint_id), reason: reason, by: context[:current_user]) }
    rescue ActiveRecord::RecordNotFound
      raise Errors.not_found
    rescue Complaint::ResidentRequiredError
      raise Errors.forbidden
    rescue Complaint::OwnComplaintError
      raise Errors.own_complaint_report
    rescue Complaint::ResolvedError
      raise Errors.complaint_resolved
    end
  end
end
