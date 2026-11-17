require "test_helper"

# Automatic sanctions: three language incidents inside a rolling window of
# 168 hours. Time moves with travel_to; nothing touches the system clock.
class UserSanctionEscalationTest < ActiveSupport::TestCase
  OFFENSIVE = "El vecino es un idiota".freeze
  MARKER = "marcador-sancion-5521".freeze
  T0 = Time.utc(2026, 11, 17, 15, 0, 0)

  setup do
    @building = create_building(name: "Torres del Sol")
    @other_building = create_building(name: "Vista Verde")
    @category = create_category
    @user = create_user(building: @building)
    @other_user = create_user(building: @building)
    @foreign_user = create_user(building: @other_building)
    travel_to T0
  end

  # Returns the LanguageRejectedError of a rejected attempt.
  def reject!(user = @user, description: OFFENSIVE)
    Complaint.open_for!(author: user, category: @category, title: "Aviso", description: description)
    flunk "the attempt should have been rejected"
  rescue Complaint::LanguageRejectedError => error
    error
  end

  def reject_at(time, user = @user)
    travel_to time
    reject!(user)
  end

  def sanctions(user = @user)
    UserSanction.where(user_id: user.id).order(:id)
  end

  def incident_count(user = @user)
    ModerationIncident.where(user_id: user.id).count
  end

  # --- threshold ---------------------------------------------------------------

  test "the first and second rejections carry no sanction and the third activates it" do
    first = reject!
    second = reject!
    assert_nil first.sanction_ends_at
    assert_nil second.sanction_ends_at
    assert_equal 0, sanctions.count

    third = reject!

    sanction = sanctions.sole
    assert_equal 3, incident_count
    assert_equal T0, sanction.starts_at
    assert_equal T0 + 72.hours, sanction.ends_at
    assert_equal sanction.ends_at, third.sanction_ends_at
    assert_equal UserSanction::AUTOMATIC_REASON, sanction.reason
    assert_nil sanction.created_by_id
    assert_equal @building.id, sanction.building_id
    assert_equal ModerationIncident.where(user_id: @user.id).maximum(:created_at), sanction.starts_at,
      "the sanction starts at the very instant of the incident that triggered it"
  end

  test "the sanction and the third incident commit together" do
    2.times { reject! }
    reject!

    assert_equal [ 3, 1 ], [ incident_count, sanctions.count ]
  end

  test "other users and communities are not affected" do
    2.times { reject! }
    reject!(@other_user)
    reject!(@foreign_user)

    assert_equal 0, UserSanction.where.not(user_id: @user.id).count
    assert_equal 0, sanctions.count
  end

  test "only incidents of the publishing flow count" do
    2.times { create_moderation_incident(user: @user, context: "something_else") }

    reject!

    assert_equal 0, sanctions.count
  end

  test "incidents created before this increment count when they are inside the window" do
    2.times { create_moderation_incident(user: @user, created_at: T0 - 2.days) }
    assert_equal 0, sanctions.count, "inserting or reading them never creates a sanction"

    reject!

    assert_equal 1, sanctions.count
  end

  test "reading the active sanction never creates one" do
    3.times { create_moderation_incident(user: @user, created_at: T0 - 1.hour) }

    assert_nil UserSanction.active_for(@user, T0)
    assert_equal 0, sanctions.count
  end

  test "clearing the rejected text does not change the calculation" do
    2.times { reject! }
    ModerationIncident.purge_rejected_content!(before: T0)
    assert_equal [ nil, nil ], ModerationIncident.where(user_id: @user.id).pluck(:content)

    reject!

    assert_equal 1, sanctions.count
  end

  # --- rolling window of 168 hours -----------------------------------------------------

  test "an incident 167 hours 59 minutes 59 seconds old still counts" do
    reject_at(T0)
    reject_at(T0 + 100.hours)
    reject_at(T0 + 168.hours - 1.second)

    assert_equal 1, sanctions.count
  end

  test "an incident exactly 168 hours old no longer counts" do
    reject_at(T0)
    reject_at(T0 + 100.hours)
    reject_at(T0 + 168.hours)

    assert_equal 0, sanctions.count
    assert_equal 3, incident_count
  end

  test "an incident older than 168 hours does not count" do
    reject_at(T0)
    reject_at(T0 + 100.hours)
    reject_at(T0 + 168.hours + 1.second)

    assert_equal 0, sanctions.count
  end

  test "the window is 168 exact hours across the clock change in Santiago" do
    # Spring forward in Chile: 2026-09-06 04:00 UTC. A calendar week would be 167 hours here.
    start = Time.utc(2026, 9, 3, 12, 0, 0)
    reject_at(start)
    reject_at(start + 100.hours)
    reject_at(start + 168.hours)

    assert_equal 0, sanctions.count
  end

  # --- duration and expiry ------------------------------------------------------------

  test "the first sanction lasts 72 hours and a later one 120 hours" do
    3.times { reject! }
    first = sanctions.sole
    assert_equal 72.hours, first.ends_at - first.starts_at

    travel_to first.ends_at
    3.times { reject! }

    second = sanctions.last
    assert_equal 2, sanctions.count
    assert_equal first.ends_at, second.starts_at
    assert_equal 120.hours, second.ends_at - second.starts_at
  end

  test "a third sanction also lasts 120 hours" do
    3.times { reject! }
    travel_to sanctions.last.ends_at
    3.times { reject! }
    travel_to sanctions.last.ends_at
    3.times { reject! }

    assert_equal [ 72.hours, 120.hours, 120.hours ], sanctions.map { |sanction| sanction.ends_at - sanction.starts_at }
  end

  test "the duration does not change with the clock change in Santiago" do
    travel_to Time.utc(2026, 9, 4, 12, 0, 0)
    3.times { reject! }

    assert_equal 72.hours, sanctions.sole.ends_at - sanctions.sole.starts_at
  end

  test "the sanction is active from starts_at up to but excluding ends_at" do
    3.times { reject! }
    sanction = sanctions.sole

    assert_equal sanction, UserSanction.active_for(@user, sanction.starts_at)
    assert_equal sanction, UserSanction.active_for(@user, sanction.ends_at - 1.second)
    assert_nil UserSanction.active_for(@user, sanction.ends_at)
    assert_nil UserSanction.active_for(@user, sanction.starts_at - 1.second)
  end

  test "an attempt right before the end is blocked and right at the end is allowed" do
    3.times { reject! }
    ends_at = sanctions.sole.ends_at

    travel_to ends_at - 1.second
    assert_raises(UserSanction::ActiveError) { Complaint.open_for!(author: @user, category: @category, title: "Aviso", description: "Detalle") }

    travel_to ends_at
    complaint = Complaint.open_for!(author: @user, category: @category, title: "Aviso", description: "Detalle")
    assert complaint.persisted?
  end

  # --- blocking does not extend or duplicate -------------------------------------------

  test "attempts during the sanction record nothing and never extend it" do
    3.times { reject! }
    sanction = sanctions.sole

    travel_to T0 + 30.hours
    [ OFFENSIVE, "Detalle limpio" ].each do |description|
      error = assert_raises(UserSanction::ActiveError) do
        Complaint.open_for!(author: @user, category: @category, title: "Aviso", description: description)
      end
      assert_equal sanction.ends_at, error.ends_at
    end

    assert_equal 3, incident_count
    assert_equal [ sanction.id, sanction.ends_at ], [ sanctions.sole.id, sanctions.sole.ends_at ]
  end

  # --- incidents are never reused -------------------------------------------------------

  test "incidents from before the previous sanction are not reused" do
    3.times { reject! }
    travel_to sanctions.sole.ends_at # the three old incidents are still inside the 168 hours

    2.times { reject! }
    assert_equal 1, sanctions.count, "two new incidents are not enough"

    reject!
    assert_equal 2, sanctions.count
  end

  test "an incident exactly at the expiry counts as new" do
    3.times { reject! }
    travel_to sanctions.sole.ends_at

    3.times { reject! } # three incidents with the very same timestamp, the expiry instant

    assert_equal 2, sanctions.count
    assert_equal 6, incident_count
  end

  test "incidents sharing the timestamp of the sanction start are all old" do
    3.times { reject! } # three incidents with the same created_at as starts_at
    first = sanctions.sole
    assert_equal [ first.starts_at ], ModerationIncident.where(user_id: @user.id).distinct.pluck(:created_at)

    travel_to first.ends_at
    reject!
    reject!

    assert_equal 1, sanctions.count
  end

  test "lifting a sanction does not recover the incidents that caused it" do
    3.times { reject! }
    sanction = sanctions.sole

    travel_to T0 + 1.hour
    sanction.update!(lifted_at: Time.current, lifted_by: nil)
    assert_nil UserSanction.active_for(@user, Time.current), "a lifted sanction stops blocking"

    2.times { reject! }
    assert_equal 1, sanctions.count, "the three old incidents stay behind the boundary"

    reject!
    assert_equal 2, sanctions.count
  end

  test "an incident at the exact lift instant counts as new" do
    3.times { reject! }
    travel_to T0 + 1.hour
    sanctions.sole.update!(lifted_at: Time.current)

    3.times { reject! }

    assert_equal 2, sanctions.count
  end

  test "a lifted sanction is not a repeat offence: the next one lasts 72 hours" do
    3.times { reject! }
    travel_to T0 + 1.hour
    sanctions.sole.update!(lifted_at: Time.current)

    3.times { reject! }

    assert_equal 72.hours, sanctions.last.ends_at - sanctions.last.starts_at
  end

  test "the repeat offence never expires" do
    3.times { reject! }
    travel_to sanctions.sole.ends_at + 400.days

    3.times { reject! }

    assert_equal 120.hours, sanctions.last.ends_at - sanctions.last.starts_at
  end

  test "an effective end earlier than the stored one is what the user sees" do
    3.times { reject! }
    sanction = sanctions.sole
    sanction.update!(lifted_at: T0 + 2.hours)

    assert_equal T0 + 2.hours, sanction.effective_ends_at
    assert_equal sanction, UserSanction.active_for(@user, T0 + 2.hours - 1.second)
    assert_nil UserSanction.active_for(@user, T0 + 2.hours)
  end

  # --- failures ----------------------------------------------------------------------

  test "a failing sanction rolls the new incident back and leaks nothing" do
    log = StringIO.new
    test_logger = ActiveSupport::Logger.new(log)
    Rails.logger.broadcast_to(test_logger)
    2.times { reject! }
    ActiveRecord::Base.connection.execute("ALTER TABLE user_sanctions ADD CONSTRAINT test_reject_sanction CHECK (false)")

    error = assert_raises(UserSanction::PersistenceError) { reject!(description: "#{OFFENSIVE} #{MARKER}") }

    assert_equal "Could not record the sanction", error.message
    assert_nil error.cause
    assert_not_includes error.full_message(highlight: false), MARKER
    assert_not_includes log.string, MARKER
    assert_includes log.string, "UserSanction could not be recorded (ActiveRecord::CheckViolation)"
    assert_equal 2, incident_count, "the incident of the failed attempt was rolled back"
    assert_equal 0, sanctions.count
    assert_equal 0, Complaint.count
  ensure
    Rails.logger.stop_broadcasting_to(test_logger) if test_logger
  end

  test "a daily limit already reached records no incident and no sanction" do
    Complaint::DAILY_LIMIT.times { |index| create_published_complaint(user: @user, category: @category, title: "Existing #{index}", created_at: T0) }

    3.times do
      assert_raises(Complaint::DailyLimitReachedError) { reject! }
    end

    assert_equal [ 0, 0 ], [ incident_count, sanctions.count ]
  end
end
