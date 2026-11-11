class User < ApplicationRecord
  MIN_PASSWORD_LENGTH = 8

  has_secure_password

  belongs_to :building

  # Users with history cannot be deleted: complaints, supports and moderation
  # records keep their author and actors.
  has_many :complaints, dependent: :restrict_with_error
  has_many :complaint_supports, dependent: :restrict_with_error
  has_many :hidden_complaints, class_name: "Complaint", foreign_key: :hidden_by_id,
    inverse_of: :hidden_by, dependent: :restrict_with_error
  has_many :status_changes_made, class_name: "StatusChange", foreign_key: :changed_by_id,
    inverse_of: :changed_by, dependent: :restrict_with_error
  has_many :moderation_incidents, dependent: :restrict_with_error
  has_many :user_sanctions, dependent: :restrict_with_error
  has_many :sanctions_created, class_name: "UserSanction", foreign_key: :created_by_id,
    inverse_of: :created_by, dependent: :restrict_with_error
  has_many :sanctions_lifted, class_name: "UserSanction", foreign_key: :lifted_by_id,
    inverse_of: :lifted_by, dependent: :restrict_with_error
  has_many :usage_events, dependent: :restrict_with_error
  # Declared last on purpose: dependent callbacks run in declaration order, so
  # the restrictions above reject the deletion before any token is destroyed.
  has_many :auth_tokens, dependent: :destroy

  # A user never changes community; records of other tables rely on it.
  attr_readonly :building_id

  enum :role, { resident: 0, admin: 1 }, default: :resident, validate: true

  normalizes :email, with: ->(email) { email.strip.downcase }
  normalizes :name, with: ->(name) { name.strip }

  validates :name, presence: true
  validates :email, presence: true,
    format: { with: URI::MailTo::EMAIL_REGEXP, allow_blank: true },
    uniqueness: true
  validates :password, length: { minimum: MIN_PASSWORD_LENGTH }, allow_nil: true
end
