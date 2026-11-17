namespace :moderation do
  desc "Clears the rejected text of moderation incidents older than 30 days, keeping the rows"
  task purge_rejected_content: :environment do
    cleared = ModerationIncident.purge_rejected_content!
    puts "Texto rechazado eliminado en #{cleared} incidente(s) con más de #{ModerationIncident::RETENTION_DAYS} días."
  end
end
