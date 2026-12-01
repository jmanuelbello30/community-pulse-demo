# frozen_string_literal: true

# The aggregates behind complaintStats and assemblyReport. Both GraphQL fields
# read from one instance, so their totals match by construction.
#
# Every figure is computed over the same scope: visible complaints of one
# community (Complaint.visible_in) created inside the period. Anonymous
# complaints count like any other; nothing here reads or returns the author.
# Aggregation happens in PostgreSQL; only grouped rows and the ranking reach Ruby.
class ComplaintReport
  DEFAULT_TOP_LIMIT = 10
  MAX_TOP_LIMIT = 50

  # created_at is `timestamp without time zone` holding UTC. Reading it as UTC
  # and converting to Santiago yields the same instant the period filter uses.
  # date_trunc('week') starts on Monday. The zone name is a constant, never input.
  LOCAL_WEEK_SQL = Arel.sql(
    "(date_trunc('week', (complaints.created_at AT TIME ZONE 'UTC') AT TIME ZONE '#{ReportPeriod::TIME_ZONE_NAME}'))::date"
  )

  StatusCount = Data.define(:status, :count)
  CategoryCount = Data.define(:category, :count)
  WeeklyCount = Data.define(:week_start, :week_end, :count)

  attr_reader :period, :top_limit, :generated_at

  def initialize(building_id:, period:, top_limit: DEFAULT_TOP_LIMIT)
    @building_id = building_id
    @period = period
    @top_limit = top_limit
    @generated_at = Time.current
  end

  # Number of complaints.
  def total_complaints
    status_rows.sum { |_, count, _| count }
  end

  # Sum of supports_count across complaints. One resident who supports several
  # complaints is counted once per complaint: this is NOT a unique-resident count.
  def supports_sum
    status_rows.sum { |_, _, supports| supports }
  end

  # Always the four statuses, in Complaint::STATUSES order.
  def status_counts
    @status_counts ||= begin
      counts = status_rows.to_h { |status, count, _| [ status, count ] }
      Complaint::STATUSES.keys.map { |status| StatusCount.new(status: status.to_s, count: counts.fetch(status.to_s, 0)) }
    end
  end

  # The whole global catalog, zeros included: count descending, then name and id.
  def category_counts
    @category_counts ||= begin
      counts = scope.group(:category_id).count
      Category.order(:name, :id)
              .map { |category| CategoryCount.new(category: category, count: counts.fetch(category.id, 0)) }
              .sort_by { |row| [ -row.count, row.category.name, row.category.id ] }
    end
  end

  # One row per Monday-to-Sunday week of the period, empty weeks included.
  def weekly_counts
    @weekly_counts ||= begin
      counts = scope.group(LOCAL_WEEK_SQL).count
      period.weeks.map do |week|
        monday = week.week_start.beginning_of_week(:monday)
        WeeklyCount.new(week_start: week.week_start, week_end: week.week_end, count: counts.fetch(monday, 0))
      end
    end
  end

  # Complaints with the most supports first (author excluded from each count);
  # ties go to the newest, then the highest id.
  def top_complaints
    @top_complaints ||= scope
      .order(supports_count: :desc, created_at: :desc, id: :desc)
      .limit(top_limit)
      .preload(:category)
      .to_a
  end

  private

  def scope
    Complaint.visible_in(@building_id).where(created_at: period.range)
  end

  # [status, complaints, supports] per status present in the period.
  def status_rows
    @status_rows ||= scope.group(:status).pluck(
      :status, Arel.sql("COUNT(*)"), Arel.sql("COALESCE(SUM(complaints.supports_count), 0)")
    )
  end
end
