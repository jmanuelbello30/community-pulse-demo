require "test_helper"

class BuildingTest < ActiveSupport::TestCase
  setup do
    @building = create_building(name: "Torres del Sol")
  end

  test "helper-built building is valid" do
    assert @building.valid?
  end

  test "requires a name" do
    building = Building.new(name: "  ")

    assert_not building.valid?
    assert_includes building.errors[:name], "can't be blank"
  end

  test "strips the name" do
    assert_equal "Torres", Building.new(name: "  Torres  ").name
  end

  test "allows repeated names across communities" do
    duplicate = Building.new(name: @building.name)

    assert duplicate.valid?
    assert duplicate.save
  end

  test "has many users" do
    other_building = create_building(name: "Edificio Los Andes")
    resident = create_user(building: @building)
    other_resident = create_user(building: other_building)

    assert_includes @building.users, resident
    assert_not_includes @building.users, other_resident
  end

  test "cannot be destroyed while it has users" do
    create_user(building: @building)

    assert_no_difference -> { Building.count } do
      assert_not @building.destroy
    end
    assert_not_empty @building.errors[:base]
  end

  test "can be destroyed without users" do
    building = Building.create!(name: "Empty building")

    assert_difference -> { Building.count }, -1 do
      assert building.destroy
    end
  end

  test "database rejects a null name" do
    assert_database_error(ActiveRecord::NotNullViolation) do
      Building.new.save!(validate: false)
    end
  end
end
