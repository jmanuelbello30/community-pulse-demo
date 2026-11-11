require "test_helper"

class CategoryTest < ActiveSupport::TestCase
  setup do
    @noise = create_category(name: "Noise", slug: "noise", keywords: [ "ruido", "música", "fiesta" ])
    @maintenance = create_category(name: "Maintenance", slug: "maintenance")
  end

  test "helper-built categories are valid" do
    assert @noise.valid?
    assert @maintenance.valid?
    assert_equal [ "ruido", "música", "fiesta" ], @noise.reload.keywords
    assert_equal [], @maintenance.reload.keywords
  end

  test "requires name and slug" do
    category = Category.new

    assert_not category.valid?
    assert_includes category.errors[:name], "can't be blank"
    assert_includes category.errors[:slug], "can't be blank"
  end

  test "has many complaints" do
    author = create_user(building: create_building)
    complaint = create_complaint(user: author, category: @noise)

    assert_includes @noise.complaints, complaint
    assert_empty @maintenance.complaints
  end

  test "cannot be destroyed while it has complaints" do
    author = create_user(building: create_building)
    create_complaint(user: author, category: @noise)

    assert_no_difference [ "Category.count", "Complaint.count" ] do
      assert_not @noise.destroy
    end
    assert @noise.errors.of_kind?(:base, :"restrict_dependent_destroy.has_many")
  end

  test "can be destroyed without complaints" do
    assert_difference -> { Category.count }, -1 do
      assert @maintenance.destroy
    end
  end

  test "strips the name" do
    category = Category.create!(name: "  Common areas  ", slug: "common-areas")

    assert_equal "Common areas", category.name
    assert_equal "Common areas", category.reload.name
  end

  test "whitespace-only name and slug are blank after normalization" do
    category = Category.new(name: "   ", slug: "   ")

    assert_equal "", category.name
    assert_equal "", category.slug
    assert_not category.valid?
    assert_includes category.errors[:name], "can't be blank"
    assert_includes category.errors[:slug], "can't be blank"
  end

  test "nil name and slug are not normalized and fail presence validation" do
    category = Category.new(name: nil, slug: nil)

    assert_nil category.name
    assert_nil category.slug
    assert_not category.valid?
  end

  test "normalizes slug with strip and downcase" do
    category = Category.create!(name: "Pets", slug: "  PETS-Zone ")

    assert_equal "pets-zone", category.slug
  end

  test "rejects slugs with an invalid format" do
    [ "has space", "under_score", "-leading", "trailing-", "double--dash", "ñandú" ].each do |slug|
      category = Category.new(name: "X", slug: slug)

      assert_not category.valid?, "#{slug.inspect} should be invalid"
      assert category.errors.of_kind?(:slug, :invalid), "#{slug.inspect} should fail the format check"
    end
  end

  test "accepts slugs with letters, digits and single dashes" do
    assert Category.new(name: "X", slug: "common-areas-2").valid?
  end

  test "slug must be unique after normalization" do
    category = Category.new(name: "Other noise", slug: " NOISE ")

    assert_not category.valid?
    assert_includes category.errors[:slug], "has already been taken"
  end

  test "keywords default to an empty array" do
    category = Category.create!(name: "Default", slug: "default")

    assert_equal [], category.reload.keywords
  end

  test "nil keywords become an empty array" do
    category = Category.create!(name: "Nil", slug: "nil-keywords", keywords: nil)

    assert_equal [], category.reload.keywords
  end

  test "normalizes keyword elements" do
    category = Category.create!(
      name: "Water",
      slug: "water",
      keywords: [ "  Fuga ", "AGUA", "agua", "", "   ", "fuga" ]
    )

    assert_equal %w[fuga agua], category.reload.keywords
  end

  test "persists keywords as a PostgreSQL text array" do
    category = Category.create!(name: "Parking", slug: "parking", keywords: [ "Garaje", "estacionamiento" ])

    column = Category.columns_hash["keywords"]
    assert column.array?
    assert_equal :text, column.type
    assert_equal %w[garaje estacionamiento], Category.find(category.id).keywords

    stored = Category.connection.select_value("SELECT keywords::text FROM categories WHERE id = #{category.id.to_i}")
    assert_equal "{garaje,estacionamiento}", stored
  end

  test "keywords round trip with commas and quotes" do
    category = Category.create!(name: "Odd", slug: "odd", keywords: [ "a,b", "say \"hi\"" ])

    assert_equal [ "a,b", "say \"hi\"" ], category.reload.keywords
  end

  test "database rejects NULL keywords" do
    assert_database_error(ActiveRecord::NotNullViolation) do
      Category.connection.execute("INSERT INTO categories (name, slug, keywords, created_at, updated_at) VALUES ('n', 'null-kw', NULL, now(), now())")
    end
  end

  test "database rejects a duplicate slug" do
    assert_database_error(ActiveRecord::RecordNotUnique) do
      Category.new(name: "Dup", slug: @noise.slug).save!(validate: false)
    end
  end

  test "database rejects a null name or slug" do
    assert_database_error(ActiveRecord::NotNullViolation) do
      Category.new(slug: "no-name").save!(validate: false)
    end
    assert_database_error(ActiveRecord::NotNullViolation) do
      Category.new(name: "No slug").save!(validate: false)
    end
  end
end
