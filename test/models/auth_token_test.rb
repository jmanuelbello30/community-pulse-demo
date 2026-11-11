require "test_helper"

class AuthTokenTest < ActiveSupport::TestCase
  setup do
    building = create_building
    @resident = create_user(building: building, email: "ana@example.com")
    @admin = create_user(building: building, email: "beto@example.com", role: :admin)
    @resident_token = create_auth_token(user: @resident, token_digest: "digest-resident-one")
    @admin_token = create_auth_token(user: @admin, token_digest: "digest-admin-one", last_used_at: 1.hour.ago)
  end

  def build_token(**attrs)
    AuthToken.new({
      user: @resident,
      token_digest: "digest-new",
      expires_at: 1.day.from_now
    }.merge(attrs))
  end

  test "helper-built auth tokens are valid" do
    [ @resident_token, @admin_token ].each do |token|
      assert token.valid?, token.errors.full_messages.to_sentence
    end
  end

  test "requires user" do
    token = build_token(user: nil)

    assert_not token.valid?
    assert_includes token.errors[:user], "must exist"
  end

  test "requires token_digest and expires_at" do
    token = build_token(token_digest: nil, expires_at: nil)

    assert_not token.valid?
    assert_includes token.errors[:token_digest], "can't be blank"
    assert_includes token.errors[:expires_at], "can't be blank"
  end

  test "token_digest must be unique" do
    token = build_token(token_digest: @resident_token.token_digest)

    assert_not token.valid?
    assert_includes token.errors[:token_digest], "has already been taken"
  end

  test "last_used_at is optional and accepts NULL" do
    token = build_token(last_used_at: nil)

    assert token.valid?
    token.save!
    assert_nil token.reload.last_used_at
    assert_nil @resident_token.reload.last_used_at
  end

  test "belongs to a user" do
    assert_equal @resident, @resident_token.user
  end

  test "database rejects NULL token_digest and expires_at" do
    assert_database_error(ActiveRecord::NotNullViolation) do
      build_token(token_digest: nil).save!(validate: false)
    end
    assert_database_error(ActiveRecord::NotNullViolation) do
      build_token(expires_at: nil).save!(validate: false)
    end
  end

  test "database rejects a duplicate token_digest" do
    assert_database_error(ActiveRecord::RecordNotUnique) do
      build_token(token_digest: @admin_token.token_digest).save!(validate: false)
    end
  end

  test "database rejects a missing user" do
    assert_database_error(ActiveRecord::InvalidForeignKey) do
      AuthToken.new(user_id: 0, token_digest: "orphan", expires_at: 1.day.from_now).save!(validate: false)
    end
  end
end
