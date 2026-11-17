# frozen_string_literal: true

module Mutations
  class SupportComplaint < BaseMutation
    description "Supports a visible complaint of the user's community. Residents only; repeating it succeeds without counting twice. " \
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
    rescue UserSanction::ActiveError => e
      raise Errors.user_sanctioned(ends_at: e.ends_at)
    end
  end
end
