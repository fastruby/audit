require "test_helper"

class ApiKeyTest < ActiveSupport::TestCase
  test "generates a value when created with just a name" do
    api_key = ApiKey.create!(name: "Acme")

    assert_predicate api_key.value, :present?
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
