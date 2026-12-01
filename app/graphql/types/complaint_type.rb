# frozen_string_literal: true

module Types
  # Every response that includes a complaint (queries and mutation payloads)
  # goes through this type, so the anonymity rule lives here and nowhere else.
  # Supporter identities remain private; only the total and the viewer's own
  # support and authorship status are exposed.
  class ComplaintType < Types::BaseObject
    description "A complaint or suggestion of a community."

    field :id, ID, null: false
    field :title, String, null: false
    field :description, String, null: false
    field :status, Types::ComplaintStatusEnum, null: false
    field :resolution, String, null: true, description: "Public explanation of the final resolution, if recorded."
    field :anonymous, Boolean, null: false
    field :supports_count, Integer, null: false, description: "Number of supports from residents other than the author."
    field :viewer_is_author, Boolean, null: false,
      description: "Whether the authenticated account authored this complaint, even when anonymous."
    field :viewer_has_supported, Boolean, null: false,
      description: "Whether the authenticated account has supported this complaint."
    field :has_pending_reports, Boolean, null: false
    field :viewer_has_reported, Boolean, null: false,
      description: "Whether the authenticated account has ever reported this complaint."
    field :viewer_has_pending_report, Boolean, null: false,
      description: "Whether the authenticated account has a pending report on this complaint."
    field :created_at, GraphQL::Types::ISO8601DateTime, null: false
    field :category, Types::CategoryType, null: false
    field :author, Types::ComplaintAuthorType, null: true,
      description: "Null when the complaint is anonymous, for every viewer."

    def author
      object.anonymous? ? nil : object.user
    end

    def resolution
      return unless object.status_resolved?

      dataloader.with(Sources::ComplaintResolution).load(object.id)
    end

    def viewer_is_author
      object.user_id == context[:current_user]&.id
    end

    def viewer_has_supported
      dataloader.with(Sources::ViewerComplaintSupport, context[:current_user].id).load(object.id)
    end

    def has_pending_reports
      dataloader.with(Sources::ComplaintReportPresence).load(object.id)
    end

    def viewer_has_reported
      dataloader.with(Sources::ComplaintReportPresence, reporter_id: context[:current_user].id).load(object.id)
    end

    def viewer_has_pending_report
      return false unless (viewer = context[:current_user])

      dataloader.with(Sources::ComplaintReportPresence, reporter_id: viewer.id, pending_only: true).load(object.id)
    end
  end
end
