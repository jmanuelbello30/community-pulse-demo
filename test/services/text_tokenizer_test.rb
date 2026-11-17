require "test_helper"

class TextTokenizerTest < ActiveSupport::TestCase
  test "lowercases and splits into letter and digit tokens" do
    assert_equal %w[fuga de agua 3], TextTokenizer.tokenize("  FUGA,  de... agua (3)!! ")
  end

  test "removes accents but keeps the letter enye distinct" do
    assert_equal %w[apagon musica], TextTokenizer.tokenize("Apagón MÚSICA")
    assert_equal %w[cañeria], TextTokenizer.tokenize("Cañería")
    assert_not_equal TextTokenizer.tokenize("caneria"), TextTokenizer.tokenize("cañería")
  end

  test "treats composed and decomposed accents alike" do
    assert_equal TextTokenizer.tokenize("canción niño"), TextTokenizer.tokenize("canción niño".unicode_normalize(:nfd))
  end

  test "returns no tokens for blank or punctuation-only text" do
    [ "", "   ", "!!! ??? ...", nil ].each { |text| assert_equal [], TextTokenizer.tokenize(text) }
  end
end
