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

  test "digest is the hex SHA-256 of the token" do
    assert_equal Digest::SHA256.hexdigest("abc"), AuthToken.digest("abc")
    assert_equal 64, AuthToken.digest("abc").length
  end

  test "issue_for stores only the digest of a random URL-safe token" do
    travel_to Time.zone.local(2026, 3, 1, 9, 0, 0) do
      auth_token, plain_token = AuthToken.issue_for(@resident)

      assert_match(/\A[A-Za-z0-9_-]{43}\z/, plain_token)
      assert_equal AuthToken.digest(plain_token), auth_token.token_digest
      assert_not_equal plain_token, auth_token.token_digest
      assert_equal Time.zone.local(2026, 3, 8, 9, 0, 0), auth_token.expires_at
      assert_equal Time.zone.local(2026, 3, 1, 9, 0, 0), auth_token.last_used_at
      assert auth_token.persisted?
    end
  end

  test "issue_for generates a different token each time" do
    tokens = Array.new(3) { AuthToken.issue_for(@resident).last }

    assert_equal 3, tokens.uniq.size
  end

  test "issue_for accepts an explicit ttl" do
    travel_to Time.zone.local(2026, 3, 1, 9, 0, 0) do
      auth_token, = AuthToken.issue_for(@resident, ttl: 2.hours)

      assert_equal Time.zone.local(2026, 3, 1, 11, 0, 0), auth_token.expires_at
    end
  end

  test "find_active_by_token finds a live session and loads its user" do
    auth_token, plain_token = AuthToken.issue_for(@resident)

    found = AuthToken.find_active_by_token(plain_token)

    assert_equal auth_token, found
    assert found.association(:user).loaded?
  end

  test "find_active_by_token returns nil for blank, unknown or digest values" do
    auth_token, = AuthToken.issue_for(@resident)

    [ nil, "", "  ", "unknown", auth_token.token_digest ].each do |value|
      assert_nil AuthToken.find_active_by_token(value)
    end
  end

  test "a session is active strictly before expires_at" do
    auth_token, plain_token = travel_to(Time.zone.local(2026, 3, 1, 9, 0, 0)) do
      AuthToken.issue_for(@resident, ttl: 1.hour)
    end

    travel_to(auth_token.expires_at - 1.second) { assert_equal auth_token, AuthToken.find_active_by_token(plain_token) }
    travel_to(auth_token.expires_at) { assert_nil AuthToken.find_active_by_token(plain_token) }
  end

  test "active scope excludes expired sessions" do
    expired = create_auth_token(user: @resident, expires_at: 1.second.ago)

    assert_includes AuthToken.active, @resident_token
    assert_not_includes AuthToken.active, expired
  end

  test "touch_last_used! updates a NULL last_used_at" do
    assert_nil @resident_token.last_used_at

    assert @resident_token.touch_last_used!
    assert_not_nil @resident_token.reload.last_used_at
  end

  test "touch_last_used! writes at most once every five minutes" do
    auth_token, = travel_to(Time.zone.local(2026, 3, 1, 9, 0, 0)) { AuthToken.issue_for(@resident) }

    travel_to(Time.zone.local(2026, 3, 1, 9, 4, 59)) { assert_equal false, auth_token.touch_last_used! }
    assert_equal Time.zone.local(2026, 3, 1, 9, 0, 0), auth_token.reload.last_used_at

    travel_to(Time.zone.local(2026, 3, 1, 9, 5, 0)) { assert auth_token.touch_last_used! }
    assert_equal Time.zone.local(2026, 3, 1, 9, 5, 0), auth_token.reload.last_used_at
  end

  test "touch_last_used! does not recreate or revive a revoked session" do
    stale = AuthToken.find(@admin_token.id)
    AuthToken.where(id: @admin_token.id).delete_all

    assert_no_difference "AuthToken.count" do
      assert_equal false, stale.touch_last_used!
    end
    assert_not AuthToken.exists?(@admin_token.id)
  end

  test "touch_last_used! does not revive an expired session" do
    expired = create_auth_token(user: @resident, expires_at: 1.second.ago, last_used_at: 1.day.ago)
    last_used_at = expired.reload.last_used_at

    assert_equal false, expired.touch_last_used!
    assert_equal last_used_at, expired.reload.last_used_at
  end

  test "parse_session_ttl_days accepts whole positive numbers" do
    assert_equal 7, AuthToken.parse_session_ttl_days("7")
    assert_equal 1, AuthToken.parse_session_ttl_days("1")
    assert_equal 30, AuthToken.parse_session_ttl_days(30)
    assert_equal AuthToken::MAX_SESSION_TTL_DAYS, AuthToken.parse_session_ttl_days(AuthToken::MAX_SESSION_TTL_DAYS.to_s)
  end

  test "parse_session_ttl_days rejects anything else with a clear message" do
    [ "0", "-1", "1.5", "abc", "", " 7", "7 ", "1e3", nil, (AuthToken::MAX_SESSION_TTL_DAYS + 1).to_s ].each do |value|
      error = assert_raises(ArgumentError, "expected #{value.inspect} to be rejected") do
        AuthToken.parse_session_ttl_days(value)
      end
      assert_match(/AUTH_SESSION_TTL_DAYS must be a whole number of days/, error.message)
    end
  end

  test "session_ttl defaults to seven days and follows the configuration" do
    original = Rails.configuration.x.auth.session_ttl_days
    assert_equal 7.days, AuthToken.session_ttl

    Rails.configuration.x.auth.session_ttl_days = "3"
    assert_equal 3.days, AuthToken.session_ttl

    Rails.configuration.x.auth.session_ttl_days = "0"
    assert_raises(ArgumentError) { AuthToken.session_ttl }
  ensure
    Rails.configuration.x.auth.session_ttl_days = original
  end
end
