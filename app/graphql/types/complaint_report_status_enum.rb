# frozen_string_literal: true

module Types
  class ComplaintReportStatusEnum < Types::BaseEnum
    graphql_name "ComplaintReportStatus"

    value "PENDING", value: "pending"
    value "DISMISSED", value: "dismissed"
    value "UPHELD", value: "upheld"
  end
end
