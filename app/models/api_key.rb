# Keys allowed to use the JSON API (see GemfilesController). Only a SHA-256
# digest of each key is stored, so `value` is readable just once, on the
# record that created it. Keys are long random tokens, so a fast digest is
# enough and lets us look them up with an indexed query.
class ApiKey < ApplicationRecord
  attr_reader :value

  validates :name, presence: true
  validates :value_digest, presence: true, uniqueness: true

  before_validation :generate_value, on: :create

  def self.digest(value)
    OpenSSL::Digest::SHA256.hexdigest(value)
  end

  def self.valid_key?(value)
    value.present? && exists?(value_digest: digest(value))
  end

  def value=(value)
    @value = value
    self.value_digest = (self.class.digest(value) if value.present?)
  end

  private

  def generate_value
    self.value = SecureRandom.base58(24) if value_digest.blank?
  end
end
