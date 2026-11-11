require "test_helper"

class UserSanctionTest < ActiveSupport::TestCase
  setup do
    @building = create_building(name: "Torres del Sol")
    @other_building = create_building(name: "Edificio Los Andes")
    @resident = create_user(building: @building)
    @admin = create_user(building: @building, role: :admin)
    @outsider = create_user(building: @other_building, role: :admin)
    @starts_at = Time.zone.parse("2026-12-01 10:00:00")
  end

  def build_sanction(**attrs)
    UserSanction.new({
      building: @building,
      user: @resident,
      starts_at: @starts_at,
      ends_at: @starts_at + 7.days,
      reason: "Repeated violations"
    }.merge(attrs))
  end

  test "helper-built sanction is valid" do
    assert create_user_sanction(user: @resident).valid?
  end

  test "requires building, user, starts_at, ends_at and reason" do
    sanction = UserSanction.new

    assert_not sanction.valid?
    assert_includes sanction.errors[:building], "must exist"
    assert_includes sanction.errors[:user], "must exist"
    assert_includes sanction.errors[:starts_at], "can't be blank"
    assert_includes sanction.errors[:ends_at], "can't be blank"
    assert_includes sanction.errors[:reason], "can't be blank"
  end

  test "strips the reason" do
    assert_equal "Spam", build_sanction(reason: "  Spam  ").reason
  end

  test "ends_at must be after starts_at" do
    assert build_sanction(ends_at: @starts_at + 1.second).valid?

    [ @starts_at, @starts_at - 1.day ].each do |ends_at|
      sanction = build_sanction(ends_at: ends_at)

      assert_not sanction.valid?
      assert_includes sanction.errors[:ends_at], "must be after starts_at"
    end
  end

  test "missing dates do not raise the period error" do
    sanction = build_sanction(ends_at: nil)

    assert_not sanction.valid?
    assert_not_includes sanction.errors[:ends_at], "must be after starts_at"
  end

  test "created_by, lifted_by and lifted_at are optional" do
    sanction = create_user_sanction(user: @resident).reload

    assert_nil sanction.created_by
    assert_nil sanction.lifted_by
    assert_nil sanction.lifted_at
  end

  test "accepts created_by and lifted_by from the same community" do
    lifted_at = @starts_at + 1.day
    sanction = create_user_sanction(
      user: @resident, starts_at: @starts_at, ends_at: @starts_at + 7.days,
      created_by: @admin, lifted_by: @admin, lifted_at: lifted_at
    ).reload

    assert_equal @admin, sanction.created_by
    assert_equal @admin, sanction.lifted_by
    assert_equal lifted_at, sanction.lifted_at
  end

  test "user, created_by and lifted_by must belong to the sanction's community" do
    { user: @outsider, created_by: @outsider, lifted_by: @outsider }.each do |association, actor|
      sanction = build_sanction(association => actor)

      assert_not sanction.valid?, "#{association} from another community should be invalid"
      assert sanction.errors.of_kind?(association, :different_community)
    end
  end

  test "associations" do
    sanction = create_user_sanction(user: @resident, created_by: @admin, lifted_by: @admin, lifted_at: Time.current)

    assert_equal @building, sanction.building
    assert_includes @building.user_sanctions, sanction
    assert_includes @resident.user_sanctions, sanction
    assert_includes @admin.sanctions_created, sanction
    assert_includes @admin.sanctions_lifted, sanction
    assert_empty @resident.sanctions_created
  end

  test "database rejects NULL required columns" do
    %i[starts_at ends_at reason].each do |column|
      assert_database_error(ActiveRecord::NotNullViolation) do
        sanction = build_sanction
        sanction[column] = nil
        sanction.save!(validate: false)
      end
    end
  end

  test "database rejects an end that is not after the start" do
    assert_no_difference -> { UserSanction.count } do
      assert_database_error(ActiveRecord::CheckViolation) do
        build_sanction(ends_at: @starts_at).save!(validate: false)
      end
      assert_database_error(ActiveRecord::CheckViolation) do
        build_sanction(ends_at: @starts_at - 1.hour).save!(validate: false)
      end
    end
  end

  test "database rejects missing building, user and actors" do
    %i[building_id user_id created_by_id lifted_by_id].each do |column|
      assert_database_error(ActiveRecord::InvalidForeignKey) do
        build_sanction.tap { |sanction| sanction[column] = 0 }.save!(validate: false)
      end
    end
  end
end
