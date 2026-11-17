# frozen_string_literal: true

# The single text normalization shared by CategorySuggester and LanguageFilter:
# Unicode NFC, lower case, diacritical marks removed except for the letter ñ
# (a different letter), then split into tokens of letters and digits. Case,
# accents, punctuation and repeated spaces never matter.
module TextTokenizer
  ENYE_PLACEHOLDER = "\u0001"

  def self.tokenize(text)
    text.to_s.unicode_normalize(:nfc).downcase
        .gsub("ñ", ENYE_PLACEHOLDER).unicode_normalize(:nfd).gsub(/\p{Mn}/, "").gsub(ENYE_PLACEHOLDER, "ñ")
        .scan(/[\p{L}\p{N}]+/)
  end
end
