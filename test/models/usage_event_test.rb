require "test_helper"

class UsageEventTest < ActiveSupport::TestCase
  setup do
    @building = create_building(name: "Torres del Sol")
    @other_building = create_building(name: "Edificio Los Andes")
    @resident = create_user(building: @building)
    @outsider = create_user(building: @other_building)
  end

  def build_event(**attrs)
    UsageEvent.new({ building: @building, user: @resident, event_type: "complaint_created" }.merge(attrs))
  end

  test "helper-built event is valid" do
    assert create_usage_event(user: @resident).valid?
  end

  test "requires building, user and event_type" do
    event = UsageEvent.new(event_type: "  ")

    assert_not event.valid?
    assert_includes event.errors[:building], "must exist"
    assert_includes event.errors[:user], "must exist"
    assert_includes event.errors[:event_type], "can't be blank"
  end

  test "strips the event_type" do
    assert_equal "login", build_event(event_type: "  login ").event_type
  end

  test "metadata defaults to an empty hash" do
    assert_equal({}, UsageEvent.new.metadata)
    assert_equal({}, create_usage_event(user: @resident).reload.metadata)
  end

  test "persists nested metadata as jsonb" do
    event = create_usage_event(user: @resident, metadata: { "channel" => "web", "tags" => [ "a", "b" ], "nested" => { "n" => 1 } })

    assert_equal :jsonb, UsageEvent.columns_hash["metadata"].type
    assert_equal({ "channel" => "web", "tags" => [ "a", "b" ], "nested" => { "n" => 1 } }, event.reload.metadata)
  end

  test "metadata must be a Hash" do
    [ nil, [], [ 1 ], "text", 1 ].each do |value|
      event = build_event(metadata: value)

      assert_not event.valid?, "#{value.inspect} should be rejected"
      assert_includes event.errors[:metadata], "must be a Hash"
    end
  end

  test "an empty hash is a valid metadata" do
    assert build_event(metadata: {}).valid?
  end

  test "user must belong to the event's community" do
    event = build_event(user: @outsider)

    assert_not event.valid?
    assert event.errors.of_kind?(:user, :different_community)
  end

  test "associations" do
    event = create_usage_event(user: @resident)

    assert_equal @building, event.building
    assert_includes @building.usage_events, event
    assert_includes @resident.usage_events, event
    assert_empty @outsider.usage_events
  end

  test "database rejects NULL event_type and metadata" do
    assert_database_error(ActiveRecord::NotNullViolation) do
      build_event(event_type: nil).save!(validate: false)
    end
    assert_database_error(ActiveRecord::NotNullViolation) do
      UsageEvent.connection.execute(<<~SQL)
        INSERT INTO usage_events (building_id, user_id, event_type, metadata, created_at, updated_at)
        VALUES (#{@building.id}, #{@resident.id}, 'login', NULL, now(), now())
      SQL
    end
  end

  test "database rejects metadata that is not a JSON object" do
    assert_no_difference -> { UsageEvent.count } do
      [ "'[]'::jsonb", "'[1, 2]'::jsonb", "'\"text\"'::jsonb", "'1'::jsonb", "'null'::jsonb" ].each do |literal|
        assert_database_error(ActiveRecord::CheckViolation) do
          UsageEvent.connection.execute(<<~SQL)
            INSERT INTO usage_events (building_id, user_id, event_type, metadata, created_at, updated_at)
            VALUES (#{@building.id}, #{@resident.id}, 'login', #{literal}, now(), now())
          SQL
        end
      end
    end
  end

  test "database rejects missing building and user" do
    assert_database_error(ActiveRecord::InvalidForeignKey) do
      build_event.tap { |event| event.building_id = 0 }.save!(validate: false)
    end
    assert_database_error(ActiveRecord::InvalidForeignKey) do
      build_event.tap { |event| event.user_id = 0 }.save!(validate: false)
    end
  end
end
