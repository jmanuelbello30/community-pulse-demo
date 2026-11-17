# frozen_string_literal: true

module Types
  class ComplaintVisibilityEnum < Types::BaseEnum
    graphql_name "ComplaintVisibility"
    description "Which complaints an administrative list includes."

    value "VISIBLE", "Only visible complaints.", value: "visible"
    value "HIDDEN", "Only hidden complaints.", value: "hidden"
    value "ALL", "Visible and hidden complaints.", value: "all"
  end
end
