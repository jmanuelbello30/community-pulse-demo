require "test_helper"
require Rails.root.join("db/seeds/category_catalog")
require Rails.root.join("db/seeds/demo_data")

class DemoSeedsTest < ActiveSupport::TestCase
  DEMO_EMAIL_DOMAIN = "@demo.example".freeze

  setup do
    # Runs inside the test transaction, so the wipe is rolled back afterwards.
    # It makes the test independent of whatever the database already holds.
    [
      StatusChange, ComplaintSupport, Complaint, AuthToken, ModerationIncident,
      UserSanction, UsageEvent, User, Building, Category
    ].each(&:delete_all)
  end

  def run_seeds
    Rails.application.load_seed
  end

  def demo_buildings
    Building.where(name: DemoData::BUILDINGS.values)
  end

  def demo_complaints
    Complaint.where(building: demo_buildings)
  end

  def snapshot
    {
      categories: Category.order(:id).pluck(:id, :updated_at),
      buildings: Building.order(:id).pluck(:id, :updated_at),
      users: User.order(:id).pluck(:id, :updated_at, :password_digest),
      complaints: Complaint.order(:id).pluck(:id, :created_at, :updated_at, :supports_count),
      supports: ComplaintSupport.order(:id).pluck(:id, :created_at, :updated_at),
      status_changes: StatusChange.order(:id).pluck(:id, :created_at, :updated_at)
    }
  end

  test "creates the eight global categories" do
    run_seeds

    assert_equal %w[agua luz ascensores ruido seguridad areas-comunes limpieza otros].sort, Category.pluck(:slug).sort
    assert_equal "Áreas comunes", Category.find_by(slug: "areas-comunes").name
    Category.find_each do |category|
      assert_not_empty category.keywords, "#{category.slug} should have keywords"
      assert category.valid?
    end
  end

  test "category catalog does not depend on demo data" do
    CategoryCatalog.call

    assert_equal 8, Category.count
    assert_equal 0, Building.count
  end

  test "category catalog keeps the name and keywords of existing categories" do
    Category.create!(name: "Mi agua", slug: "agua", keywords: [ "personalizada" ])

    CategoryCatalog.call

    agua = Category.find_by!(slug: "agua")
    assert_equal "Mi agua", agua.name
    assert_equal [ "personalizada" ], agua.keywords
    assert_equal 8, Category.count
  end

  test "creates two communities with one admin and several residents each" do
    run_seeds

    assert_equal 2, demo_buildings.count
    assert_equal 11, User.count
    torres = Building.find_by!(name: DemoData::BUILDINGS[:torres])
    vista = Building.find_by!(name: DemoData::BUILDINGS[:vista])
    assert_equal [ 1, 5 ], [ torres.users.admin.count, torres.users.resident.count ]
    assert_equal [ 1, 4 ], [ vista.users.admin.count, vista.users.resident.count ]
    User.find_each do |user|
      assert user.email.end_with?(DEMO_EMAIL_DOMAIN)
      assert user.authenticate(DemoData::PASSWORD)
      assert_nil user.unit if user.admin?
      assert_not_nil user.unit if user.resident?
    end
  end

  test "creates forty complaints distributed by community and status" do
    run_seeds

    assert_equal 40, Complaint.count
    assert_equal({ "new" => 14, "in_review" => 10, "in_progress" => 8, "resolved" => 8 }, Complaint.group(:status).count)
    assert_equal [ 22, 18 ], DemoData::BUILDINGS.values.map { |name| Complaint.where(building: Building.find_by!(name: name)).count }
    assert_equal Category.count, Complaint.distinct.count(:category_id)
    assert Complaint.group(:category_id).count.values.all? { |count| count >= 2 }
  end

  test "creates anonymous and hidden complaints with coherent fields" do
    run_seeds

    assert_equal 7, Complaint.where(anonymous: true).count
    assert_equal 3, Complaint.where.not(hidden_at: nil).count

    Complaint.find_each do |complaint|
      if complaint.hidden_at
        assert_not_nil complaint.hidden_by, "hidden complaint needs hidden_by"
        assert complaint.hidden_by.admin?
        assert_equal complaint.building_id, complaint.hidden_by.building_id
        assert complaint.hidden_reason.present?
        assert_operator complaint.hidden_at, :>=, complaint.created_at
        assert_operator complaint.hidden_at, :<=, Time.current
      else
        assert_nil complaint.hidden_by
        assert_nil complaint.hidden_reason
      end
    end
  end

  test "keeps every record inside its community" do
    run_seeds

    assert_equal 0, Complaint.joins(:user).where("users.building_id <> complaints.building_id").count
    assert_equal 0, Complaint.joins(:hidden_by).where("users.building_id <> complaints.building_id").count
    assert_equal 0, ComplaintSupport.joins(:user, :complaint).where("users.building_id <> complaints.building_id").count
    assert_equal 0, StatusChange.joins(:changed_by, :complaint).where("users.building_id <> complaints.building_id").count
    assert_equal 0, Complaint.where.not(building_id: demo_buildings.select(:id)).count
  end

  test "creates the demo supports in resident order without the author" do
    run_seeds

    assert_equal 0, ComplaintSupport.joins(:user).where(users: { role: User.roles[:admin] }).count
    assert_empty ComplaintSupport.group(:complaint_id, :user_id).having("COUNT(*) > 1").count

    DemoData::COMPLAINTS.each do |building_key, rows|
      building = Building.find_by!(name: DemoData::BUILDINGS.fetch(building_key))
      resident_ids = building.users.resident.order(:id).ids
      rows.each_with_index do |row, index|
        complaint = building.complaints.find_by!(title: row.fetch(:title))
        expected = (1..row.fetch(:supports)).map { |offset| resident_ids[(index + offset) % resident_ids.size] }
        assert_equal expected, complaint.complaint_supports.order(:id).pluck(:user_id)
        assert_not_includes expected, complaint.user_id
      end
    end
  end

  test "supports_count equals the real number of supports" do
    run_seeds

    mismatched = Complaint.left_joins(:complaint_supports)
      .group("complaints.id")
      .having("complaints.supports_count <> COUNT(complaint_supports.id)")
      .count
    assert_empty mismatched
    assert_equal 0, Complaint.minimum(:supports_count)
  end

  test "creates the status history up to the initial demo status" do
    run_seeds

    path = DemoData::STATUS_PATH.map(&:to_s)
    Complaint.find_each do |complaint|
      changes = complaint.status_changes.order(:created_at, :id).to_a
      expected = path.take(path.index(complaint.status) + 1).each_cons(2).to_a

      assert_equal expected, changes.map { |change| [ change.from_status, change.to_status ] }
      assert changes.all? { |change| change.changed_by.admin? && change.changed_by.building_id == complaint.building_id }
      timestamps = [ complaint.created_at ] + changes.map(&:created_at)
      assert_equal timestamps.sort, timestamps, "history must be chronological"
      assert_operator timestamps.last, :<=, Time.current
    end
    assert_equal 0, Complaint.status_new.joins(:status_changes).count
    assert_equal 50, StatusChange.count
  end

  test "sets resolved_at only for resolved complaints" do
    run_seeds

    Complaint.includes(:status_changes).find_each do |complaint|
      if complaint.status_resolved?
        assert_not_nil complaint.resolved_at
        assert_operator complaint.resolved_at, :>=, complaint.created_at
        assert_in_delta complaint.status_changes.maximum(:created_at).to_f, complaint.resolved_at.to_f, 1
      else
        assert_nil complaint.resolved_at
      end
    end
  end

  test "does not create tokens, sanctions, incidents or usage events" do
    run_seeds

    assert_equal 0, AuthToken.count
    assert_equal 0, UserSanction.count
    assert_equal 0, ModerationIncident.count
    assert_equal 0, UsageEvent.count
  end

  test "running the seeds twice keeps the same records and ids" do
    run_seeds
    ids = { complaints: Complaint.order(:id).pluck(:id), users: User.order(:id).pluck(:id), supports: ComplaintSupport.order(:id).pluck(:id) }
    counts = [ Category.count, Building.count, User.count, Complaint.count, ComplaintSupport.count, StatusChange.count ]

    run_seeds

    assert_equal ids, { complaints: Complaint.order(:id).pluck(:id), users: User.order(:id).pluck(:id), supports: ComplaintSupport.order(:id).pluck(:id) }
    assert_equal counts, [ Category.count, Building.count, User.count, Complaint.count, ComplaintSupport.count, StatusChange.count ]
  end

  test "a second run changes no password_digest, updated_at or timestamps" do
    run_seeds
    before = snapshot

    travel 1.hour do
      run_seeds
    end

    assert_equal before, snapshot
  end

  test "keeps records unrelated to the demo untouched" do
    other_building = create_building(name: "Edificio Ajeno")
    other_user = create_user(building: other_building, email: "ajeno@example.com")
    other_category = create_category(name: "Mascotas", slug: "mascotas")
    other_complaint = create_complaint(
      user: other_user, category: other_category, title: "Fuga de agua en el estacionamiento B", supports_count: 7
    )
    foreign = [ other_building, other_user, other_complaint, other_category ].map { |record| [ record.class, record.id, record.reload.updated_at ] }

    run_seeds
    run_seeds

    foreign.each do |klass, id, updated_at|
      assert_equal updated_at, klass.find(id).updated_at, "#{klass} #{id} should not change"
    end
    assert_equal 7, other_complaint.reload.supports_count
    assert_equal 0, other_complaint.complaint_supports.count
    assert_equal 40, demo_complaints.count
    assert_equal 9, Category.count
    assert_equal 12, User.count
  end

  test "keeps manual changes to a demo complaint between runs" do
    run_seeds
    complaint = demo_complaints.find_by!(title: "Fuga de agua en el estacionamiento B")
    untouched = demo_complaints.where.not(id: complaint.id).order(:id).pluck(:id, :updated_at, :supports_count)
    extra_resident = User.resident.where(building_id: complaint.building_id)
      .where.not(id: complaint.user_id).where.not(id: complaint.complaint_supports.select(:user_id)).first
    assert_not_nil extra_resident, "the demo complaint should have a resident without support"

    admin = complaint.building.users.admin.first
    create_complaint_support(complaint: complaint, user: extra_resident)
    complaint.update!(description: "Texto editado a mano", status: :in_progress)
    manual_change = create_status_change(complaint: complaint, changed_by: admin, from_status: :new, to_status: :in_progress)
    history_count = complaint.status_changes.count
    supports_count = complaint.complaint_supports.count
    updated_at = complaint.reload.updated_at

    run_seeds

    complaint.reload
    assert_equal "Texto editado a mano", complaint.description
    assert complaint.status_in_progress?
    assert_equal history_count, complaint.status_changes.count
    assert StatusChange.exists?(manual_change.id)
    assert ComplaintSupport.exists?(complaint: complaint, user: extra_resident)
    assert_equal supports_count, complaint.complaint_supports.count
    assert_equal supports_count, complaint.supports_count, "counter reconciled with the real supports"
    assert_operator complaint.updated_at, :>=, updated_at
    assert_equal untouched, demo_complaints.where.not(id: complaint.id).order(:id).pluck(:id, :updated_at, :supports_count)
    assert_equal 40, demo_complaints.count
  end

  test "reconciles a wrong supports_count only for demo complaints" do
    run_seeds
    demo = demo_complaints.first
    real = demo.complaint_supports.count
    demo.update_column(:supports_count, 99)

    run_seeds

    assert_equal real, demo.reload.supports_count
  end

  test "rejects a demo user that belongs to another community" do
    other_building = create_building(name: "Edificio Ajeno")
    create_user(building: other_building, email: "marcos.vidal@demo.example", role: :admin)

    error = assert_raises(RuntimeError) { run_seeds }

    assert_includes error.message, "marcos.vidal@demo.example"
    assert_equal 0, demo_buildings.count
    assert_equal 0, Complaint.count
  end

  test "rolls back everything when a later step fails" do
    calls = 0
    ComplaintSupport.define_singleton_method(:create!) do |*args, **kwargs|
      calls += 1
      raise "forced failure" if calls > 5

      super(*args, **kwargs)
    end

    begin
      error = assert_raises(RuntimeError) { run_seeds }
      assert_equal "forced failure", error.message
    ensure
      ComplaintSupport.singleton_class.send(:remove_method, :create!)
    end

    assert_equal 0, demo_buildings.count
    assert_equal 0, User.count
    assert_equal 0, Complaint.count
    assert_equal 0, ComplaintSupport.count
    assert_equal 0, StatusChange.count
  end

  test "creates no demo data outside development and test" do
    CategoryCatalog.call

    %w[production staging].each do |name|
      env = ActiveSupport::EnvironmentInquirer.new(name)

      assert_not DemoData.enabled?(env)
      DemoData.new(env: env).call
    end

    assert_equal 0, Building.count
    assert_equal 0, User.count
    assert_equal 0, Complaint.count
    assert DemoData.enabled?(ActiveSupport::EnvironmentInquirer.new("development"))
    assert DemoData.enabled?(ActiveSupport::EnvironmentInquirer.new("test"))
  end
end
