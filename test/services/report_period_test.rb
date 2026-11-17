require "test_helper"

class ReportPeriodTest < ActiveSupport::TestCase
  TODAY = Date.new(2026, 6, 15) # a Monday

  def period(from: nil, to: nil)
    ReportPeriod.new(from: from, to: to, today: TODAY)
  end

  test "without arguments it covers the last 90 days ending today" do
    result = period

    assert_equal TODAY, result.to
    assert_equal Date.new(2026, 3, 18), result.from
    assert_equal 90, result.days
    assert_equal "America/Santiago", result.time_zone
  end

  test "with only from it ends today" do
    result = period(from: Date.new(2026, 6, 1))

    assert_equal [ Date.new(2026, 6, 1), TODAY ], [ result.from, result.to ]
  end

  test "with only to it spans 90 days ending at to" do
    result = period(to: Date.new(2026, 2, 28))

    assert_equal Date.new(2026, 2, 28), result.to
    assert_equal Date.new(2025, 12, 1), result.from
    assert_equal 90, result.days
  end

  test "today is computed in Santiago and not in UTC" do
    # 02:30 UTC on June 16 is still June 15 at 22:30 in Santiago (UTC-4).
    travel_to Time.utc(2026, 6, 16, 2, 30) do
      assert_equal Date.new(2026, 6, 15), ReportPeriod.new.to
    end
    travel_to Time.utc(2026, 6, 16, 4, 0) do
      assert_equal Date.new(2026, 6, 16), ReportPeriod.new.to
    end
  end

  test "a single day is a valid period" do
    result = period(from: TODAY, to: TODAY)

    assert_equal 1, result.days
  end

  test "an inverted period is rejected" do
    error = assert_raises(ReportPeriod::InvalidError) { period(from: Date.new(2026, 6, 2), to: Date.new(2026, 6, 1)) }

    assert_equal :inverted, error.reason
  end

  test "only from in the future is inverted" do
    error = assert_raises(ReportPeriod::InvalidError) { period(from: TODAY + 1) }

    assert_equal :inverted, error.reason
  end

  test "future dates are allowed" do
    result = period(from: TODAY + 10, to: TODAY + 20)

    assert_equal 11, result.days
  end

  test "366 days are accepted and 367 are rejected" do
    from = Date.new(2026, 1, 1)

    assert_equal 366, period(from: from, to: from + 365).days
    error = assert_raises(ReportPeriod::InvalidError) { period(from: from, to: from + 366) }
    assert_equal :too_long, error.reason
  end

  test "only from older than 366 days before today is too long" do
    assert_raises(ReportPeriod::InvalidError) { period(from: TODAY - 366) }
    assert_equal 366, period(from: TODAY - 365).days
  end

  test "the interval runs from the local start of from to the local start of the day after to" do
    result = period(from: Date.new(2026, 6, 10), to: Date.new(2026, 6, 12))

    assert_equal Time.utc(2026, 6, 10, 4), result.starts_at.utc
    assert_equal Time.utc(2026, 6, 13, 4), result.ends_before.utc
    assert result.range.exclude_end?
  end

  test "a day that gains an hour when daylight saving time ends lasts 25 hours" do
    result = period(from: Date.new(2026, 4, 4), to: Date.new(2026, 4, 4))

    assert_equal 25.hours, result.ends_before - result.starts_at
  end

  test "a day that loses an hour when daylight saving time starts lasts 23 hours" do
    result = period(from: Date.new(2026, 9, 6), to: Date.new(2026, 9, 6))

    assert_equal 23.hours, result.ends_before - result.starts_at
  end

  test "weeks start on Monday and the ends are clipped to the period" do
    weeks = period(from: Date.new(2026, 6, 10), to: Date.new(2026, 6, 22)).weeks

    assert_equal(
      [ [ "2026-06-10", "2026-06-14" ], [ "2026-06-15", "2026-06-21" ], [ "2026-06-22", "2026-06-22" ] ],
      weeks.map { |week| [ week.week_start.to_s, week.week_end.to_s ] }
    )
  end

  test "366 days starting on a Sunday span 54 partial weeks" do
    from = Date.new(2026, 1, 4) # a Sunday
    weeks = period(from: from, to: from + 365).weeks

    assert_equal 54, weeks.size
    assert_equal [ from, from ], [ weeks.first.week_start, weeks.first.week_end ]
    assert_equal [ from + 365, from + 365 ], [ weeks.last.week_start, weeks.last.week_end ]
    assert_equal 366, weeks.sum { |week| (week.week_end - week.week_start).to_i + 1 }
  end
end
