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
  end
end
