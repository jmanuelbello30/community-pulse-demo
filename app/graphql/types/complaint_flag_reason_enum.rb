# frozen_string_literal: true

module Types
  class ComplaintFlagReasonEnum < Types::BaseEnum
    graphql_name "ComplaintFlagReason"

    value "INAPPROPRIATE_LANGUAGE", value: "inappropriate_language"
    value "MISUSE", value: "misuse"
  end
end
