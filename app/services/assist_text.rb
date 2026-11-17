# frozen_string_literal: true

# The single normalization and validation of the free text sent to
# suggestedCategory and similarComplaints. The order is fixed:
#
# 1. NUL bytes are removed (PostgreSQL rejects them in text values),
# 2. the text is stripped,
# 3. a blank result is rejected,
# 4. the length of the stripped text is checked.
#
# A text made only of NUL bytes and spaces is therefore blank.
module AssistText
  MAX_LENGTH = 2200

  # +reason+ is a Rails-style error type: "blank" or "too_long".
  class InvalidError < StandardError
    attr_reader :reason

    def initialize(reason)
      @reason = reason
      super("Invalid assist text")
    end
  end

  def self.normalize!(text)
    text = text.to_s.delete("\u0000").strip
    raise InvalidError, "blank" if text.empty?
    raise InvalidError, "too_long" if text.length > MAX_LENGTH

    text
  end
end
