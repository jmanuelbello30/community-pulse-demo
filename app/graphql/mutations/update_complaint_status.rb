# frozen_string_literal: true

module Mutations
  class UpdateComplaintStatus < BaseMutation
    description "Changes the status of a complaint of the administrator's community, hidden ones included. RESOLVED is final. Repeating the current status succeeds without history."

    argument :complaint_id, ID, required: true
    argument :status, Types::ComplaintStatusEnum, required: true
    argument :note, String, required: false,
      description: "Up to #{Complaint::STATUS_NOTE_MAX_LENGTH} characters. Required and visible to residents when transitioning to RESOLVED; otherwise optional and private."

    field :complaint, Types::AdminComplaintType, null: false
    field :status_change, Types::AdminStatusChangeType, null: true,
      description: "The history entry created, or null when the status did not change."

    def resolve(complaint_id:, status:, note: nil)
      id = Ids.parse(complaint_id)
      raise Errors.not_found if id.nil?

      update = Complaint.change_status!(complaint_id: id, to: status, by: context[:current_user], note: note)
      { complaint: update.complaint, status_change: update.status_change }
    rescue ActiveRecord::RecordNotFound
      raise Errors.not_found
    rescue Complaint::AdminRequiredError
      raise Errors.admin_action_required
    rescue Complaint::InvalidInputError => e
      raise Errors.validation(e.details)
    rescue Complaint::ResolvedError
      raise Errors.complaint_resolved
    end
  end
end
