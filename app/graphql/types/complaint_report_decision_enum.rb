# frozen_string_literal: true

module Types
  class ComplaintReportDecisionEnum < Types::BaseEnum
    graphql_name "ComplaintReportDecision"

    value "DISMISS", value: "dismiss"
    value "UPHOLD_AND_HIDE", value: "uphold_and_hide"
  end
end
