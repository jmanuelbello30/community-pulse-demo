require "test_helper"

class ComplaintSearchVectorTest < ActiveSupport::TestCase
  setup do
    @building = create_building
    @resident = create_user(building: @building)
    @category = create_category
  end

  def vector_of(complaint)
    Complaint.connection.select_value(Complaint.sanitize_sql_array([ "SELECT search_vector::text FROM complaints WHERE id = ?", complaint.id ]))
  end

  def insert_row(**attrs)
    now = Time.current
    Complaint.insert_all!([ {
      building_id: @building.id, user_id: @resident.id, category_id: @category.id,
      title: "Titulo", description: "Descripcion", created_at: now, updated_at: now
    }.merge(attrs) ], returning: %w[id]).rows.first.first
  end

  test "is populated when a complaint is created, with title weight A and description weight B" do
    complaint = create_complaint(user: @resident, category: @category, title: "Fuga de agua", description: "En el estacionamiento")

    assert_equal "'agu':3A 'estacion':6B 'fug':1A", vector_of(complaint)
    assert_not_nil complaint.reload.search_vector
  end

  test "changes when the title or the description change" do
    complaint = create_complaint(user: @resident, category: @category, title: "Fuga de agua", description: "En el sótano")

    complaint.update!(title: "Gotera en el pasillo")
    assert_match(/'goter':1A/, vector_of(complaint))
    assert_no_match(/fug/, vector_of(complaint))

    complaint.update!(description: "Música alta")
    assert_match(/'music':\d+B/, vector_of(complaint))
    assert_no_match(/sotan/, vector_of(complaint))
  end

  test "stays consistent with writes that skip Rails callbacks" do
    complaint = create_complaint(user: @resident, category: @category, title: "Fuga de agua", description: "Detalle")
    before = complaint.reload.updated_at

    complaint.update_columns(title: "Apagón general")
    assert_match(/'apagon':1A/, vector_of(complaint))
    assert_equal before, complaint.reload.updated_at, "update_columns does not touch updated_at and neither does the vector"

    Complaint.where(id: complaint.id).update_all(description: "Ladridos constantes")
    assert_match(/'ladr':\d+B/, vector_of(complaint))

    inserted = insert_row(title: "Piscina verde", description: "Sin filtro")
    assert_equal "'filtr':4B 'piscin':1A 'verd':2A", Complaint.connection.select_value("SELECT search_vector::text FROM complaints WHERE id = #{inserted}")

    Complaint.connection.execute("UPDATE complaints SET title = 'Robo de bicicleta' WHERE id = #{inserted}")
    assert_match(/'rob':1A/, Complaint.connection.select_value("SELECT search_vector::text FROM complaints WHERE id = #{inserted}"))
  end

  test "does not depend on the session text search configuration" do
    Complaint.transaction do
      Complaint.connection.execute("SET LOCAL default_text_search_config = 'pg_catalog.english'")
      complaint = create_complaint(user: @resident, category: @category, title: "Fuga de agua", description: "Detalle")

      assert_match(/'agu':3A/, vector_of(complaint), "spanish stemming is applied even with an english default")
    end
  end

  test "an unrelated update does not change the vector" do
    complaint = create_complaint(user: @resident, category: @category, title: "Fuga de agua", description: "Detalle")
    before = vector_of(complaint)

    complaint.update!(status: :resolved, resolved_at: Time.current)

    assert_equal before, vector_of(complaint)
  end

  test "the vector cannot be written by the application" do
    complaint = create_complaint(user: @resident, category: @category)

    assert_raises(ActiveRecord::StatementInvalid) do
      Complaint.connection.execute("UPDATE complaints SET search_vector = to_tsvector('spanish', 'x') WHERE id = #{complaint.id}")
    end
  end

  test "demo seeds produce vectors and repeating them keeps vectors and timestamps" do
    [ StatusChange, ComplaintSupport, Complaint, AuthToken, ModerationIncident, UserSanction, UsageEvent, User, Building, Category ].each(&:delete_all)

    Rails.application.load_seed
    state = -> { Complaint.order(:id).pluck(:id, :title, :updated_at, :created_at, Arel.sql("search_vector::text")) }
    first = state.call

    assert_equal 40, first.size
    assert first.all? { |row| row.last.present? }, "every seeded complaint has a vector"

    Rails.application.load_seed
    assert_equal first, state.call
  end
end
