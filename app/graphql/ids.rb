# frozen_string_literal: true

# Strict parsing of ID arguments. ActiveRecord casts "12abc" to 12, which would
# let a malformed ID resolve to a real record, so IDs are validated first.
module Ids
  FORMAT = /\A[1-9]\d{0,17}\z/

  # Returns the Integer for a canonical positive ID, or nil for anything else.
  def self.parse(value)
    text = value.to_s
    text.to_i if FORMAT.match?(text)
  end
end
