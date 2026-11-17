# frozen_string_literal: true

module Types
  # Every response that includes a complaint (queries and mutation payloads)
  # goes through this type, so the anonymity rule lives here and nowhere else.
  # There is no user field and no supports list: supporters stay unreachable and
  # only their number is exposed.
  class ComplaintType < Types::BaseObject
    description "A complaint or suggestion of a community."

    field :id, ID, null: false
    field :title, String, null: false
    field :description, String, null: false
    field :status, Types::ComplaintStatusEnum, null: false
    field :anonymous, Boolean, null: false
    field :supports_count, Integer, null: false, description: "Number of supports, the author's included."
    field :created_at, GraphQL::Types::ISO8601DateTime, null: false
    field :category, Types::CategoryType, null: false
    field :author, Types::ComplaintAuthorType, null: true,
      description: "Null when the complaint is anonymous, for every viewer."

    def author
      object.anonymous? ? nil : object.user
    end
  end
end
