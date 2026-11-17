# frozen_string_literal: true

# The calendar-day period of a report, always interpreted in America/Santiago.
#
# Both ends are inclusive days. Complaints are filtered with the half-open
# timestamp interval [start of +from+, start of the day after +to+), so a
# complaint created at 23:59:59 local time on +to+ is inside and one created at
# 00:00:00 the next day is outside. Date#in_time_zone-style construction through
# zone.local keeps days of 23 or 25 hours (daylight saving changes) correct.
#
# Defaults: no arguments -> the last DEFAULT_DAYS days ending today; only +from+
# -> up to today; only +to+ -> DEFAULT_DAYS days ending at +to+. Future dates
# are allowed. An inverted or longer-than-MAX_DAYS period raises InvalidError.
class ReportPeriod
  TIME_ZONE_NAME = "America/Santiago"
  DEFAULT_DAYS = 90
  MAX_DAYS = 366

  class InvalidError < StandardError
    attr_reader :reason

    # +reason+ is :inverted or :too_long.
    def initialize(reason)
      @reason = reason
      super("Invalid report period: #{reason}")
    end
  end

  Week = Data.define(:week_start, :week_end)

  attr_reader :from, :to

  def self.zone
    ActiveSupport::TimeZone[TIME_ZONE_NAME]
  end

  # +today+ is injectable for tests; by default it is today in America/Santiago.
  def initialize(from: nil, to: nil, today: self.class.zone.today)
    to ||= today
    from ||= to - (DEFAULT_DAYS - 1)

    raise InvalidError, :inverted if from > to
    raise InvalidError, :too_long if (to - from).to_i + 1 > MAX_DAYS

    @from = from
    @to = to
  end

  def time_zone
    TIME_ZONE_NAME
  end

  # Number of calendar days, both ends included.
  def days
    (to - from).to_i + 1
  end

  def starts_at
    start_of_day(from)
  end

  # Exclusive upper bound: the start of the day after +to+.
  def ends_before
    start_of_day(to + 1)
  end

  # Timestamp interval for created_at filters (end excluded).
  def range
    starts_at...ends_before
  end

  # Monday-to-Sunday weeks that touch the period, with the first and the last
  # one clipped to the period. A period of up to 366 days spans at most 54.
  def weeks
    monday = from.beginning_of_week(:monday)
    result = []
    while monday <= to
      result << Week.new(week_start: [ monday, from ].max, week_end: [ monday + 6, to ].min)
      monday += 7
    end
    result
  end

  private

  def start_of_day(date)
    self.class.zone.local(date.year, date.month, date.day)
  end
end
