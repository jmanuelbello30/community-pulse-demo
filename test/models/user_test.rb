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
