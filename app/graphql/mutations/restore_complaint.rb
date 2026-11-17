# frozen_string_literal: true

module Mutations
  class RestoreComplaint < BaseMutation
    description "Makes a hidden complaint of the administrator's community visible again. Administrators only; restoring a visible complaint succeeds without changes."

    argument :complaint_id, ID, required: true

    field :complaint, Types::AdminComplaintType, null: false

    def resolve(complaint_id:)
      id = Ids.parse(complaint_id)
      raise Errors.not_found if id.nil?

      { complaint: Complaint.restore!(complaint_id: id, by: context[:current_user]) }
    rescue ActiveRecord::RecordNotFound
      raise Errors.not_found
    rescue Complaint::AdminRequiredError
      raise Errors.admin_action_required
    end
  end
end
