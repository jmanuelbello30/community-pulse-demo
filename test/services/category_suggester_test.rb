require "test_helper"

class CategorySuggesterTest < ActiveSupport::TestCase
  setup do
    # Rolled back with the test transaction; makes the test independent of the catalog.
    Category.delete_all
    @water = create_category(name: "Agua", slug: "agua", keywords: %w[agua fuga gotera cañería])
    @light = create_category(name: "Luz", slug: "luz", keywords: %w[luz apagón tablero])
    @lift = create_category(name: "Ascensores", slug: "ascensores", keywords: %w[ascensor atascado])
    @noise = create_category(name: "Ruido", slug: "ruido", keywords: %w[ruido música obras])
    @common = create_category(name: "Áreas comunes", slug: "areas-comunes", keywords: [ "piscina", "salón comunal" ])
    @other = create_category(name: "Otros", slug: "otros", keywords: %w[otros sugerencia])
  end

  def suggest(text)
    CategorySuggester.call(text)
  end

  test "ignores case, accents, punctuation and repeated spaces" do
    assert_equal @light, suggest("SE FUE EL APAGÓN!!!")
    assert_equal @light, suggest("se fue el apagon")
    assert_equal @water, suggest("Fuga,   de...agua")
    assert_equal @water, suggest("hay una cañería rota")
  end

  test "matches multi-word keywords only as consecutive words" do
    assert_equal @common, suggest("Salón comunal sucio")
    assert_equal @common, suggest("salon    comunal   reservado")
    assert_nil suggest("el salón de mi vecino y la zona comunal")
  end

  test "does not match inside other words" do
    assert_nil suggest("aguacate maduro")
    assert_nil suggest("accesorio de luzbel")
    assert_nil suggest("desagüe") # a different word, not "agua"
  end

  test "accepts a plural by adding s or es to a base of at least 3 letters" do
    assert_equal @lift, suggest("Los ascensores no funcionan")
    assert_equal @lift, suggest("dos ascensor rotos")
    assert_equal @noise, suggest("una obra en el piso 3")        # the keyword is "obras"
    assert_equal @water, suggest("aguas servidas")                # agua + s
    assert_equal @light, suggest("tableros quemados")
  end

  test "does not apply any other word-form rule" do
    assert_nil suggest("luces apagadas")      # luz + es is "luzes", not "luces"
    assert_nil suggest("ruidoso vecino")      # a suffix other than s/es
    assert_nil suggest("ascensorcito")        # no prefixes or stemming
  end

  test "requires at least 3 letters in the base" do
    low = create_category(name: "Corta", slug: "corta", keywords: [ "ya" ])

    assert_nil suggest("yas")
    assert_equal low, suggest("ya")
  end

  test "a repeated keyword counts once" do
    @noise.update!(keywords: %w[ruido música])
    # Two distinct keywords for Ruido against one repeated keyword for Agua.
    assert_equal @noise, suggest("agua agua agua agua ruido música")
    assert_nil suggest("agua agua agua ruido"), "repeating a keyword does not break the tie"
  end

  test "suggests only the category with the most distinct keywords" do
    assert_equal @water, suggest("fuga de agua en la cañería")
    assert_equal @lift, suggest("el ascensor está atascado y hace ruido")
  end

  test "returns nil on a tie between the best categories" do
    assert_nil suggest("ruido en el ascensor")
  end

  test "returns nil without matches, blank-like text or only punctuation" do
    assert_nil suggest("nada que ver con el catálogo")
    assert_nil suggest("!!! ??? ...")
    assert_nil suggest("el de la y en")
  end

  test "never falls back to Otros, but its keywords count like any other" do
    assert_nil suggest("quiero hablar de algo distinto")
    assert_equal @other, suggest("una sugerencia")
  end

  test "keeps the letter enye distinct from n" do
    assert_equal @water, suggest("la cañería gotea")
    assert_nil suggest("la caneria gotea")
  end

  test "reads the keywords stored in the database, not a copy" do
    assert_nil suggest("el medidor marca mal")
    @water.update!(keywords: %w[medidor])

    assert_equal @water, suggest("el medidor marca mal")
    assert_nil suggest("fuga de agua")
  end

  test "handles decomposed accents" do
    assert_equal @light, suggest("apagón")
    assert_equal @water, suggest("cañería".unicode_normalize(:nfd))
  end
end
