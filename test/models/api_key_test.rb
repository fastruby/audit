require "test_helper"

class ApiKeyTest < ActiveSupport::TestCase
  test "generates a value when created with just a name" do
    api_key = ApiKey.create!(name: "Acme")

    assert_predicate api_key.value, :present?
  end

  test "stores a digest of the value, not the value itself" do
    api_key = ApiKey.create!(name: "Acme", value: "secret")

    assert_equal OpenSSL::Digest::SHA256.hexdigest("secret"), api_key.value_digest
    assert_not_includes ApiKey.column_names, "value"
    assert_nil ApiKey.find(api_key.id).value
  end

  test "generates a value when given a blank one" do
    api_key = ApiKey.create!(name: "Acme", value: nil)

    assert_predicate api_key.value, :present?
    assert_equal ApiKey.digest(api_key.value), api_key.value_digest
  end

  test "requires a name" do
    assert_not ApiKey.new.valid?
  end

  test "valid_key? is true only for stored values" do
    api_key = ApiKey.create!(name: "Acme")

    assert ApiKey.valid_key?(api_key.value)
    assert_not ApiKey.valid_key?("wrong")
    assert_not ApiKey.valid_key?("")
    assert_not ApiKey.valid_key?(nil)
  end
end
