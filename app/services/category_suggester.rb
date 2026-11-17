# frozen_string_literal: true

# Suggests a category from the keywords stored in the global catalog. It is a
# literal word match, not semantic understanding, and it never touches the
# database with the text.
#
# Rules:
# - Text and keywords are normalized the same way: lower case, no diacritical
#   marks except the letter ñ (a different letter), tokens made of letters and
#   digits. Case, accents, punctuation and repeated spaces do not matter.
# - A keyword matches when its words appear consecutively in the text (so
#   "salón comunal" works and "aguacate" does not match "agua").
# - Two words are equal when they are identical or when one is the other plus
#   "s" or "es" and the shorter one has at least 3 letters (ascensor/ascensores,
#   obra/obras). There are no other linguistic rules: luz/luces is not covered.
# - Each distinct keyword counts once, however often the text repeats it.
# - Only a single best category is suggested: a tie or no match returns nil.
#   "Otros" is not a fallback.
class CategorySuggester
  MIN_BASE_LENGTH = 3
  PLURAL_SUFFIXES = %w[s es].freeze
  ENYE_PLACEHOLDER = "\u0001"

  class << self
    # Returns the suggested Category or nil.
    def call(text)
      tokens = tokenize(text)
      return nil if tokens.empty?

      scores = Category.pluck(:id, :keywords).filter_map do |id, keywords|
        score = keywords.map { |keyword| tokenize(keyword) }.reject(&:empty?).uniq.count { |keyword| matches?(tokens, keyword) }
        [ id, score ] if score.positive?
      end
      best = scores.map(&:last).max
      winners = scores.select { |_, score| score == best }
      winners.one? ? Category.find(winners.first.first) : nil
    end

    # Lower case, accents removed (ñ kept), split into letter/digit tokens.
    def tokenize(text)
      text.to_s.unicode_normalize(:nfc).downcase
          .gsub("ñ", ENYE_PLACEHOLDER).unicode_normalize(:nfd).gsub(/\p{Mn}/, "").gsub(ENYE_PLACEHOLDER, "ñ")
          .scan(/[\p{L}\p{N}]+/)
    end

    def same_word?(left, right)
      return true if left == right

      shorter, longer = [ left, right ].sort_by(&:length)
      shorter.length >= MIN_BASE_LENGTH && PLURAL_SUFFIXES.any? { |suffix| longer == "#{shorter}#{suffix}" }
    end

    private

    def matches?(tokens, keyword)
      tokens.each_cons(keyword.length).any? do |window|
        window.zip(keyword).all? { |word, key| same_word?(word, key) }
      end
    end
  end
end
