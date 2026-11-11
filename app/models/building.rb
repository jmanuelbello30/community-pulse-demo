class Building < ApplicationRecord
  has_many :users, dependent: :restrict_with_error
  has_many :complaints, dependent: :restrict_with_error
  has_many :moderation_incidents, dependent: :restrict_with_error
  has_many :user_sanctions, dependent: :restrict_with_error
  has_many :usage_events, dependent: :restrict_with_error

  normalizes :name, with: ->(name) { name.strip }

  validates :name, presence: true
end
