require "test_helper"
require "tmpdir"

class LanguageFilterTest < ActiveSupport::TestCase
  setup do
    @filter = LanguageFilter.new([ "idiota", "imbécil", "hijo de puta" ])
  end

  def check(title: "Ascensor detenido", description: "Lleva dos días sin funcionar")
    @filter.check(title: title, description: description)
  end

  test "accepts clean text" do
    assert_nil check
  end

  test "ignores case, accents, punctuation and repeated spaces" do
    [ "Eres un IDIOTA", "idiota!!!", "Un imbecil", "UN IMBÉCIL", "  idiota  " ].each do |text|
      assert check(description: text), text
    end
  end

  test "matches expressions of several words only as consecutive words" do
    assert check(description: "Es un HIJO   de  puta")
    assert check(description: "es un hijo, de puta")
    assert_nil check(description: "el hijo de mi vecina puta nada")
    assert_nil check(description: "puta hijo de")
  end

  test "matches whole words only" do
    assert_nil check(description: "Hay idiotez y imbecilidad en el edificio")
    assert_nil check(description: "xidiotax")
  end

  test "does not infer plural or gender forms" do
    assert_nil check(description: "esos idiotas") # not listed in this filter
    assert LanguageFilter.new([ "idiotas" ]).check(title: "x", description: "esos idiotas")
  end

  test "reports the fields that matched, once each, and the matching entries" do
    title = check(title: "Idiota en el ascensor")
    description = check(description: "Un imbécil rompió todo")
    both = check(title: "idiota", description: "idiota e IMBECIL, hijo de puta")

    assert_equal [ :title ], title.fields
    assert_equal [ "idiota" ], title.terms
    assert_equal [ :description ], description.fields
    assert_equal [ :title, :description ], both.fields
    assert_equal [ "idiota", "imbécil", "hijo de puta" ], both.terms
  end

  test "a phrase does not span the title and the description" do
    assert_nil check(title: "Un hijo de", description: "puta vida")
  end

  test "keeps the letter enye distinct" do
    filter = LanguageFilter.new([ "maricón" ])

    assert filter.check(title: "x", description: "maricón")
    assert_nil filter.check(title: "x", description: "marican")
  end

  test "known limits: quotes and reports are rejected, disguised forms are not detected" do
    assert check(description: "El vecino me llamó idiota en la reunión"), "a legitimate report is rejected"
    [ "i d i o t a", "idi0ta", "idiotaaa" ].each { |text| assert_nil check(description: text), text }
  end

  test "the shipped list loads and every entry matches itself in any case" do
    terms = LanguageFilter.load_terms(LanguageFilter::PATH)
    filter = LanguageFilter.default

    assert_equal 40, terms.size
    assert_equal terms.uniq, terms
    terms.each do |term|
      assert_kind_of String, term
      assert filter.check(title: "x", description: "dijo #{term} ayer"), term
      assert filter.check(title: term.upcase, description: "x"), term
    end
  end

  test "the shipped list leaves out ambiguous everyday words" do
    %w[perra basura maldito retrasado inútil inútiles asqueroso weón pendejo concha cabrón zorra cerdo tonto].each do |word|
      assert_nil LanguageFilter.default.check(title: "Reclamo sobre #{word}", description: "#{word} #{word}"), word
    end
  end

  test "the shipped list does not match the demo seeds or the category keywords" do
    require Rails.root.join("db/seeds/category_catalog")
    require Rails.root.join("db/seeds/demo_data")

    DemoData::COMPLAINTS.each_value do |complaints|
      complaints.each { |entry| assert_nil LanguageFilter.default.check(title: entry[:title], description: entry[:description]), entry[:title] }
    end
    CategoryCatalog::ENTRIES.flat_map { |entry| entry[:keywords] }.each do |keyword|
      assert_nil LanguageFilter.default.check(title: keyword, description: keyword), keyword
    end
  end

  test "rejects an unusable list file" do
    Dir.mktmpdir do |dir|
      {
        "no_terms.yml" => "other: []", "not_hash.yml" => "- a", "blank.yml" => "terms: ['  ']",
        "boolean.yml" => "terms: [no]", "scalar.yml" => "terms: idiota", "empty.yml" => ""
      }.each do |name, body|
        path = File.join(dir, name)
        File.write(path, body)

        assert_raises(ArgumentError, name) { LanguageFilter.load_terms(path) }
      end
    end
  end
end
