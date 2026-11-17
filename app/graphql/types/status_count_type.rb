# frozen_string_literal: true

module Types
  class StatusCountType < Types::BaseObject
    description "Number of complaints in one status."

    field :status, Types::ComplaintStatusEnum, null: false
    field :count, Integer, null: false
  end
end
