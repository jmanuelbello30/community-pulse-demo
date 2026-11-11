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

  test "history associations restrict deletion" do
    %i[users complaints moderation_incidents user_sanctions usage_events].each do |name|
      reflection = Building.reflect_on_association(name)

      assert_equal :has_many, reflection.macro, "#{name} should be a has_many"
      assert_equal :restrict_with_error, reflection.options[:dependent], "#{name} should restrict deletion"
    end
  end

  test "has many complaints, moderation incidents, sanctions and usage events" do
    resident = create_user(building: @building)
    complaint = create_complaint(user: resident)
    incident = create_moderation_incident(user: resident)
    sanction = create_user_sanction(user: resident)
    event = create_usage_event(user: resident)

    assert_includes @building.complaints, complaint
    assert_includes @building.moderation_incidents, incident
    assert_includes @building.user_sanctions, sanction
    assert_includes @building.usage_events, event
  end

  test "cannot be destroyed while it has history" do
    resident = create_user(building: @building)
    create_complaint(user: resident)

    assert_no_difference [ "Building.count", "Complaint.count", "User.count" ] do
      assert_not @building.destroy
    end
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
