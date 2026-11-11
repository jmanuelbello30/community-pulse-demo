class Building < ApplicationRecord
  has_many :users, dependent: :restrict_with_error

  normalizes :name, with: ->(name) { name.strip }

  validates :name, presence: true
end
