# frozen_string_literal: true

module Types
  class QueryType < Types::BaseObject
    # Root fields require an authenticated session by default (see RootField).
    field_class Types::RootField

    PAGE_SIZE = 20
    MAX_PAGE_SIZE = 50

    field :me, Types::UserType, null: false,
      description: "The authenticated user."

    def me
      context[:current_user]
    end

    field :categories, [ Types::CategoryType ], null: false,
      description: "The global category catalog."

    def categories
      Category.order(:name, :id)
    end

    field :complaints, Types::ComplaintType.connection_type, null: false,
      default_page_size: PAGE_SIZE, max_page_size: MAX_PAGE_SIZE,
      description: "Visible complaints of the user's community, newest first." do
      argument :category_id, ID, required: false, description: "Only complaints of this category."
      argument :status, Types::ComplaintStatusEnum, required: false, description: "Only complaints in this status."
    end

    def complaints(category_id: nil, status: nil)
      scope = Complaint.visible_in(context[:current_user].building_id).includes(:category, :user)
      scope = scope.where(status: status) if status
      scope = scope.where(category_id: Ids.parse(category_id) || 0) unless category_id.nil?
      scope.newest_first
    end

    field :complaint, Types::ComplaintType, null: false,
      description: "A visible complaint of the user's community." do
      argument :id, ID, required: true
    end

    def complaint(id:)
      found = Complaint.visible_in(context[:current_user].building_id).includes(:category, :user).find_by(id: Ids.parse(id))
      found || raise(Errors.not_found)
    end

    field :admin_complaints, Types::AdminComplaintType.connection_type, null: false, admin_only: true,
      default_page_size: PAGE_SIZE, max_page_size: MAX_PAGE_SIZE,
      description: "Complaints of the admin's community, hidden ones included, newest first." do
      argument :category_id, ID, required: false, description: "Only complaints of this category."
      argument :status, Types::ComplaintStatusEnum, required: false, description: "Only complaints in this status."
      argument :visibility, Types::ComplaintVisibilityEnum, required: false, default_value: "all",
        description: "Defaults to ALL; an explicit null is the same as omitting it."
    end

    def admin_complaints(category_id: nil, status: nil, visibility: nil)
      scope = Complaint.in_community(context[:current_user].building_id)
                       .with_visibility(visibility || "all")
                       .includes(:category, :user, :hidden_by)
      scope = scope.where(status: status) if status
      scope = scope.where(category_id: Ids.parse(category_id) || 0) unless category_id.nil?
      scope.newest_first
    end

    field :admin_complaint, Types::AdminComplaintDetailType, null: false, admin_only: true,
      description: "A complaint of the admin's community, hidden or not, with its status history." do
      argument :id, ID, required: true
    end

    def admin_complaint(id:)
      found = Complaint.in_community(context[:current_user].building_id).includes(:category, :user, :hidden_by).find_by(id: Ids.parse(id))
      found || raise(Errors.not_found)
    end

    field :complaint_stats, Types::ComplaintStatsType, null: false, admin_only: true,
      description: "Statistics of the visible complaints of the admin's community created in the period." do
      argument :from, GraphQL::Types::ISO8601Date, required: false, description: "First day (America/Santiago). Defaults per the README."
      argument :to, GraphQL::Types::ISO8601Date, required: false, description: "Last day (America/Santiago). Defaults to today."
      argument :top_limit, Integer, required: false, default_value: ComplaintReport::DEFAULT_TOP_LIMIT,
        description: "Size of the ranking, 1 to #{ComplaintReport::MAX_TOP_LIMIT}."
    end

    def complaint_stats(from: nil, to: nil, top_limit: nil)
      build_report(from: from, to: to, top_limit: top_limit)
    end

    field :assembly_report, Types::AssemblyReportType, null: false, admin_only: true,
      description: "Printable-ready summary for the assembly, from the same figures as complaintStats." do
      argument :from, GraphQL::Types::ISO8601Date, required: false, description: "First day (America/Santiago). Defaults per the README."
      argument :to, GraphQL::Types::ISO8601Date, required: false, description: "Last day (America/Santiago). Defaults to today."
      argument :top_limit, Integer, required: false, default_value: ComplaintReport::DEFAULT_TOP_LIMIT,
        description: "Size of the prioritized list, 1 to #{ComplaintReport::MAX_TOP_LIMIT}."
    end

    def assembly_report(from: nil, to: nil, top_limit: nil)
      build_report(from: from, to: to, top_limit: top_limit)
    end

    private

    # The community always comes from the authenticated administrator.
    def build_report(from:, to:, top_limit:)
      top_limit ||= ComplaintReport::DEFAULT_TOP_LIMIT
      unless top_limit.between?(1, ComplaintReport::MAX_TOP_LIMIT)
        raise Errors.validation("topLimit" => [ "out_of_range" ])
      end

      ComplaintReport.new(
        building_id: context[:current_user].building_id,
        period: ReportPeriod.new(from: from, to: to),
        top_limit: top_limit
      )
    rescue ReportPeriod::InvalidError => e
      raise Errors.invalid_period(e.reason)
    end
  end
end
