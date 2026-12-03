namespace :demo do
  desc "Prepare fictional data in an explicitly selected, dedicated PostgreSQL demo database"
  task prepare: :environment do
    require Rails.root.join("db/seeds/hosted_demo")

    HostedDemo.new.call.each { |warning| warn warning }
    puts "Demo preparation complete. Existing demo data was not reset."
  rescue HostedDemo::Error => error
    abort "Demo preparation refused: #{error.message}"
  end
end
