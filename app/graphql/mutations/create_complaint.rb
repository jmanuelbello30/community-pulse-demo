# frozen_string_literal: true

module Mutations
  class CreateComplaint < BaseMutation
    description "Creates a complaint with the author's first support. Residents only. " \
                "Rejected with INAPPROPRIATE_LANGUAGE when the text contains a listed expression and with " \
                "DAILY_LIMIT_REACHED after 3 complaints in a day (America/Santiago). A user under a temporary " \
                "sanction gets USER_SANCTIONED; the third rejection inside 7 days activates it and reports its " \
                "end in extensions.sanction.endsAt."

    resident_only

    # Author, community, status and counters are never client input.
    argument :title, String, required: true
    argument :description, String, required: true
    argument :category_id, ID, required: true
    argument :anonymous, Boolean, required: false, default_value: false

    field :complaint, Types::ComplaintType, null: false

    def resolve(title:, description:, category_id:, anonymous:)
      category = Category.find_by(id: Ids.parse(category_id))
      raise Errors.validation("categoryId" => [ "not_found" ]) if category.nil?

      complaint = Complaint.open_for!(
        author: context[:current_user], category: category,
        title: title, description: description, anonymous: anonymous == true
      )
      { complaint: complaint }
    rescue ActiveRecord::RecordInvalid => e
      raise Errors.validation(validation_details(e.record))
    rescue Complaint::ResidentRequiredError
      raise Errors.forbidden
    rescue Complaint::DailyLimitReachedError => e
      raise Errors.daily_limit_reached(limit: e.limit, resets_at: e.resets_at)
    rescue UserSanction::ActiveError => e
      raise Errors.user_sanctioned(ends_at: e.ends_at)
    rescue Complaint::LanguageRejectedError => e
      raise Errors.inappropriate_language(e.fields, sanction_ends_at: e.sanction_ends_at)
    end

    private

    # Only the arguments a client controls are reported, with Rails error types.
    def validation_details(record)
      record.errors.details.slice(:title, :description).transform_values do |errors|
        errors.map { |error| error[:error].to_s }
      end.transform_keys(&:to_s)
    end
  end
end
