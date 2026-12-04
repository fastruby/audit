# Keys allowed to use the JSON API (see GemfilesController). `value` is
# generated automatically when you create a key with just a name.
class ApiKey < ApplicationRecord
  has_secure_token :value

  validates :name, presence: true
  validates :value, uniqueness: true

  def self.valid_key?(value)
    value.present? && exists?(value: value)
  end
end
