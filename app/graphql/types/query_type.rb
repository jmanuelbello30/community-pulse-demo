# frozen_string_literal: true

module Types
  class QueryType < Types::BaseObject
    # Root fields require an authenticated session by default (see RootField).
    field_class Types::RootField

    PAGE_SIZE = 20
    MAX_PAGE_SIZE = 50
    SIMILAR_PAGE_SIZE = 5
    SIMILAR_MAX_PAGE_SIZE = 20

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

    field :complaints, Types::ComplaintConnectionType, null: false,
      default_page_size: PAGE_SIZE, max_page_size: MAX_PAGE_SIZE,
      extras: [ :argument_details ],
      description: "Visible complaints of the user's community, newest first." do
      argument :category_id, ID, required: false, description: "Only complaints of this category."
      argument :status, Types::ComplaintStatusEnum, required: false, description: "Only complaints in this status."
      argument :search, String, required: false, description: "Spanish full-text search in title and description. Blank text adds no filter."
      argument :page, Integer, required: false, description: "One-based page number using first. Cannot be combined with after, before, or last."
    end

    def complaints(argument_details:, category_id: nil, status: nil, search: nil, page: nil)
      if page
        # The connection extension strips Relay arguments from the resolver keywords.
        first, after, before, last = argument_details.keyword_arguments.values_at(:first, :after, :before, :last)
        unless page.positive? && (first.nil? || first.positive?) && [ after, before, last ].all?(&:nil?)
          raise Errors.invalid_pagination
        end
      end

      scope = Complaint.visible_in(context[:current_user].building_id).includes(:category, :user)
      scope = scope.where(status: status) if status
      scope = scope.where(category_id: Ids.parse(category_id) || 0) unless category_id.nil?
      ComplaintRelationConnection.new(scope.matching_search(search).newest_first, clamp_reverse: true, page: page)
    end

    field :complaint, Types::ComplaintType, null: false,
      description: "A visible complaint of the user's community." do
      argument :id, ID, required: true
    end

    def complaint(id:)
      found = Complaint.visible_in(context[:current_user].building_id).includes(:category, :user).find_by(id: Ids.parse(id))
      found || raise(Errors.not_found)
    end

    field :suggested_category, Types::CategoryType, null: true,
      description: "The category whose catalog keywords match the text best, or null when nothing matches or the best categories tie. Read-only: the category is still chosen explicitly in createComplaint." do
      argument :text, String, required: true, description: "Up to #{AssistText::MAX_LENGTH} characters after stripping."
    end

    def suggested_category(text:)
      CategorySuggester.call(assist_text(text))
    end

    field :similar_complaints, Types::ComplaintConnectionType, null: false,
      default_page_size: SIMILAR_PAGE_SIZE, max_page_size: SIMILAR_MAX_PAGE_SIZE,
      description: "Visible complaints of the user's community that share words with the text, most relevant first (at most #{SimilarComplaints::MAX_RESULTS}). Read-only." do
      argument :text, String, required: true, description: "Up to #{AssistText::MAX_LENGTH} characters after stripping."
    end

    def similar_complaints(text:)
      ComplaintRelationConnection.new(SimilarComplaints.new(user: context[:current_user], text: assist_text(text)).relation)
    end

    field :admin_complaints, Types::AdminComplaintType.connection_type, null: false, admin_only: true,
      default_page_size: PAGE_SIZE, max_page_size: MAX_PAGE_SIZE,
      description: "Complaints of the admin's community, hidden ones included, newest first." do
      argument :category_id, ID, required: false, description: "Only complaints of this category."
      argument :status, Types::ComplaintStatusEnum, required: false, description: "Only complaints in this status."
      argument :visibility, Types::ComplaintVisibilityEnum, required: false, default_value: "all",
        description: "Defaults to ALL; an explicit null is the same as omitting it."
      argument :has_pending_reports, Boolean, required: false,
        description: "True selects complaints with pending reports; false selects complaints without them."
    end

    def admin_complaints(category_id: nil, status: nil, visibility: nil, has_pending_reports: nil)
      scope = Complaint.in_community(context[:current_user].building_id)
                       .with_visibility(visibility || "all")
                       .includes(:category, :user, :hidden_by)
      scope = scope.where(status: status) if status
      scope = scope.where(category_id: Ids.parse(category_id) || 0) unless category_id.nil?
      scope = scope.with_pending_reports(has_pending_reports) unless has_pending_reports.nil?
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

    field :usage_stats, Types::UsageStatsType, null: false, admin_only: true,
      description: "Successful participation (publications, new supports, participating residents) of the admin's community in the period, recorded since the events exist." do
      argument :from, GraphQL::Types::ISO8601Date, required: false, description: "First day (America/Santiago). Defaults per the README."
      argument :to, GraphQL::Types::ISO8601Date, required: false, description: "Last day (America/Santiago). Defaults to today."
    end

    def usage_stats(from: nil, to: nil)
      UsageReport.new(building_id: context[:current_user].building_id, period: ReportPeriod.new(from: from, to: to))
    rescue ReportPeriod::InvalidError => e
      raise Errors.invalid_period(e.reason)
    end

    private

    # Runs inside the resolver, so authentication (RootField) always goes first.
    def assist_text(text)
      AssistText.normalize!(text)
    rescue AssistText::InvalidError => e
      raise Errors.validation("text" => [ e.reason ])
    end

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
