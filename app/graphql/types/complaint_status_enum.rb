# frozen_string_literal: true

module Types
  class ComplaintStatusEnum < Types::BaseEnum
    graphql_name "ComplaintStatus"

    Complaint::STATUSES.each_key do |status|
      value status.to_s.upcase, value: status.to_s
    end
  end
end
