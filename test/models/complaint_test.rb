require "test_helper"

class ComplaintTest < ActiveSupport::TestCase
  setup do
    @building = create_building(name: "Torres del Sol")
    @other_building = create_building(name: "Edificio Los Andes")
    @resident = create_user(building: @building)
    @admin = create_user(building: @building, role: :admin)
    @outsider = create_user(building: @other_building)
    @category = create_category(name: "Maintenance", slug: "maintenance")
  end

  def build_complaint(**attrs)
    Complaint.new({
      building: @building,
      user: @resident,
      category: @category,
      title: "Broken elevator",
      description: "The elevator has been out of service for two days."
    }.merge(attrs))
  end

  test "helper-built complaint is valid" do
    assert create_complaint(user: @resident, category: @category).valid?
  end

  test "defaults" do
    complaint = create_complaint(user: @resident, category: @category).reload

    assert_equal false, complaint.anonymous
    assert complaint.status_new?
    assert_equal 0, complaint.supports_count
    assert_nil complaint.resolved_at
    assert_nil complaint.hidden_at
    assert_nil complaint.hidden_by
    assert_nil complaint.hidden_reason
    assert_nil complaint.search_vector
  end

  test "requires title and description" do
    complaint = build_complaint(title: "   ", description: "")

    assert_not complaint.valid?
    assert_includes complaint.errors[:title], "can't be blank"
    assert_includes complaint.errors[:description], "can't be blank"
  end

  test "strips title and description" do
    complaint = build_complaint(title: "  Leak  ", description: "  Water in the garage  ")

    assert_equal "Leak", complaint.title
    assert_equal "Water in the garage", complaint.description
  end

  test "requires building, user and category" do
    complaint = Complaint.new(title: "T", description: "D")

    assert_not complaint.valid?
    assert_includes complaint.errors[:building], "must exist"
    assert_includes complaint.errors[:user], "must exist"
    assert_includes complaint.errors[:category], "must exist"
  end

  test "status values are explicit" do
    assert_equal({ "new" => 0, "in_review" => 1, "in_progress" => 2, "resolved" => 3 }, Complaint.statuses)
  end

  test "status enum uses a prefix" do
    complaint = create_complaint(user: @resident, category: @category)

    assert complaint.status_new?
    complaint.status_in_progress!

    assert complaint.status_in_progress?
    assert_equal 2, Complaint.connection.select_value("SELECT status FROM complaints WHERE id = #{complaint.id.to_i}")
    assert_includes Complaint.status_in_progress, complaint
    assert_not_includes Complaint.status_new, complaint
  end

  test "rejects an invalid status" do
    complaint = build_complaint(status: "archived")

    assert_not complaint.valid?
    assert complaint.errors.of_kind?(:status, :inclusion)
  end

  test "rejects a negative supports_count" do
    complaint = build_complaint(supports_count: -1)

    assert_not complaint.valid?
    assert complaint.errors.of_kind?(:supports_count, :greater_than_or_equal_to)
  end

  test "anonymous can be set and persisted" do
    complaint = create_complaint(user: @resident, category: @category, anonymous: true)

    assert_equal true, complaint.reload.anonymous
    assert_equal @resident, complaint.user
  end

  test "hidden fields are optional and can be set" do
    complaint = create_complaint(
      user: @resident, category: @category, hidden_at: Time.current, hidden_by: @admin, hidden_reason: "Spam"
    )

    assert_equal @admin, complaint.reload.hidden_by
    assert_equal "Spam", complaint.hidden_reason
  end

  test "author must belong to the complaint's community" do
    complaint = build_complaint(user: @outsider)

    assert_not complaint.valid?
    assert complaint.errors.of_kind?(:user, :different_community)
  end

  test "hidden_by must belong to the complaint's community" do
    complaint = build_complaint(hidden_by: @outsider)

    assert_not complaint.valid?
    assert complaint.errors.of_kind?(:hidden_by, :different_community)
  end

  test "the same category can be used by two communities" do
    assert create_complaint(user: @resident, category: @category).valid?
    assert create_complaint(user: @outsider, category: @category).valid?
  end

  test "associations" do
    complaint = create_complaint(user: @resident, category: @category, hidden_by: @admin, hidden_at: Time.current)

    assert_equal @building, complaint.building
    assert_includes @building.complaints, complaint
    assert_includes @resident.complaints, complaint
    assert_includes @category.complaints, complaint
    assert_includes @admin.hidden_complaints, complaint
    assert_empty @outsider.complaints
  end

  test "cannot be destroyed while it has supports" do
    complaint = create_complaint(user: @resident, category: @category)
    create_complaint_support(complaint: complaint, user: @admin)

    assert_no_difference [ "Complaint.count", "ComplaintSupport.count" ] do
      assert_not complaint.destroy
    end
    assert complaint.errors.of_kind?(:base, :"restrict_dependent_destroy.has_many")
  end

  test "cannot be destroyed while it has status changes" do
    complaint = create_complaint(user: @resident, category: @category)
    create_status_change(complaint: complaint, changed_by: @admin)

    assert_no_difference [ "Complaint.count", "StatusChange.count" ] do
      assert_not complaint.destroy
    end
    assert complaint.errors.of_kind?(:base, :"restrict_dependent_destroy.has_many")
  end

  test "can be destroyed without history" do
    complaint = create_complaint(user: @resident, category: @category)

    assert_difference -> { Complaint.count }, -1 do
      assert complaint.destroy
    end
  end

  test "search_vector is a nullable tsvector with a GIN index" do
    column = Complaint.columns_hash["search_vector"]
    index = Complaint.connection.indexes(:complaints).find { |candidate| candidate.columns == [ "search_vector" ] }

    assert_equal :tsvector, column.type
    assert column.null
    assert_not_nil index
    assert_equal :gin, index.using
  end

  test "has the agreed composite indexes and no standalone building index" do
    connection = Complaint.connection

    assert connection.index_exists?(:complaints, [ :building_id, :category_id ])
    assert connection.index_exists?(:complaints, [ :building_id, :status ])
    assert connection.index_exists?(:complaints, [ :building_id, :created_at ])
    assert_not connection.index_exists?(:complaints, :building_id)
  end

  test "database rejects NULL title, description, anonymous, status and supports_count" do
    %i[title description anonymous status supports_count].each do |column|
      assert_database_error(ActiveRecord::NotNullViolation) do
        complaint = build_complaint
        complaint.write_attribute(column, nil)
        complaint.save!(validate: false)
      end
    end
  end

  test "database rejects an out-of-range status" do
    complaint = create_complaint(user: @resident, category: @category)

    assert_database_error(ActiveRecord::CheckViolation) do
      Complaint.connection.execute("UPDATE complaints SET status = 9 WHERE id = #{complaint.id}")
    end
    assert complaint.reload.status_new?
  end

  test "database rejects a negative supports_count" do
    complaint = create_complaint(user: @resident, category: @category)

    assert_database_error(ActiveRecord::CheckViolation) do
      Complaint.connection.execute("UPDATE complaints SET supports_count = -1 WHERE id = #{complaint.id}")
    end
    assert_equal 0, complaint.reload.supports_count
  end

  test "database rejects missing building, user, category and hidden_by" do
    { building_id: 0, user_id: 0, category_id: 0, hidden_by_id: 0 }.each do |column, value|
      assert_database_error(ActiveRecord::InvalidForeignKey) do
        build_complaint.tap { |complaint| complaint[column] = value }.save!(validate: false)
      end
    end
  end
end
