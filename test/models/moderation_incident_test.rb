require "test_helper"

class ModerationIncidentTest < ActiveSupport::TestCase
  setup do
    @building = create_building(name: "Torres del Sol")
    @other_building = create_building(name: "Edificio Los Andes")
    @resident = create_user(building: @building)
    @outsider = create_user(building: @other_building)
  end

  def build_incident(**attrs)
    ModerationIncident.new({
      building: @building,
      user: @resident,
      context: "complaint_description"
    }.merge(attrs))
  end

  test "helper-built incident is valid" do
    assert create_moderation_incident(user: @resident).valid?
  end

  test "requires building, user and context" do
    incident = ModerationIncident.new(context: "  ")

    assert_not incident.valid?
    assert_includes incident.errors[:building], "must exist"
    assert_includes incident.errors[:user], "must exist"
    assert_includes incident.errors[:context], "can't be blank"
  end

  test "strips the context" do
    assert_equal "complaint_title", build_incident(context: "  complaint_title ").context
  end

  test "flagged_terms defaults to an empty array" do
    assert_equal [], ModerationIncident.new.flagged_terms
    assert_equal [], create_moderation_incident(user: @resident).reload.flagged_terms
  end

  test "nil flagged_terms becomes an empty array" do
    assert_equal [], create_moderation_incident(user: @resident, flagged_terms: nil).reload.flagged_terms
  end

  test "normalizes flagged_terms with strip, downcase, blank removal and uniq" do
    incident = create_moderation_incident(
      user: @resident, flagged_terms: [ "  Idiota ", "TONTO", "idiota", "", "   ", "tonto" ]
    )

    assert_equal %w[idiota tonto], incident.reload.flagged_terms
  end

  test "persists flagged_terms as a PostgreSQL string array" do
    column = ModerationIncident.columns_hash["flagged_terms"]
    incident = create_moderation_incident(user: @resident, flagged_terms: [ "uno", "dos" ])

    assert column.array?
    assert_equal :string, column.type
    stored = ModerationIncident.connection.select_value(
      "SELECT flagged_terms::text FROM moderation_incidents WHERE id = #{incident.id.to_i}"
    )
    assert_equal "{uno,dos}", stored
  end

  test "content is optional" do
    assert_nil create_moderation_incident(user: @resident).reload.content
    assert_equal "Rejected text", create_moderation_incident(user: @resident, content: "Rejected text").reload.content
  end

  test "is independent of published complaints" do
    assert_not_includes ModerationIncident.column_names, "complaint_id"
    assert_no_difference -> { Complaint.count } do
      create_moderation_incident(user: @resident)
    end
  end

  test "user must belong to the incident's community" do
    incident = build_incident(user: @outsider)

    assert_not incident.valid?
    assert incident.errors.of_kind?(:user, :different_community)
  end

  test "associations" do
    incident = create_moderation_incident(user: @resident)

    assert_equal @building, incident.building
    assert_includes @building.moderation_incidents, incident
    assert_includes @resident.moderation_incidents, incident
    assert_empty @outsider.moderation_incidents
  end

  test "database rejects NULL context and flagged_terms" do
    assert_database_error(ActiveRecord::NotNullViolation) do
      build_incident(context: nil).save!(validate: false)
    end
    assert_database_error(ActiveRecord::NotNullViolation) do
      ModerationIncident.connection.execute(<<~SQL)
        INSERT INTO moderation_incidents (building_id, user_id, context, flagged_terms, created_at, updated_at)
        VALUES (#{@building.id}, #{@resident.id}, 'ctx', NULL, now(), now())
      SQL
    end
  end

  test "database rejects missing building and user" do
    assert_database_error(ActiveRecord::InvalidForeignKey) do
      build_incident.tap { |incident| incident.building_id = 0 }.save!(validate: false)
    end
    assert_database_error(ActiveRecord::InvalidForeignKey) do
      build_incident.tap { |incident| incident.user_id = 0 }.save!(validate: false)
    end
  end
end
