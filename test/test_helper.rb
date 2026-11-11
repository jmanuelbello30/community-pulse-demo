ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"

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

    # Asserts that the block violates a PostgreSQL constraint. The block runs
    # inside a savepoint so the test transaction stays usable afterwards.
    def assert_database_error(error_class = ActiveRecord::StatementInvalid, &block)
      assert_raises(error_class) do
        ActiveRecord::Base.transaction(requires_new: true, &block)
      end
    end
  end
end
