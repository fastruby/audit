require "test_helper"

class GemfilesControllerTest < ActionDispatch::IntegrationTest
  setup do
    ApiKey.create!(name: "Other", value: "other")
    ApiKey.create!(name: "Test", value: "secret")
  end

  test "create with an empty file sets an error message in flash" do
    post gemfiles_path

    assert_equal "File can't be blank", flash[:error]
  end

  test "create with an invalid Gemfile.lock redirects to the homepage with an error message" do
    file = File.new(Rails.root.join("test/fixtures/files/corrupt.lock"))
    file_upload = fixture_file_upload(file)

    post gemfiles_path, params: {gemfile: {file: file_upload}}

    assert_redirected_to root_path
    assert_includes flash[:error], "File has contents that are not what they are reported to be"
    assert_includes flash[:error], "File is invalid"
    assert_includes flash[:error], "File content type is invalid"
  end

  test "create with a file that isn't a lockfile redirects to the homepage without saving it" do
    file_upload = fixture_file_upload("junk.lock", "text/plain")

    assert_no_difference "Gemfile.count" do
      post gemfiles_path, params: {gemfile: {file: file_upload}}
    end

    assert_redirected_to root_path
    assert_equal "File is not a valid Gemfile.lock", flash[:error]
  end

  test "show with a numeric id raises RecordNotFound since lookup is by alpha_id" do
    gemfile = Gemfile.create(file: File.new(Rails.root.join("test/fixtures/files/Gemfile.lock")))

    assert_raises(ActiveRecord::RecordNotFound) do
      get gemfile_path(id: gemfile.id)
    end
  end

  test "show with the alpha_id renders successfully" do
    gemfile = Gemfile.create(file: File.new(Rails.root.join("test/fixtures/files/Gemfile.lock")))

    get gemfile_path(id: gemfile.alpha_id)

    assert_response :success
  end

  test "show with the PDF format renders a PDF successfully" do
    gemfile = Gemfile.create(file: File.new(Rails.root.join("test/fixtures/files/Gemfile.lock")))

    get gemfile_path(id: gemfile.alpha_id, format: :pdf)

    assert_response :success
    assert_equal "application/pdf", response.content_type
    assert response.body.start_with?("%PDF")
  end

  test "JSON create without an API key returns 401" do
    post gemfiles_path(format: :json), params: {gemfile: {file: gemfile_lock_upload}}

    assert_response :unauthorized
    assert_equal({"error" => "Unauthorized"}, response.parsed_body)
  end

  test "JSON create with an API key that isn't allowed returns 401" do
    post gemfiles_path(format: :json), params: {gemfile: {file: gemfile_lock_upload}},
                                       headers: {"X-API-Key" => "wrong"}

    assert_response :unauthorized
  end

  test "JSON create with an empty API key returns 401" do
    post gemfiles_path(format: :json), params: {gemfile: {file: gemfile_lock_upload}},
                                       headers: {"X-API-Key" => ""}

    assert_response :unauthorized
  end

  test "JSON create with an allowed API key returns the report" do
    assert_difference("Gemfile.count") do
      post gemfiles_path(format: :json), params: {gemfile: {file: gemfile_lock_upload}},
                                         headers: {"X-API-Key" => "secret"}
    end

    assert_response :created
    body = response.parsed_body
    gemfile = Gemfile.last
    assert_equal gemfile.alpha_id, body["id"]
    assert_equal gemfile_url(id: gemfile.alpha_id, format: :json), response.location
    assert_kind_of Array, body["advisories"]
    assert_kind_of Array, body["warnings"]
    assert_equal body["advisories"].size + body["warnings"].size, body["vulnerabilities_count"]
  end

  test "JSON create with an Accept header and no CSRF token works" do
    ActionController::Base.allow_forgery_protection = true
    post gemfiles_path, params: {gemfile: {file: gemfile_lock_upload}},
                        headers: {"X-API-Key" => "secret", "Accept" => "application/json"}

    assert_response :created
  ensure
    ActionController::Base.allow_forgery_protection = false
  end

  test "JSON create with an invalid file returns 422 with errors" do
    post gemfiles_path(format: :json),
         params: {gemfile: {file: fixture_file_upload(Rails.root.join("test/fixtures/files/corrupt.lock"))}},
         headers: {"X-API-Key" => "secret"}

    assert_response :unprocessable_content
    assert_includes response.parsed_body["errors"], "File is invalid"
  end

  test "JSON show without an API key returns 401" do
    gemfile = Gemfile.create(file: File.new(Rails.root.join("test/fixtures/files/Gemfile.lock")))

    get gemfile_path(id: gemfile.alpha_id, format: :json)

    assert_response :unauthorized
  end

  test "JSON show with an allowed API key returns the report" do
    gemfile = Gemfile.create(file: File.new(Rails.root.join("test/fixtures/files/Gemfile.lock")))

    get gemfile_path(id: gemfile.alpha_id, format: :json), headers: {"X-API-Key" => "secret"}

    assert_response :success
    assert_equal gemfile.alpha_id, response.parsed_body["id"]
    assert_kind_of Array, response.parsed_body["advisories"]
  end

  test "JSON reports say which advisory database they were checked against" do
    gemfile = Gemfile.create(file: File.new(Rails.root.join("test/fixtures/files/Gemfile.lock")))
    revision = {commit_id: "0123456789abcdef0123456789abcdef01234567", committed_at: "2026-12-01T10:00:00-05:00"}

    BundlerAuditDatabasePreparer.stub :revision, revision do
      get gemfile_path(id: gemfile.alpha_id, format: :json), headers: {"X-API-Key" => "secret"}
    end

    assert_equal revision.stringify_keys, response.parsed_body["advisory_database"]
  end

  test "JSON show with an unknown id returns a JSON 404" do
    get gemfile_path(id: "ZZZZZZZZ", format: :json), headers: {"X-API-Key" => "secret"}

    assert_response :not_found
    assert_equal({"error" => "Not found"}, response.parsed_body)
  end

  test "JSON create doesn't keep the upload when the scan fails" do
    failing_check = ->(*) { raise ArgumentError, "ruby-advisory-db is not a directory" }

    BundlerAuditDatabasePreparer.stub :with_database, failing_check do
      assert_no_difference "Gemfile.count" do
        assert_raises(ArgumentError) do
          post gemfiles_path(format: :json), params: {gemfile: {file: gemfile_lock_upload}}, headers: {"X-API-Key" => "secret"}
        end
      end
    end
  end

  test "JSON show needs an API key even when JSON isn't the first type the client accepts" do
    gemfile = Gemfile.create(file: File.new(Rails.root.join("test/fixtures/files/Gemfile.lock")))

    get gemfile_path(id: gemfile.alpha_id), headers: {"Accept" => "application/xml, application/json"}

    assert_response :unauthorized
    assert_equal({"error" => "Unauthorized"}, response.parsed_body)
  end

  test "HTML show still works without an API key" do
    gemfile = Gemfile.create(file: File.new(Rails.root.join("test/fixtures/files/Gemfile.lock")))

    get gemfile_path(id: gemfile.alpha_id)

    assert_response :success
  end

  private

  def gemfile_lock_upload
    fixture_file_upload(Rails.root.join("test/fixtures/files/Gemfile.lock"))
  end
end
