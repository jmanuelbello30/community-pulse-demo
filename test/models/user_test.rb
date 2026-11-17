require "test_helper"

class UserTest < ActiveSupport::TestCase
  setup do
    @building_one = create_building(name: "Torres del Sol")
    @building_two = create_building(name: "Edificio Los Andes")
    @resident_one = create_user(building: @building_one, name: "Ana Residente", email: "ana@example.com", unit: "101")
    @admin_one = create_user(building: @building_one, name: "Beto Admin", email: "beto@example.com", role: :admin)
    @resident_two = create_user(building: @building_two, name: "Carla Residente", email: "carla@example.com", unit: "202")
    @resident_token = create_auth_token(user: @resident_one)
    @admin_token = create_auth_token(user: @admin_one)
  end

  def build_user(**attrs)
    User.new({
      building: @building_one,
      name: "New User",
      email: "new@example.com",
      password: "password123"
    }.merge(attrs))
  end

  test "helper-built users are valid" do
    [ @resident_one, @admin_one, @resident_two ].each do |user|
      assert user.valid?, user.errors.full_messages.to_sentence
    end
  end

  test "requires building" do
    user = build_user(building: nil)

    assert_not user.valid?
    assert_includes user.errors[:building], "must exist"
  end

  test "requires name and email" do
    user = build_user(name: " ", email: "")

    assert_not user.valid?
    assert_includes user.errors[:name], "can't be blank"
    assert_includes user.errors[:email], "can't be blank"
  end

  test "requires a password on creation" do
    user = build_user(password: nil)

    assert_not user.valid?
    assert_includes user.errors[:password], "can't be blank"
  end

  test "rejects passwords shorter than 8 characters" do
    user = build_user(password: "short12")

    assert_not user.valid?
    assert user.errors.of_kind?(:password, :too_short)
  end

  test "accepts an 8 character password" do
    assert build_user(password: "12345678").valid?
  end

  test "stores a bcrypt digest, not the password" do
    user = build_user
    user.save!

    assert_not_equal "password123", user.password_digest
    assert user.password_digest.start_with?("$2")
  end

  test "authenticates with the right password only" do
    user = @resident_one

    assert user.authenticate("password123")
    assert_not user.authenticate("wrong-password")
  end

  test "normalizes email with strip and downcase" do
    user = build_user(email: "  MiXed@Example.COM ")

    assert_equal "mixed@example.com", user.email
  end

  test "persists the normalized email" do
    user = build_user(email: "  MiXed@Example.COM ")
    user.save!

    assert_equal "mixed@example.com", user.reload.email
    assert_equal user, User.find_by(email: "mixed@example.com")
  end

  test "strips the name" do
    user = build_user(name: "  Dora Resident  ")
    user.save!

    assert_equal "Dora Resident", user.name
    assert_equal "Dora Resident", user.reload.name
  end

  test "whitespace-only name and email are blank after normalization" do
    user = build_user(name: "   ", email: "   ")

    assert_equal "", user.name
    assert_equal "", user.email
    assert_not user.valid?
    assert_includes user.errors[:name], "can't be blank"
    assert_includes user.errors[:email], "can't be blank"
  end

  test "nil name and email are not normalized and fail presence validation" do
    user = build_user(name: nil, email: nil)

    assert_nil user.name
    assert_nil user.email
    assert_not user.valid?
    assert_includes user.errors[:name], "can't be blank"
    assert_includes user.errors[:email], "can't be blank"
  end

  test "rejects malformed emails" do
    user = build_user(email: "not-an-email")

    assert_not user.valid?
    assert user.errors.of_kind?(:email, :invalid)
  end

  test "email is unique after normalization" do
    user = build_user(email: "  ANA@example.com ")

    assert_not user.valid?
    assert_includes user.errors[:email], "has already been taken"
  end

  test "email uniqueness is global across communities" do
    user = build_user(building: @building_two, email: @resident_one.email)

    assert_not user.valid?
    assert_includes user.errors[:email], "has already been taken"
  end

  test "unit is optional and accepts NULL" do
    user = build_user(unit: nil)

    assert user.valid?
    user.save!
    assert_nil user.reload.unit
    assert_nil @admin_one.reload.unit
  end

  test "role defaults to resident" do
    user = build_user
    user.save!

    assert user.resident?
    assert_equal 0, User.connection.select_value("SELECT role FROM users WHERE id = #{user.id.to_i}")
  end

  test "supports resident and admin roles" do
    assert @resident_one.resident?
    assert @admin_one.admin?
    assert_equal({ "resident" => 0, "admin" => 1 }, User.roles)
  end

  test "rejects an invalid role" do
    user = build_user(role: "superuser")

    assert_not user.valid?
    assert user.errors.of_kind?(:role, :inclusion)
  end

  test "belongs to its building" do
    assert_equal @building_one, @resident_one.building
    assert_equal @building_two, @resident_two.building
  end

  test "has many auth tokens" do
    assert_includes @resident_one.auth_tokens, @resident_token
    assert_not_includes @resident_one.auth_tokens, @admin_token
  end

  test "destroying a user destroys its auth tokens" do
    user = @resident_one

    assert_difference -> { AuthToken.count }, -1 do
      user.destroy!
    end
  end

  # One scenario per history association. The user under test owns exactly one
  # kind of record, so each rejection is attributable to that association.
  def create_history_for(user, association)
    author = create_user(building: user.building)

    case association
    when :complaints then create_complaint(user: user)
    when :complaint_supports then create_complaint_support(complaint: create_complaint(user: author), user: user)
    when :hidden_complaints
      create_complaint(user: author, hidden_by: user, hidden_at: Time.current, hidden_reason: "Duplicate")
    when :status_changes_made
      create_status_change(complaint: create_complaint(user: author), changed_by: user)
    when :moderation_incidents then create_moderation_incident(user: user)
    when :user_sanctions then create_user_sanction(user: user)
    when :sanctions_created then create_user_sanction(user: author, created_by: user)
    when :sanctions_lifted then create_user_sanction(user: author, lifted_by: user, lifted_at: Time.current)
    when :usage_events then create_usage_event(user: user)
    else raise ArgumentError, "unknown association #{association}"
    end
  end

  %i[
    complaints complaint_supports hidden_complaints status_changes_made moderation_incidents
    user_sanctions sanctions_created sanctions_lifted usage_events
  ].each do |association|
    test "cannot be destroyed while it has #{association} and keeps its auth tokens" do
      user = create_user(building: @building_one)
      token = create_auth_token(user: user)
      create_history_for(user, association)

      assert_no_difference [ "User.count", "AuthToken.count" ] do
        assert_not user.destroy
      end
      assert user.errors.of_kind?(:base, :"restrict_dependent_destroy.has_many")
      assert_includes user.errors[:base].first, association.to_s.humanize(capitalize: false)
      assert AuthToken.exists?(token.id)
      assert User.exists?(user.id)
    end
  end

  test "can be destroyed without history and destroys its auth tokens" do
    user = create_user(building: @building_one)
    create_auth_token(user: user)

    assert_difference [ "User.count", "AuthToken.count" ], -1 do
      assert user.destroy
    end
  end

  test "has history associations" do
    author = create_user(building: @building_one)
    complaint = create_complaint(user: @resident_one)
    other = create_complaint(user: author, hidden_by: @admin_one, hidden_at: Time.current, hidden_reason: "Duplicate")
    support = create_complaint_support(complaint: complaint, user: author)
    change = create_status_change(complaint: complaint, changed_by: @admin_one)
    incident = create_moderation_incident(user: @resident_one)
    sanction = create_user_sanction(user: @resident_one, created_by: @admin_one, lifted_by: @admin_one, lifted_at: Time.current)
    event = create_usage_event(user: @resident_one)

    assert_includes @resident_one.complaints, complaint
    assert_includes author.complaint_supports, support
    assert_includes @admin_one.hidden_complaints, other
    assert_includes @admin_one.status_changes_made, change
    assert_includes @resident_one.moderation_incidents, incident
    assert_includes @resident_one.user_sanctions, sanction
    assert_includes @admin_one.sanctions_created, sanction
    assert_includes @admin_one.sanctions_lifted, sanction
    assert_includes @resident_one.usage_events, event
  end

  test "building_id cannot be reassigned after creation" do
    assert_includes User.readonly_attributes, "building_id"

    assert_raises(ActiveRecord::ReadonlyAttributeError) { @resident_one.building_id = @building_two.id }
    assert_raises(ActiveRecord::ReadonlyAttributeError) { @resident_one.building = @building_two }
    assert_raises(ActiveRecord::ReadonlyAttributeError) { @resident_one.update(building_id: @building_two.id) }
    assert_raises(ActiveRecord::ActiveRecordError) { @resident_one.update_column(:building_id, @building_two.id) }
    assert_raises(ActiveRecord::ActiveRecordError) { @resident_one.update_columns(building_id: @building_two.id) }
  end

  test "the persisted community stays the same after a rejected change" do
    user = User.find(@resident_one.id)

    assert_raises(ActiveRecord::ReadonlyAttributeError) { user.update(name: "Renamed", building_id: @building_two.id) }

    assert_equal @building_one.id, User.where(id: @resident_one.id).pick(:building_id)
    assert_equal "Ana Residente", User.find(@resident_one.id).name
  end

  test "building_id can still be set while creating the user" do
    user = build_user(building: @building_two)
    user.save!

    assert_equal @building_two.id, user.reload.building_id
  end

  test "other attributes can still be updated" do
    @resident_one.update!(name: "Ana Maria", unit: "102")

    assert_equal "Ana Maria", @resident_one.reload.name
    assert_equal "102", @resident_one.unit
    assert_equal @building_one, @resident_one.building
  end

  test "database rejects NULL name, email and password digest" do
    %i[name email password_digest].each do |column|
      attrs = { building_id: @building_one.id, name: "N", email: "n@example.com", password_digest: "x" }
      attrs[column] = nil

      assert_database_error(ActiveRecord::NotNullViolation) do
        User.new(attrs).save!(validate: false)
      end
    end
  end

  test "database rejects emails that differ only by case" do
    assert_database_error(ActiveRecord::RecordNotUnique) do
      User.new(
        building_id: @building_two.id, name: "Dup", email: "ANA@EXAMPLE.COM", password_digest: "x"
      ).save!(validate: false)
    end
  end

  test "database rejects roles outside the allowed values" do
    assert_database_error(ActiveRecord::StatementInvalid) do
      User.connection.execute(<<~SQL)
        INSERT INTO users (building_id, name, email, password_digest, role, created_at, updated_at)
        VALUES (#{@building_one.id}, 'R', 'role@example.com', 'x', 2, now(), now())
      SQL
    end
  end

  test "database rejects a missing building" do
    assert_database_error(ActiveRecord::InvalidForeignKey) do
      User.new(building_id: 0, name: "N", email: "fk@example.com", password_digest: "x").save!(validate: false)
    end
  end

  test "database keeps the check constraint after an expected error" do
    assert_database_error(ActiveRecord::StatementInvalid) do
      User.connection.execute("UPDATE users SET role = 9 WHERE id = #{@resident_one.id}")
    end

    assert @resident_one.reload.resident?
  end
end
