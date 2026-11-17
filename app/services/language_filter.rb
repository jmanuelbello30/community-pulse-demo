# frozen_string_literal: true

# Rejects complaint text that contains an expression of a small reviewable list
# (config/moderation/offensive_terms.yml). It matches listed words and phrases,
# nothing else: it does not detect intent, sarcasm or threats, and it cannot
# tell an insult from a quote or a report ("he called me idiota" is rejected).
# Letter substitutions ("idi0ta"), spacing ("i d i o t a"), stretching
# ("idiotaaa") and unlisted insults are not detected either.
#
# Matching uses TextTokenizer: case and accents are ignored, only whole words
# match and multi-word entries need consecutive words. Plural and gender forms
# are not inferred: the list names every form it needs. Title and description
# are checked separately, so a phrase never spans both.
class LanguageFilter
  PATH = Rails.root.join("config/moderation/offensive_terms.yml")
  FIELDS = %i[title description].freeze

  # +fields+: the fields that matched; +terms+: the matching list entries.
  Match = Data.define(:fields, :terms)

  class << self
    # The filter built from the YAML list, loaded once per process.
    def default
      @default ||= new(load_terms(PATH))
    end

    def load_terms(path)
      data = YAML.safe_load_file(path)
      terms = data["terms"] if data.is_a?(Hash)
      unless terms.is_a?(Array) && terms.all? { |term| term.is_a?(String) && TextTokenizer.tokenize(term).any? }
        raise ArgumentError, "#{path} must hold a `terms` list of non-blank strings"
      end

      terms
    end
  end

  def initialize(terms)
    @entries = terms.uniq.map { |term| [ term, TextTokenizer.tokenize(term) ] }.freeze
  end

  # Returns a Match, or nil when nothing is listed.
  def check(title:, description:)
    matches = { title: matching_terms(title), description: matching_terms(description) }.reject { |_, terms| terms.empty? }
    return nil if matches.empty?

    Match.new(fields: matches.keys, terms: matches.values.flatten.uniq)
  end

  private

  def matching_terms(text)
    tokens = TextTokenizer.tokenize(text)
    @entries.filter_map do |term, entry_tokens|
      term if tokens.each_cons(entry_tokens.length).any?(entry_tokens)
    end
  end
end
