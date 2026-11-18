# frozen_string_literal: true

# The aggregates behind usageStats: successful participation events of one
# community inside a period. Unlike ComplaintReport (visible complaints that
# exist today) this counts what was done once the events exist: hiding or
# restoring a complaint never changes it, and nothing before the first event
# is counted. Events are filtered by community and by the two participation
# types, aggregated in PostgreSQL and never loaded into Ruby.
#
# created_at of these events is the start of a Santiago day (see
# UsageEvent.record!), so the period range and the weekly grouping, which
# use day boundaries, place every event in the day it belongs to.
class UsageReport
  # Same small expression as ComplaintReport, over the event timestamp: created_at
  # is `timestamp without time zone` holding UTC, read as UTC and converted to
  # Santiago; date_trunc('week') starts on Monday. The zone name is a constant.
  LOCAL_WEEK_SQL = Arel.sql(
    "(date_trunc('week', (usage_events.created_at AT TIME ZONE 'UTC') AT TIME ZONE '#{ReportPeriod::TIME_ZONE_NAME}'))::date"
  )
  CREATED_SQL = Arel.sql("COUNT(*) FILTER (WHERE usage_events.event_type = '#{UsageEvent::COMPLAINT_CREATED}')")
  SUPPORTED_SQL = Arel.sql("COUNT(*) FILTER (WHERE usage_events.event_type = '#{UsageEvent::COMPLAINT_SUPPORTED}')")
  RESIDENTS_SQL = Arel.sql("COUNT(DISTINCT usage_events.user_id)")

  Weekly = Data.define(:week_start, :week_end, :publications, :new_supports, :participating_residents)

  attr_reader :period

  def initialize(building_id:, period:)
    @building_id = building_id
    @period = period
  end

  # Complaints published (complaint_created events). The author's first support
  # is part of the publication, not a support.
  def publications
    totals.fetch(:publications)
  end

  # Supports added to existing complaints (complaint_supported events).
  def new_supports
    totals.fetch(:new_supports)
  end

  # Distinct residents with at least one publication or new support in the
  # period. Not readers: someone who only consults is not counted.
  def participating_residents
    totals.fetch(:participating_residents)
  end

  # One row per Monday-to-Sunday week of the period, empty weeks included, in
  # chronological order, with the same three definitions. Residents are unique
  # within each week, so the weekly figures do not add up to the total.
  def weekly
    @weekly ||= begin
      rows = scope.group(LOCAL_WEEK_SQL).pluck(LOCAL_WEEK_SQL, CREATED_SQL, SUPPORTED_SQL, RESIDENTS_SQL).to_h do |monday, created, supported, residents|
        [ monday, [ created, supported, residents ] ]
      end
      period.weeks.map do |week|
        created, supported, residents = rows.fetch(week.week_start.beginning_of_week(:monday), [ 0, 0, 0 ])
        Weekly.new(week_start: week.week_start, week_end: week.week_end, publications: created, new_supports: supported, participating_residents: residents)
      end
    end
  end

  # Day (Santiago) of the earliest complaint_created or complaint_supported
  # event of the community, whatever the period; nil without such events. It
  # says when the first record exists, nothing about the completeness of what
  # happened afterwards or before.
  def first_recorded_on
    first = UsageEvent.participation.where(building_id: @building_id).minimum(:created_at)
    ReportPeriod.zone.at(first).to_date if first
  end

  private

  def scope
    UsageEvent.participation.where(building_id: @building_id, created_at: period.range)
  end

  def totals
    @totals ||= begin
      created, supported, residents = scope.pick(CREATED_SQL, SUPPORTED_SQL, RESIDENTS_SQL)
      { publications: created, new_supports: supported, participating_residents: residents }
    end
  end
end
