class User < ApplicationRecord
  MIN_PASSWORD_LENGTH = 8

  has_secure_password

  belongs_to :building
  has_many :auth_tokens, dependent: :destroy

  enum :role, { resident: 0, admin: 1 }, default: :resident, validate: true

  normalizes :email, with: ->(email) { email.strip.downcase }
  normalizes :name, with: ->(name) { name.strip }

  validates :name, presence: true
  validates :email, presence: true,
    format: { with: URI::MailTo::EMAIL_REGEXP, allow_blank: true },
    uniqueness: true
  validates :password, length: { minimum: MIN_PASSWORD_LENGTH }, allow_nil: true
end
