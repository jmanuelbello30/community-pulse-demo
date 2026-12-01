require "test_helper"

class ComplaintSupportTest < ActiveSupport::TestCase
  setup do
    @building = create_building(name: "Torres del Sol")
    @other_building = create_building(name: "Edificio Los Andes")
    @author = create_user(building: @building)
    @neighbor = create_user(building: @building)
    @outsider = create_user(building: @other_building)
    @complaint = create_complaint(user: @author)
  end

  test "helper-built support is valid" do
    assert create_complaint_support(complaint: @complaint, user: @neighbor).valid?
  end

  test "requires complaint and user" do
    support = ComplaintSupport.new

    assert_not support.valid?
    assert_includes support.errors[:complaint], "must exist"
    assert_includes support.errors[:user], "must exist"
  end

  test "a user can support a complaint only once" do
    create_complaint_support(complaint: @complaint, user: @neighbor)
    duplicate = ComplaintSupport.new(complaint: @complaint, user: @neighbor)

    assert_not duplicate.valid?
    assert_includes duplicate.errors[:user_id], "has already been taken"
  end

  test "the author cannot support their complaint" do
    support = ComplaintSupport.new(complaint_id: @complaint.id, user_id: @author.id)
    assert_no_difference "ComplaintSupport.count" do
      assert_not support.save
    end
    assert support.errors.of_kind?(:user, :own_complaint)
  end

  test "the same user can support different complaints" do
    other_complaint = create_complaint(user: @author)

    assert create_complaint_support(complaint: @complaint, user: @neighbor).valid?
    assert create_complaint_support(complaint: other_complaint, user: @neighbor).valid?
  end

  test "different users can support the same complaint" do
    assert create_complaint_support(complaint: @complaint, user: @neighbor).valid?
    assert create_complaint_support(complaint: @complaint, user: create_user(building: @building)).valid?
  end

  test "supporter must belong to the complaint's community" do
    support = ComplaintSupport.new(complaint: @complaint, user: @outsider)

    assert_not support.valid?
    assert support.errors.of_kind?(:user, :different_community)
  end

  test "an outsider can support a complaint of their own community" do
    own_community_complaint = create_complaint(user: create_user(building: @other_building))

    assert create_complaint_support(complaint: own_community_complaint, user: @outsider).valid?
  end

  test "rejected support is not persisted" do
    assert_no_difference -> { ComplaintSupport.count } do
      assert_not ComplaintSupport.new(complaint: @complaint, user: @outsider).save
    end
  end

  test "associations" do
    support = create_complaint_support(complaint: @complaint, user: @neighbor)

    assert_equal @complaint, support.complaint
    assert_includes @complaint.complaint_supports, support
    assert_includes @neighbor.complaint_supports, support
  end

  test "has a unique index on complaint and user" do
    assert Complaint.connection.index_exists?(:complaint_supports, [ :complaint_id, :user_id ], unique: true)
  end

  test "database rejects a duplicate support" do
    create_complaint_support(complaint: @complaint, user: @neighbor)

    assert_database_error(ActiveRecord::RecordNotUnique) do
      ComplaintSupport.new(complaint: @complaint, user: @neighbor).save!(validate: false)
    end
  end

  test "database rejects NULL complaint and user" do
    assert_database_error(ActiveRecord::NotNullViolation) do
      ComplaintSupport.new(user: @neighbor).save!(validate: false)
    end
    assert_database_error(ActiveRecord::NotNullViolation) do
      ComplaintSupport.new(complaint: @complaint).save!(validate: false)
    end
  end

  test "database rejects missing complaint and user" do
    assert_database_error(ActiveRecord::InvalidForeignKey) do
      ComplaintSupport.new(complaint_id: 0, user: @neighbor).save!(validate: false)
    end
    assert_database_error(ActiveRecord::InvalidForeignKey) do
      ComplaintSupport.new(complaint: @complaint, user_id: 0).save!(validate: false)
    end
  end
end
