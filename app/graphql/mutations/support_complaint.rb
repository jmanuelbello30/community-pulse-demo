# frozen_string_literal: true

module Mutations
  class SupportComplaint < BaseMutation
    description "Supports another resident's visible complaint in the user's community. Own complaints return OWN_COMPLAINT. " \
                "Residents only; repeating a support succeeds without counting twice. " \
                "A resolved complaint or the resident's own pending report blocks new supports. " \
                "A user under a temporary sanction gets USER_SANCTIONED, repeated supports included."

    resident_only

    argument :complaint_id, ID, required: true

    field :complaint, Types::ComplaintType, null: false

    def resolve(complaint_id:)
      id = Ids.parse(complaint_id)
      raise Errors.not_found if id.nil?

      { complaint: Complaint.support!(complaint_id: id, by: context[:current_user]) }
    rescue ActiveRecord::RecordNotFound
      raise Errors.not_found
    rescue Complaint::ResidentRequiredError
      raise Errors.forbidden
    rescue Complaint::OwnComplaintError
      raise Errors.own_complaint
    rescue Complaint::PendingOwnReportError
      raise Errors.pending_own_report
    rescue Complaint::ResolvedError
      raise Errors.complaint_resolved
    rescue UserSanction::ActiveError => e
      raise Errors.user_sanctioned(ends_at: e.ends_at)
    end
  end
end
