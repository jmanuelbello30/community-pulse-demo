require "test_helper"
require "rake"

class ModerationIncidentRetentionTest < ActiveSupport::TestCase
  setup do
    @building = create_building
    @resident = create_user(building: @building)
    @now = Time.zone.parse("2026-06-15 12:00:00")
    @cutoff = @now - ModerationIncident::RETENTION_DAYS.days
  end

  def incident_at(time, **attrs)
    create_moderation_incident(user: @resident, content: "rejected text", flagged_terms: [ "idiota" ], created_at: time, updated_at: time, **attrs)
  end

  def purge(**args)
    ModerationIncident.purge_rejected_content!(**args)
  end

  test "retention is 30 days" do
    assert_equal 30, ModerationIncident::RETENTION_DAYS
  end

  test "clears the content before, at and after the cutoff" do
    travel_to @now do
      older = incident_at(@cutoff - 1.second)
      exact = incident_at(@cutoff)
      newer = incident_at(@cutoff + 1.second)

      assert_equal 2, purge

      assert_nil older.reload.content
      assert_nil exact.reload.content, "an incident exactly 30 days old is cleared"
      assert_equal "rejected text", newer.reload.content
    end
  end

  test "keeps the rows and the minimal data for later increments" do
    travel_to @now do
      incident = incident_at(@cutoff - 1.day, context: "complaint_title")
      kept = %w[id building_id user_id context flagged_terms created_at]
      before = incident.attributes.slice(*kept)

      purge

      assert_equal before, incident.reload.attributes.slice(*kept)
      assert_equal @now, incident.updated_at
    end
  end

  test "is idempotent and leaves cleared and recent rows untouched" do
    travel_to @now do
      cleared = create_moderation_incident(user: @resident, content: nil, created_at: @cutoff - 5.days, updated_at: @cutoff - 5.days)
      old = incident_at(@cutoff - 2.days)
      recent = incident_at(@now - 1.day)

      assert_equal 1, purge
      assert_equal 0, purge
      assert_equal 0, purge

      assert_equal @cutoff - 5.days, cleared.reload.updated_at, "a row without content is not touched"
      assert_equal @now - 1.day, recent.reload.updated_at
      assert_equal @now, old.reload.updated_at
      assert_equal 3, ModerationIncident.count
    end
  end

  test "accepts an explicit cutoff" do
    travel_to @now do
      incident = incident_at(@now - 2.days)

      assert_equal 0, purge(before: @now - 3.days)
      assert_equal 1, purge(before: @now - 2.days)
      assert_nil incident.reload.content
    end
  end

  test "does not depend on user sanctions" do
    travel_to @now do
      incident = incident_at(@cutoff - 1.day)
      sanction = create_user_sanction(user: @resident)

      purge

      assert_nil incident.reload.content
      assert_equal sanction, UserSanction.find(sanction.id)
    end
  end

  test "the rake task clears old content, prints only a count and can run twice" do
    Rails.application.load_tasks unless Rake::Task.task_defined?("moderation:purge_rejected_content")
    task = Rake::Task["moderation:purge_rejected_content"]

    travel_to @now do
      old = incident_at(@cutoff - 1.day)
      recent = incident_at(@now - 1.day)

      first, = capture_io { task.reenable; task.invoke }
      second, = capture_io { task.reenable; task.invoke }

      assert_equal "Texto rechazado eliminado en 1 incidente(s) con más de 30 días.\n", first
      assert_equal "Texto rechazado eliminado en 0 incidente(s) con más de 30 días.\n", second
      assert_not_includes first, "rejected text"
      assert_nil old.reload.content
      assert_equal "rejected text", recent.reload.content
    end
  end
end
