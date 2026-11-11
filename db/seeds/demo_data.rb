require_relative "demo_complaints"

# Fictional demonstration data for development and test only.
#
# Idempotent: every record is looked up by a natural key (building name, user
# email, complaint title within the community) and only created when missing.
# Existing records and manual changes are kept. The status history and the
# supports of a demo complaint are created together with it, never afterwards.
# Only supports_count is reconciled, and only when it differs from the real
# number of supports. Everything runs in one transaction.
#
# The automatic first support and the counter belong to a later increment;
# here they are written explicitly so the demo data is consistent.
class DemoData
  # Fictional, local-only password shared by every demo user.
  PASSWORD = "demo-pulse-2026"

  # Order in which a demo complaint moves until its initial demo status.
  STATUS_PATH = %i[new in_review in_progress resolved].freeze

  BUILDINGS = {
    torres: "Condominio Torres del Sol (demo)",
    vista: "Condominio Vista Verde (demo)"
  }.freeze

  USERS = [
    { building: :torres, role: :admin, name: "Marcos Vidal", email: "marcos.vidal@demo.example", unit: nil },
    { building: :torres, role: :resident, name: "Ana Morales", email: "ana.morales@demo.example", unit: "101" },
    { building: :torres, role: :resident, name: "Bruno Salazar", email: "bruno.salazar@demo.example", unit: "102" },
    { building: :torres, role: :resident, name: "Camila Rojas", email: "camila.rojas@demo.example", unit: "201" },
    { building: :torres, role: :resident, name: "Diego Fuentes", email: "diego.fuentes@demo.example", unit: "202" },
    { building: :torres, role: :resident, name: "Elena Paredes", email: "elena.paredes@demo.example", unit: "301" },
    { building: :vista, role: :admin, name: "Lucía Herrera", email: "lucia.herrera@demo.example", unit: nil },
    { building: :vista, role: :resident, name: "Fabián Soto", email: "fabian.soto@demo.example", unit: "A-11" },
    { building: :vista, role: :resident, name: "Gabriela Núñez", email: "gabriela.nunez@demo.example", unit: "A-12" },
    { building: :vista, role: :resident, name: "Héctor Lagos", email: "hector.lagos@demo.example", unit: "B-21" },
    { building: :vista, role: :resident, name: "Irene Campos", email: "irene.campos@demo.example", unit: "B-22" }
  ].freeze

  # Demo data only exists in development and test.
  def self.enabled?(env = Rails.env)
    env.development? || env.test?
  end

  def initialize(env: Rails.env, now: Time.current)
    @env = env
    @now = now
  end

  def call
    return unless self.class.enabled?(@env)

    ActiveRecord::Base.transaction do
      buildings = ensure_buildings
      users = ensure_users(buildings)

      COMPLAINTS.each do |building_key, rows|
        building = buildings.fetch(building_key)
        members = users.select { |user| user.building_id == building.id }
        admin = members.find(&:admin?)
        residents = members.select(&:resident?)

        rows.each_with_index { |row, index| ensure_complaint(building, admin, residents, row, index) }
      end
    end
  end

  private

  def ensure_buildings
    BUILDINGS.transform_values { |name| Building.find_or_create_by!(name: name) }
  end

  def ensure_users(buildings)
    USERS.map do |attrs|
      building = buildings.fetch(attrs[:building])
      user = User.find_by(email: attrs[:email]) || User.create!(
        building: building, name: attrs[:name], email: attrs[:email],
        unit: attrs[:unit], role: attrs[:role], password: PASSWORD
      )
      raise "Demo user #{attrs[:email]} belongs to another community" unless user.building_id == building.id

      user
    end
  end

  def ensure_complaint(building, admin, residents, row, index)
    complaint = Complaint.find_by(building: building, user_id: residents.map(&:id), title: row.fetch(:title))
    complaint ||= create_complaint(building, admin, residents, row, index)
    sync_supports_count(complaint)
  end

  # Creates the complaint with its supports and status history. All dates are
  # relative to the first run and spread between the creation date and now.
  def create_complaint(building, admin, residents, row, index)
    author = residents[index % residents.size]
    status = row.fetch(:status)
    age = row.fetch(:age).days.to_i
    created_at = @now - age

    steps = STATUS_PATH.take(STATUS_PATH.index(status) + 1)
    step_length = age / steps.size
    changes = steps.each_cons(2).with_index(1).map { |(from, to), position| [ from, to, created_at + (step_length * position) ] }
    last_event_at = changes.empty? ? created_at : changes.last.last

    supporters = supporters_for(author, residents, row.fetch(:supports))
    hidden_reason = row[:hidden]

    complaint = Complaint.create!(
      building: building, user: author, category: Category.find_by!(slug: row.fetch(:category)),
      title: row.fetch(:title), description: row.fetch(:description),
      anonymous: row.fetch(:anonymous, false), status: status, supports_count: supporters.size,
      resolved_at: (last_event_at if status == :resolved),
      hidden_at: (created_at + (age / 2) if hidden_reason), hidden_by: (admin if hidden_reason), hidden_reason: hidden_reason,
      created_at: created_at, updated_at: last_event_at
    )

    changes.each do |from, to, at|
      StatusChange.create!(complaint: complaint, changed_by: admin, from_status: from, to_status: to, created_at: at, updated_at: at)
    end

    support_length = age / (supporters.size + 1)
    supporters.each_with_index do |user, position|
      at = created_at + (support_length * position)
      ComplaintSupport.create!(complaint: complaint, user: user, created_at: at, updated_at: at)
    end

    complaint
  end

  # The author first, then the following residents of the same community.
  def supporters_for(author, residents, count)
    raise ArgumentError, "A complaint cannot have #{count} supporters among #{residents.size} residents" if count > residents.size

    residents.rotate(residents.index(author)).first(count)
  end

  # Saves only when the stored counter differs from the real number of supports.
  def sync_supports_count(complaint)
    actual = complaint.complaint_supports.count
    complaint.update!(supports_count: actual) unless complaint.supports_count == actual
  end
end
