# frozen_string_literal: true

module Mutations
  class HideComplaint < BaseMutation
    description "Hides a complaint of the administrator's community from lists, searches and reports. Administrators only; repeating it keeps the original reason, actor and date."

    argument :complaint_id, ID, required: true
    argument :reason, String, required: true, description: "Required, up to #{Complaint::HIDDEN_REASON_MAX_LENGTH} characters."

    field :complaint, Types::AdminComplaintType, null: false

    def resolve(complaint_id:, reason:)
      id = Ids.parse(complaint_id)
      raise Errors.not_found if id.nil?

      { complaint: Complaint.hide!(complaint_id: id, reason: reason, by: context[:current_user]) }
    rescue ActiveRecord::RecordNotFound
      raise Errors.not_found
    rescue Complaint::AdminRequiredError
      raise Errors.admin_action_required
    rescue Complaint::InvalidInputError => e
      raise Errors.validation(e.details)
    end
  end
end
