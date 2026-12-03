require "test_helper"
require_relative "../../db/seeds/hosted_demo"

class HostedDemoTest < ActiveSupport::TestCase
  DATABASE = "community_pulse_demo_loader_test"

  # Exercise real database writes on the ordinary test DB. The identity check
  # against PostgreSQL itself is exercised separately, without this override.
  class TestLoader < HostedDemo
    private

    def database_name(_connection)
      DATABASE
    end
  end

  setup do
    @env = {
      "DEMO_DATABASE_NAME" => DATABASE,
      "DEMO_RESIDENT_PASSWORD" => SecureRandom.hex(20),
      "DEMO_ADMIN_PASSWORD" => SecureRandom.hex(20)
    }
  end

  test "creates only the Torres roster, catalog and three ranked complaints" do
    travel_to Time.utc(2026, 12, 1, 4) do
      assert_empty prepare

      assert_equal "Condominio Torres del Sol (demo)", Building.sole.name
      assert_equal 6, User.count
      assert_equal CategoryCatalog::ENTRIES.map { |entry| entry.fetch(:slug) }.sort, Category.order(:slug).pluck(:slug)
      assert_predicate user("marcos.vidal"), :admin?
      assert_predicate user("ana.morales"), :resident?
      assert user("marcos.vidal").authenticate(@env.fetch("DEMO_ADMIN_PASSWORD"))
      assert user("ana.morales").authenticate(@env.fetch("DEMO_RESIDENT_PASSWORD"))

      other_users = User.where.not(id: [ user("ana.morales").id, user("marcos.vidal").id ])
      assert_equal 4, other_users.pluck(:password_digest).uniq.size
      other_users.each do |member|
        assert_not member.authenticate(DemoData::PASSWORD)
        assert_not member.authenticate(@env.fetch("DEMO_RESIDENT_PASSWORD"))
        assert_not member.authenticate(@env.fetch("DEMO_ADMIN_PASSWORD"))
      end

      complaints = Complaint.order(supports_count: :desc).to_a
      assert_equal "Ruido persistente y descalce en ascensor torre B", complaints.first.title
      assert_equal "ascensores", complaints.first.category.slug
      assert_equal [ 3, 1, 0 ], complaints.map(&:supports_count)
      assert_equal [ 3, 1, 0 ], complaints.map { |complaint| complaint.complaint_supports.count }
      assert_equal %w[camila.rojas diego.fuentes elena.paredes].map { |name| user(name).id }.sort,
        complaints.first.complaint_supports.pluck(:user_id).sort
      assert_equal [ user("camila.rojas").id ], complaints.second.complaint_supports.pluck(:user_id)
      assert complaints.all? { |complaint| complaint.user == user("bruno.salazar") && complaint.status_new? && !complaint.hidden_at? }
      santiago_today = ReportPeriod.zone.today
      period = ReportPeriod.new(from: santiago_today.beginning_of_month, to: santiago_today)
      assert complaints.all? { |complaint| period.range.cover?(complaint.created_at) }
    end
  end

  test "reports month and interaction drift without rewriting existing rows" do
    travel_to(Time.utc(2026, 12, 3, 12)) { prepare }
    main = Complaint.find_by!(supports_count: 3)
    comparison = Complaint.find_by!(supports_count: 1)
    Complaint.support!(complaint_id: main.id, by: user("ana.morales"))
    Complaint.change_status!(complaint_id: main.id, to: :in_review, by: user("marcos.vidal"))
    Complaint.hide!(complaint_id: comparison.id, reason: "Demo moderation", by: user("marcos.vidal"))

    before = snapshot
    warnings = travel_to(Time.utc(2027, 1, 3, 12)) { prepare }
    assert_equal 3, warnings.size
    assert warnings.all? { |warning| warning.include?("outside the current Santiago report month") }
    assert_match(/status is in_review.*4 actual, 4 stored, 3 expected/, warnings.first)
    assert_includes warnings.second, "hidden"
    assert_equal before, snapshot
  end

  test "an unchanged rerun is quiet and does not write or rotate passwords" do
    assert_empty prepare
    before = snapshot
    assert_empty prepare
    @env["DEMO_ADMIN_PASSWORD"] = SecureRandom.hex(20)
    assert_match(/DEMO_ADMIN_PASSWORD does not match/, assert_raises(HostedDemo::Error) { prepare }.message)
    assert_equal before, snapshot
  end

  test "rejects missing or unsafe operator settings and a different actual database" do
    %w[DEMO_DATABASE_NAME DEMO_RESIDENT_PASSWORD DEMO_ADMIN_PASSWORD].each do |variable|
      missing = @env.except(variable)
      assert_includes assert_raises(HostedDemo::Error) { TestLoader.new(env: missing).call }.message, variable
    end
    @env["DEMO_DATABASE_NAME"] = "community_pulse_production"
    assert_match(/starting with community_pulse_demo_/, assert_raises(HostedDemo::Error) { prepare }.message)

    @env["DEMO_DATABASE_NAME"] = "community_pulse_demo_definitely_not_this_database"
    assert_match(/connected PostgreSQL database does not match/,
      assert_raises(HostedDemo::Error) { HostedDemo.new(env: @env).call }.message)
    assert_equal [ 0, 0, 0 ], [ Building.count, User.count, Category.count ]
  end

  test "refuses to adopt a pre-existing community even with the fictional name" do
    building = create_building(name: "Condominio Torres del Sol (demo)")
    create_user(building: building, email: "ana.morales@demo.example")
    before = snapshot
    assert_match(/existing community/, assert_raises(HostedDemo::Error) { prepare }.message)
    assert_equal before, snapshot
  end

  test "keeps password and digest writes out of Rails SQL debug logs" do
    log = StringIO.new
    logger = ActiveSupport::Logger.new(log)
    ActiveRecord::Base.logger.broadcast_to(logger)

    prepare

    assert_match(/Building Create.*INSERT INTO "buildings"/, log.string)
    assert_match(/ComplaintSupport Create.*INSERT INTO "complaint_supports"/, log.string)
    assert_no_match(/INSERT INTO "users"|password_digest/, log.string)
    User.pluck(:password_digest).each { |digest| assert_not_includes log.string, digest }
    @env.values_at("DEMO_RESIDENT_PASSWORD", "DEMO_ADMIN_PASSWORD").each do |password|
      assert_not_includes log.string, password
    end
  ensure
    ActiveRecord::Base.logger.stop_broadcasting_to(logger)
  end

  private

  def prepare
    TestLoader.new(env: @env).call
  end

  def user(local_part)
    User.find_by!(email: "#{local_part}@demo.example")
  end

  def snapshot
    [ Building, Category, User, Complaint, ComplaintSupport, StatusChange, UsageEvent ].map do |model|
      model.order(:id).map(&:attributes)
    end
  end
end
