# frozen_string_literal: true

module Types
  # The only identity data a non-anonymous complaint exposes. It is reachable
  # exclusively through Complaint.author, which is nil for anonymous complaints.
  # It deliberately has no id, email or role, and is not a UserType.
  class ComplaintAuthorType < Types::BaseObject
    description "Name and unit of the author of a non-anonymous complaint."

    field :name, String, null: false
    field :unit, String, null: true
  end
end
