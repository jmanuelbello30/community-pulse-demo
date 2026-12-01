class RemoveComplaintAuthorSupports < ActiveRecord::Migration[8.1]
  def up
    # Keep concurrent writes out while the affected counters are reconciled.
    execute "LOCK TABLE complaints, complaint_supports IN SHARE ROW EXCLUSIVE MODE"

    result = select_one(<<~SQL)
      WITH removed AS (
        DELETE FROM complaint_supports AS support
        USING complaints AS complaint
        WHERE support.complaint_id = complaint.id AND support.user_id = complaint.user_id
        RETURNING support.complaint_id
      ), corrected AS (
        UPDATE complaints AS complaint
        SET supports_count = (
          SELECT COUNT(*) FROM complaint_supports AS support
          WHERE support.complaint_id = complaint.id AND support.user_id <> complaint.user_id
        )
        WHERE complaint.id IN (SELECT complaint_id FROM removed)
        RETURNING complaint.id
      )
      SELECT (SELECT COUNT(*) FROM removed) AS removed_supports,
             (SELECT COUNT(*) FROM corrected) AS corrected_counters
    SQL

    say "Removed #{result.fetch('removed_supports')} author supports; reconciled #{result.fetch('corrected_counters')} complaint counters"
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "Removed author supports cannot be restored"
  end
end
