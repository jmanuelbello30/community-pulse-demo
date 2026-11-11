class Category < ApplicationRecord
  SLUG_FORMAT = /\A[a-z0-9]+(?:-[a-z0-9]+)*\z/

  has_many :complaints, dependent: :restrict_with_error

  normalizes :name, with: ->(name) { name.strip }
  normalizes :slug, with: ->(slug) { slug.strip.downcase }
  # nil becomes [] so the NOT NULL column never receives NULL.
  normalizes :keywords,
    with: ->(keywords) { Array(keywords).map { |keyword| keyword.to_s.strip.downcase }.reject(&:blank?).uniq },
    apply_to_nil: true

  validates :name, presence: true
  validates :slug, presence: true,
    format: { with: SLUG_FORMAT, allow_blank: true },
    uniqueness: true
end
