# frozen_string_literal: true

module Types
  # The detail of one complaint. The history lives only here, never in lists,
  # so a page of complaints cannot multiply into pages of history.
  class AdminComplaintDetailType < Types::AdminComplaintType
    graphql_name "AdminComplaintDetail"

    field :status_history, Types::AdminStatusChangeType.connection_type, null: false,
      default_page_size: QueryType::PAGE_SIZE, max_page_size: QueryType::MAX_PAGE_SIZE,
      description: "Status changes, oldest first."
    field :reports, Types::ComplaintReportType.connection_type, null: false,
      description: "Reports in all statuses, oldest first."

    def status_history
      object.status_changes.preload(:changed_by).order(created_at: :asc, id: :asc)
    end

    def reports
      object.complaint_flags.select(:id, :reason, :status, :created_at, :resolved_at).order(:created_at, :id)
    end
  end
end
