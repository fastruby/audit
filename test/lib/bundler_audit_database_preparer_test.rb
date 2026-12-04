require "test_helper"
require "bundler_audit_database_preparer"
require "minitest/mock"

class BundlerAuditDatabasePreparerTest < ActiveSupport::TestCase
  class FakeLogger
    attr_reader :errors

    def initialize
      @errors = []
    end

    def error(message)
      @errors << message
    end
  end

  test "downloads the database when the directory does not exist" do
    logger = FakeLogger.new

    Bundler::Audit::Database.stub :download, ->(path:, quiet:) { FileUtils.mkdir_p(path) } do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "ruby-advisory-db")

        BundlerAuditDatabasePreparer.call(path: path, logger: logger)

        assert File.directory?(path)
        assert_empty logger.errors
      end
    end
  end

  test "updates the database when the directory already exists" do
    logger = FakeLogger.new
    updated = nil

    Dir.mktmpdir do |path|
      BundlerAuditDatabasePreparer.stub :update, ->(updated_path) { updated = updated_path } do
        BundlerAuditDatabasePreparer.call(path: path, logger: logger)
      end

      assert_equal path, updated
      assert_empty logger.errors
    end
  end

  test "logs, but does not raise, when the download fails" do
    logger = FakeLogger.new

    Bundler::Audit::Database.stub :download, ->(path:, quiet:) { raise Bundler::Audit::Database::DownloadFailed, "boom" } do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "ruby-advisory-db")

        BundlerAuditDatabasePreparer.call(path: path, logger: logger)

        assert_not File.directory?(path)
        assert_equal 2, logger.errors.size
        assert_match(/Could not prepare ruby-advisory-db.*DownloadFailed: boom/, logger.errors.first)
        assert_match(/still missing at #{Regexp.escape(path)}/, logger.errors.last)
      end
    end
  end

  test "logs, but does not raise, when the update fails" do
    logger = FakeLogger.new

    Dir.mktmpdir do |path|
      BundlerAuditDatabasePreparer.stub :update, ->(_path) { raise Bundler::Audit::Database::UpdateFailed, "boom" } do
        BundlerAuditDatabasePreparer.call(path: path, logger: logger)
      end

      assert_equal 1, logger.errors.size
      assert_match(/Could not prepare ruby-advisory-db.*UpdateFailed: boom/, logger.errors.first)
    end
  end

  test "refreshes a scan's database only once the last attempt is REFRESH_INTERVAL old" do
    updates = 0

    Dir.mktmpdir do |path|
      BundlerAuditDatabasePreparer.stub :update, ->(_path) { updates += 1 } do
        BundlerAuditDatabasePreparer.call(path: path, logger: FakeLogger.new)
        BundlerAuditDatabasePreparer.refresh_if_stale(path: path, logger: FakeLogger.new)
        assert_equal 1, updates

        travel BundlerAuditDatabasePreparer::REFRESH_INTERVAL + 1.second do
          BundlerAuditDatabasePreparer.refresh_if_stale(path: path, logger: FakeLogger.new)
        end
      end
    end

    assert_equal 2, updates
  end

  test "update pulls the latest advisories, and revision reports the commit" do
    Dir.mktmpdir do |dir|
      origin = File.join(dir, "origin")
      database = File.join(dir, "ruby-advisory-db")
      git(dir, "init", "--quiet", "-b", "master", origin)
      commit(origin, "first")
      git(dir, "clone", "--quiet", origin, database)
      commit(origin, "second")

      BundlerAuditDatabasePreparer.update(database)

      revision = BundlerAuditDatabasePreparer.revision(path: database)
      assert_equal git(origin, "rev-parse", "HEAD"), revision[:commit_id]
      assert_equal git(origin, "log", "-1", "--format=%cI"), revision[:committed_at]
    end
  end

  test "update raises when the pull fails" do
    Dir.mktmpdir do |path|
      assert_raises(Bundler::Audit::Database::UpdateFailed) { BundlerAuditDatabasePreparer.update(path) }
    end
  end

  test "revision is nil without a database" do
    Dir.mktmpdir do |dir|
      assert_nil BundlerAuditDatabasePreparer.revision(path: File.join(dir, "missing"))
    end
  end

  private

  def git(dir, *args)
    output, status = Open3.capture2("git", "-C", dir, "-c", "user.name=Test", "-c", "user.email=test@example.com", *args)
    assert status.success?, "git #{args.join(" ")} failed"
    output.strip
  end

  def commit(repository, message)
    git(repository, "commit", "--quiet", "--allow-empty", "-m", message)
  end
end
