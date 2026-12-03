require_relative "category_catalog"
require_relative "demo_data"

class HostedDemo
  class Error < StandardError; end

  DATABASE_NAME = /\Acommunity_pulse_demo_[a-z0-9][a-z0-9_]*\z/
  LOCK_KEY = 8_316_074_001
  BUILDING_NAME = DemoData::BUILDINGS.fetch(:torres)
  MEMBERS = DemoData::USERS.select { |attrs| attrs.fetch(:building) == :torres }.freeze
  PASSWORD_VARS = {
    "ana.morales@demo.example" => "DEMO_RESIDENT_PASSWORD",
    "marcos.vidal@demo.example" => "DEMO_ADMIN_PASSWORD"
  }.freeze
  AUTHOR_EMAIL = "bruno.salazar@demo.example"
  ELEVATOR_TITLE = "Ruido persistente y descalce en ascensor torre B"
  EXAMPLES = {
    ELEVATOR_TITLE => %w[camila.rojas@demo.example diego.fuentes@demo.example elena.paredes@demo.example],
    "Agua turbia por la mañana" => %w[camila.rojas@demo.example],
    "Sensor de movimiento del lobby no funciona" => []
  }.freeze

  def initialize(env: ENV)
    @env = env
  end

  def call
    expected = @env["DEMO_DATABASE_NAME"]
    unless DATABASE_NAME.match?(expected) && expected.bytesize <= 63
      raise Error, "DEMO_DATABASE_NAME must be the exact dedicated database name, starting with community_pulse_demo_."
    end
    passwords = operator_passwords

    ApplicationRecord.transaction(requires_new: true) do
      connection = ApplicationRecord.lease_connection
      unless connection.adapter_name == "PostgreSQL" && database_name(connection) == expected
        raise Error, "The connected PostgreSQL database does not match DEMO_DATABASE_NAME."
      end

      # Serialize invocations even across processes; release the lock on commit or rollback.
      connection.execute("SELECT pg_advisory_xact_lock(#{LOCK_KEY})")
      users = prepare_community(passwords)
      CategoryCatalog.call
      now = ReportPeriod.zone.now
      period = ReportPeriod.new(from: now.to_date.beginning_of_month, to: now.to_date)

      author = users.fetch(AUTHOR_EMAIL)
      EXAMPLES.each_with_index.filter_map do |(title, emails), index|
        supporters = users.values_at(*emails)
        created_at = [ now - index.days, period.starts_at ].max
        prepare_example(author, title, supporters, created_at: created_at, period: period)
      end
    end
  end

  private

  def database_name(connection)
    connection.select_value("SELECT current_database()")
  end

  def operator_passwords
    passwords = PASSWORD_VARS.transform_values do |variable|
      password = @env[variable]
      unless password.present? && password.length >= User::MIN_PASSWORD_LENGTH && password.bytesize <= 72
        raise Error, "#{variable} must be set (at least #{User::MIN_PASSWORD_LENGTH} characters and at most 72 bytes)."
      end
      password
    end
    raise Error, "DEMO_RESIDENT_PASSWORD and DEMO_ADMIN_PASSWORD must be different." unless passwords.values.uniq.size == passwords.size

    passwords
  end

  def prepare_community(passwords)
    buildings = Building.limit(2).to_a
    if buildings.empty? && !User.exists?
      building = Building.create!(name: BUILDING_NAME)
      users = MEMBERS.to_h do |attrs|
        email = attrs.fetch(:email)
        password = passwords.fetch(email) { SecureRandom.hex(32) }
        user = with_private_credentials { User.create!(**attrs.except(:building), building: building, password: password) }
        [ email, user ]
      end
    else
      building = buildings.first
      users = User.limit(MEMBERS.size + 1).index_by(&:email)
      unless buildings.one? && building.name == BUILDING_NAME && users.size == MEMBERS.size && MEMBERS.all? { |attrs| matching_member?(users[attrs.fetch(:email)], attrs, building) }
        raise Error, "Refusing to prepare a database with an existing community other than the expected demo roster."
      end
      passwords.each do |email, password|
        next if with_private_credentials { users.fetch(email).authenticate(password) }

        raise Error, "#{PASSWORD_VARS.fetch(email)} does not match the existing demo login; demo:prepare does not rotate passwords."
      end
    end
    users
  end

  def matching_member?(user, attrs, building)
    user && user.building_id == building.id && user.role == attrs.fetch(:role).to_s &&
      user.name == attrs.fetch(:name) && user.unit == attrs.fetch(:unit)
  end

  def with_private_credentials(&block)
    User.without_sql_logging(&block)
  rescue StandardError
    # A persistence error can echo an INSERT and its digest, even with SQL debug logging off.
    raise Error, "Could not create or verify demo credentials.", cause: nil
  end

  def prepare_example(author, title, supporters, created_at:, period:)
    matches = Complaint.where(building_id: author.building_id, title: title).limit(2).to_a
    if matches.empty?
      row = if title == ELEVATOR_TITLE
        { category: "ascensores", description: "El ascensor de torre B hace ruido y la cabina se detiene desnivelada respecto del piso." }
      else
        DemoData::COMPLAINTS.fetch(:torres).find { |example| example.fetch(:title) == title }
      end
      complaint = Complaint.create!(building_id: author.building_id, user: author, title: title,
        category: Category.find_by!(slug: row.fetch(:category)), description: row.fetch(:description),
        created_at: created_at, updated_at: created_at)
      supporters.each { |user| Complaint.support!(complaint_id: complaint.id, by: user) }
      return
    end

    complaint = matches.first
    unless matches.one? && complaint.user_id == author.id
      raise Error, "Conflicting demo complaint: #{title}. No changes were saved."
    end

    reasons = []
    reasons << "outside the current Santiago report month (created #{complaint.created_at.in_time_zone(ReportPeriod.zone).to_date})" unless period.range.cover?(complaint.created_at)
    reasons << "hidden" if complaint.hidden_at?
    reasons << "status is #{complaint.status}" unless complaint.status_new?
    actual = complaint.complaint_supports.pluck(:user_id)
    if actual.sort != supporters.map(&:id).sort || complaint.supports_count != actual.size
      reasons << "support differs (#{actual.size} actual, #{complaint.supports_count} stored, #{supporters.size} expected)"
    end
    "Stale demo complaint: #{title} (#{reasons.join('; ')})." if reasons.any?
  end
end
