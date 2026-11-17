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
    assert_not_nil complaint.search_vector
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

  test "hidden fields must be present together or absent together" do
    now = Time.current
    partial = [
      { hidden_at: now }, { hidden_by: @admin }, { hidden_reason: "Spam" },
      { hidden_at: now, hidden_by: @admin }, { hidden_at: now, hidden_reason: "Spam" }, { hidden_by: @admin, hidden_reason: "Spam" },
      { hidden_at: now, hidden_by: @admin, hidden_reason: "  " }
    ]

    partial.each do |attrs|
      complaint = build_complaint(**attrs)

      assert_not complaint.valid?, "#{attrs.keys} should be rejected"
      assert complaint.errors.of_kind?(:hidden_at, :blank) || complaint.errors.of_kind?(:hidden_by, :blank) ||
             complaint.errors.of_kind?(:hidden_reason, :blank)
    end
    assert build_complaint.valid?
    assert build_complaint(hidden_at: now, hidden_by: @admin, hidden_reason: "Spam").valid?
  end

  test "hidden_reason is stripped and limited to 500 characters" do
    complaint = build_complaint(hidden_at: Time.current, hidden_by: @admin, hidden_reason: "  Spam  ")
    assert complaint.valid?
    assert_equal "Spam", complaint.hidden_reason

    assert build_complaint(hidden_at: Time.current, hidden_by: @admin, hidden_reason: "a" * 500).valid?
    too_long = build_complaint(hidden_at: Time.current, hidden_by: @admin, hidden_reason: "a" * 501)
    assert_not too_long.valid?
    assert too_long.errors.of_kind?(:hidden_reason, :too_long)
  end

  test "the same category can be used by two communities" do
    assert create_complaint(user: @resident, category: @category).valid?
    assert create_complaint(user: @outsider, category: @category).valid?
  end

  test "associations" do
    complaint = create_complaint(user: @resident, category: @category, hidden_by: @admin, hidden_at: Time.current, hidden_reason: "Spam")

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

  test "search_vector is a generated tsvector with a GIN index" do
    column = Complaint.columns_hash["search_vector"]
    index = Complaint.connection.indexes(:complaints).find { |candidate| candidate.columns == [ "search_vector" ] }

    assert_equal :tsvector, column.type
    assert_predicate column, :virtual?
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

  # --- length limits -------------------------------------------------------

  test "title accepts exactly 150 characters and rejects 151" do
    assert build_complaint(title: "a" * 150).valid?

    complaint = build_complaint(title: "a" * 151)
    assert_not complaint.valid?
    assert_equal [ :too_long ], complaint.errors.details[:title].map { |error| error[:error] }
  end

  test "description accepts exactly 2000 characters and rejects 2001" do
    assert build_complaint(description: "a" * 2000).valid?

    complaint = build_complaint(description: "a" * 2001)
    assert_not complaint.valid?
    assert_equal [ :too_long ], complaint.errors.details[:description].map { |error| error[:error] }
  end

  # --- scopes ----------------------------------------------------------------

  test "visible and visible_in exclude hidden complaints and other communities" do
    visible = create_complaint(user: @resident, category: @category)
    hidden = create_complaint(user: @resident, category: @category,
                              hidden_at: Time.current, hidden_by: @admin, hidden_reason: "Duplicate")
    foreign = create_complaint(user: @outsider, category: @category)

    assert_includes Complaint.visible, visible
    assert_includes Complaint.visible, foreign
    assert_not_includes Complaint.visible, hidden
    assert_equal [ visible ], Complaint.visible_in(@building.id).to_a
    assert_equal [ foreign ], Complaint.visible_in(@other_building.id).to_a
  end

  test "newest_first orders by created_at then id, both descending" do
    same_time = Time.zone.local(2026, 3, 1, 9, 0, 0)
    first = create_complaint(user: @resident, category: @category, created_at: same_time)
    second = create_complaint(user: @resident, category: @category, created_at: same_time)
    newer = create_complaint(user: @resident, category: @category, created_at: same_time + 1.minute)

    assert_equal [ newer, second, first ], Complaint.newest_first.to_a
  end

  # --- open_for! -------------------------------------------------------------

  test "open_for! creates the complaint and the author's first support" do
    complaint = Complaint.open_for!(author: @resident, category: @category, title: "Leak", description: "Water in the lobby")

    assert complaint.persisted?
    assert_equal @building.id, complaint.building_id
    assert_equal @resident, complaint.user
    assert complaint.status_new?
    assert_equal false, complaint.anonymous
    assert_equal 1, complaint.supports_count
    assert_equal [ @resident.id ], complaint.complaint_supports.pluck(:user_id)
  end

  test "open_for! stores anonymous complaints with their real author" do
    complaint = Complaint.open_for!(author: @resident, category: @category, title: "Leak", description: "Water", anonymous: true)

    assert complaint.reload.anonymous
    assert_equal @resident.id, complaint.user_id
  end

  test "open_for! writes nothing when the complaint is invalid" do
    assert_no_difference [ "Complaint.count", "ComplaintSupport.count" ] do
      assert_raises(ActiveRecord::RecordInvalid) do
        Complaint.open_for!(author: @resident, category: @category, title: "", description: "Water")
      end
    end
  end

  test "open_for! rolls back the complaint when the support cannot be written" do
    fail_next_support_write do
      assert_no_difference [ "Complaint.count", "ComplaintSupport.count" ] do
        assert_raises(RuntimeError) do
          Complaint.open_for!(author: @resident, category: @category, title: "Leak", description: "Water")
        end
      end
    end
  end

  test "open_for! rolls back the complaint and the support when the counter update fails" do
    Complaint.define_singleton_method(:update_counters) { |*| raise "forced counter failure" }

    begin
      assert_no_difference [ "Complaint.count", "ComplaintSupport.count" ] do
        assert_raises(RuntimeError) do
          Complaint.open_for!(author: @resident, category: @category, title: "Leak", description: "Water")
        end
      end
    ensure
      Complaint.singleton_class.send(:remove_method, :update_counters)
    end
  end

  test "open_for! only accepts residents" do
    assert_no_difference [ "Complaint.count", "ComplaintSupport.count" ] do
      assert_raises(Complaint::ResidentRequiredError) do
        Complaint.open_for!(author: @admin, category: @category, title: "Leak", description: "Water")
      end
      assert_raises(Complaint::ResidentRequiredError) do
        Complaint.open_for!(author: nil, category: @category, title: "Leak", description: "Water")
      end
    end
  end

  # --- support! --------------------------------------------------------------

  test "support! adds one support and increments the counter" do
    complaint = Complaint.open_for!(author: @resident, category: @category, title: "Leak", description: "Water")
    neighbor = create_user(building: @building)

    result = Complaint.support!(complaint_id: complaint.id, by: neighbor)

    assert_equal 2, result.supports_count
    assert_equal 2, ComplaintSupport.where(complaint_id: complaint.id).count
    assert_equal 2, complaint.reload.supports_count
  end

  test "support! is idempotent, also for the author" do
    complaint = Complaint.open_for!(author: @resident, category: @category, title: "Leak", description: "Water")
    neighbor = create_user(building: @building)

    assert_no_difference "ComplaintSupport.count" do
      2.times { Complaint.support!(complaint_id: complaint.id, by: @resident) }
    end
    assert_difference "ComplaintSupport.count", 1 do
      Complaint.support!(complaint_id: complaint.id, by: neighbor)
    end
    assert_no_difference "ComplaintSupport.count" do
      Complaint.support!(complaint_id: complaint.id, by: neighbor)
    end
    assert_equal 2, complaint.reload.supports_count
  end

  test "support! reports hidden, foreign, unknown and non-integer ids as not found" do
    complaint = Complaint.open_for!(author: @resident, category: @category, title: "Leak", description: "Water")
    hidden = Complaint.open_for!(author: @resident, category: @category, title: "Hidden", description: "Water")
    hidden.update!(hidden_at: Time.current, hidden_by: @admin, hidden_reason: "Duplicate")
    neighbor = create_user(building: @building)

    assert_raises(ActiveRecord::RecordNotFound) { Complaint.support!(complaint_id: hidden.id, by: neighbor) }
    assert_raises(ActiveRecord::RecordNotFound) { Complaint.support!(complaint_id: complaint.id, by: @outsider) }
    assert_raises(ActiveRecord::RecordNotFound) { Complaint.support!(complaint_id: 0, by: neighbor) }
    assert_raises(ActiveRecord::RecordNotFound) { Complaint.support!(complaint_id: complaint.id.to_s, by: neighbor) }
    assert_equal 1, complaint.reload.supports_count
    assert_equal 1, hidden.reload.supports_count
  end

  test "support! only accepts residents" do
    complaint = Complaint.open_for!(author: @resident, category: @category, title: "Leak", description: "Water")

    assert_raises(Complaint::ResidentRequiredError) { Complaint.support!(complaint_id: complaint.id, by: @admin) }
    assert_equal 1, complaint.reload.supports_count
  end

  test "support! leaves the counter untouched when the support cannot be written" do
    complaint = Complaint.open_for!(author: @resident, category: @category, title: "Leak", description: "Water")
    neighbor = create_user(building: @building)

    fail_next_support_write do
      assert_raises(RuntimeError) { Complaint.support!(complaint_id: complaint.id, by: neighbor) }
    end

    assert_equal 1, complaint.reload.supports_count
    assert_equal 1, ComplaintSupport.where(complaint_id: complaint.id).count
  end

  test "add_support_from! is private so every write goes through the public methods" do
    complaint = create_complaint(user: @resident, category: @category)

    assert_not Complaint.respond_to?(:add_support_from!)
    assert_raises(NoMethodError) { Complaint.add_support_from!(complaint, @resident) }
  end

  private

  # Makes ComplaintSupport.create! raise, restoring it afterwards.
  def fail_next_support_write
    ComplaintSupport.define_singleton_method(:create!) { |*, **| raise "forced support failure" }
    yield
  ensure
    ComplaintSupport.singleton_class.send(:remove_method, :create!)
  end
end
