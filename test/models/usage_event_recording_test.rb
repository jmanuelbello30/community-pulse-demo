require "test_helper"

# UsageEvent.record!: the only write path of the participation events.
class UsageEventRecordingTest < ActiveSupport::TestCase
  SANTIAGO = ReportPeriod.zone

  setup do
    @building = create_building(name: "Torres del Sol")
    @user = create_user(building: @building)
    @at = SANTIAGO.local(2026, 11, 17, 15, 30, 12)
  end

  test "records the two approved types with empty metadata, the community of the user and no complaint reference" do
    UsageEvent::PARTICIPATION_TYPES.each do |type|
      event = UsageEvent.record!(type, user: @user, at: @at)

      assert_equal [ type, {}, @building.id, @user.id ], [ event.event_type, event.metadata, event.building_id, event.user_id ]
    end
    assert_equal [ "complaint_created", "complaint_supported" ], UsageEvent::PARTICIPATION_TYPES
    assert_equal [], UsageEvent.column_names & %w[complaint_id complaint_support_id]
  end

  test "refuses any other event type, including the ones the table still accepts" do
    [ "login", "complaint_status_changed", "", nil, :complaint_created ].each do |type|
      assert_raises(ArgumentError, "#{type.inspect} must be refused") { UsageEvent.record!(type, user: @user, at: @at) }
    end
    assert create_usage_event(user: @user, event_type: "login").persisted?, "other rows stay valid"
    assert_equal 1, UsageEvent.count
  end

  test "accepts no attributes besides the type, the user and the date" do
    assert_raises(ArgumentError) { UsageEvent.record!("complaint_created", user: @user, at: @at, metadata: { "title" => "x" }) }
    assert_raises(ArgumentError) { UsageEvent.record!("complaint_created", user: @user, at: @at, complaint_id: 1) }
    assert_raises(ArgumentError) { UsageEvent.record!("complaint_created", user: @user) }
    assert_raises(ArgumentError) { UsageEvent.record!("complaint_created", user: @user, at: nil) }
    assert_equal 0, UsageEvent.count
  end

  test "created_at and updated_at hold the start of the Santiago day, not the instant of the write" do
    event = UsageEvent.record!("complaint_created", user: @user, at: @at)

    assert_equal SANTIAGO.local(2026, 11, 17), event.created_at
    assert_equal event.created_at, event.updated_at
    assert_equal event.created_at, event.reload.created_at
  end

  test "the day changes at midnight in Santiago, not in UTC" do
    before = UsageEvent.record!("complaint_created", user: @user, at: SANTIAGO.local(2026, 11, 17, 23, 59, 59, 999_999))
    after = UsageEvent.record!("complaint_created", user: @user, at: SANTIAGO.local(2026, 11, 18, 0, 0, 0))
    late_utc_same_day = UsageEvent.record!("complaint_created", user: @user, at: Time.utc(2026, 11, 18, 2, 30)) # 23:30 of the 17th in Santiago

    assert_equal SANTIAGO.local(2026, 11, 17), before.created_at
    assert_equal SANTIAGO.local(2026, 11, 18), after.created_at
    assert_equal before.created_at, late_utc_same_day.created_at
  end

  test "the day start is the same instant ReportPeriod uses, also on days of 23 and 25 hours" do
    [ Date.new(2026, 4, 4), Date.new(2026, 4, 5), Date.new(2026, 9, 5), Date.new(2026, 9, 6), Date.new(2026, 9, 7) ].each do |date|
      event = UsageEvent.record!("complaint_supported", user: @user, at: SANTIAGO.local(date.year, date.month, date.day, 12))

      assert_equal ReportPeriod.new(from: date, to: date).starts_at, event.created_at, date.to_s
      assert ReportPeriod.new(from: date, to: date).range.cover?(event.created_at)
      assert_not ReportPeriod.new(from: date + 1, to: date + 1).range.cover?(event.created_at)
    end
  end

  test "a failing insert raises a generic error without cause and logs only its class" do
    log = StringIO.new
    test_logger = ActiveSupport::Logger.new(log)
    Rails.logger.broadcast_to(test_logger)
    ActiveRecord::Base.connection.execute("ALTER TABLE usage_events ADD CONSTRAINT test_reject_events CHECK (false)")

    error = assert_raises(UsageEvent::RecordingError) { UsageEvent.record!("complaint_created", user: @user, at: @at) }

    assert_equal "Could not record the usage event", error.message
    assert_nil error.cause
    assert_includes log.string, "UsageEvent could not be recorded (ActiveRecord::CheckViolation)"
    assert_not_kind_of ActiveRecord::RecordInvalid, error
  ensure
    Rails.logger.stop_broadcasting_to(test_logger) if test_logger
  end

  test "building a complaint or a support through the helpers writes no event: there are no callbacks" do
    category = create_category
    complaint = create_published_complaint(user: @user, category: category)
    create_complaint_support(complaint: complaint, user: create_user(building: @building))

    assert_equal 0, UsageEvent.count
  end
end
