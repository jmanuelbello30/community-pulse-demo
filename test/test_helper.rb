ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require_relative "support/graphql_helpers"

module ActionDispatch
  class IntegrationTest
    include GraphqlHelpers
  end
end

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    parallelize(workers: :number_of_processors)

    # Test data is created with Active Record inside each test's transaction,
    # parents first, so no fixtures are loaded and foreign keys stay enforced.
    def create_building(**attrs)
      Building.create!({ name: "Torres del Sol" }.merge(attrs))
    end

    def create_category(**attrs)
      suffix = SecureRandom.hex(4)
      Category.create!({ name: "Category #{suffix}", slug: "category-#{suffix}" }.merge(attrs))
    end

    def create_user(building:, **attrs)
      User.create!({
        building: building,
        name: "Test User",
        email: "user-#{SecureRandom.hex(4)}@example.com",
        password: "password123"
      }.merge(attrs))
    end

    def create_auth_token(user:, **attrs)
      AuthToken.create!({
        user: user,
        token_digest: "digest-#{SecureRandom.hex(8)}",
        expires_at: 1.day.from_now
      }.merge(attrs))
    end

    # The building defaults to the author's community.
    def create_complaint(user:, category: create_category, **attrs)
      Complaint.create!({
        building: user.building,
        user: user,
        category: category,
        title: "Broken elevator",
        description: "The elevator has been out of service for two days."
      }.merge(attrs))
    end

    # A published complaint as Complaint.open_for! leaves it (the author's first
    # support and supports_count 1), created directly so tests that only need
    # many complaints of one author do not go through the daily limit or the
    # language filter. Tests of those rules use open_for! itself.
    def create_published_complaint(user:, category: create_category, **attrs)
      complaint = create_complaint(user: user, category: category, **attrs)
      ComplaintSupport.create!(complaint: complaint, user: user)
      Complaint.update_counters(complaint.id, supports_count: 1)
      complaint.reload
    end

    def create_complaint_support(complaint:, user:)
      ComplaintSupport.create!(complaint: complaint, user: user)
    end

    def create_status_change(complaint:, changed_by:, **attrs)
      StatusChange.create!({
        complaint: complaint,
        changed_by: changed_by,
        from_status: :new,
        to_status: :in_review
      }.merge(attrs))
    end

    def create_moderation_incident(user:, **attrs)
      ModerationIncident.create!({
        building: user.building,
        user: user,
        context: "complaint_description"
      }.merge(attrs))
    end

    def create_user_sanction(user:, **attrs)
      UserSanction.create!({
        building: user.building,
        user: user,
        starts_at: Time.current,
        ends_at: 7.days.from_now,
        reason: "Repeated violations"
      }.merge(attrs))
    end

    def create_usage_event(user:, **attrs)
      UsageEvent.create!({
        building: user.building,
        user: user,
        event_type: "complaint_created"
      }.merge(attrs))
    end

    # Asserts that the block violates a PostgreSQL constraint. The block runs
    # inside a savepoint so the test transaction stays usable afterwards.
    def assert_database_error(error_class = ActiveRecord::StatementInvalid, &block)
      assert_raises(error_class) do
        ActiveRecord::Base.transaction(requires_new: true, &block)
      end
    end
  end
end
