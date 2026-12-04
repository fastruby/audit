require "bundler/audit/database"
require "open3"

# Clones or updates the local ruby-advisory-db checkout that
# Bundler::Audit::Scanner needs. Failures are logged instead of raised so a
# transient clone/update problem never takes down app boot -- but they must
# be logged, not swallowed, or every later scan fails with an opaque
# ArgumentError ("... is not a directory") and no trace of why.
#
# Git runs with -C instead of through bundler-audit's Database#update! and
# #commit_id, which Dir.chdir: that changes the directory of the whole
# process, and Puma serves other requests from other threads meanwhile.
module BundlerAuditDatabasePreparer
  # A dyno only restarts about once a day, so scans also refresh the database
  # when the last attempt is older than this.
  REFRESH_INTERVAL = 1.hour

  @mutex = Mutex.new
  @refreshed_at = Time.at(0)

  def self.call(path: Bundler::Audit::Database.path, logger: Rails.logger)
    # A failed attempt counts too, so an outage isn't retried on every scan.
    @refreshed_at = Time.current
    begin
      prepare(path)
    rescue Bundler::Audit::Database::DownloadFailed, Bundler::Audit::Database::UpdateFailed => error
      logger.error("[bundler-audit] Could not prepare ruby-advisory-db at #{path}: #{error.class}: #{error.message}")
    end

    log_if_still_missing(path, logger)
  end

  # Updates the database unless the last attempt was less than
  # REFRESH_INTERVAL ago. Scans that start while another thread updates wait
  # for it to finish.
  def self.refresh_if_stale(path: Bundler::Audit::Database.path, logger: Rails.logger)
    @mutex.synchronize do
      call(path: path, logger: logger) if @refreshed_at <= REFRESH_INTERVAL.ago
    end
  end

  def self.update(path)
    return if git(path, "pull", "--quiet", "origin", "master")

    raise Bundler::Audit::Database::UpdateFailed, "failed to update #{path.inspect}"
  end

  # The commit the database is at and when it was made, so API clients can tell
  # whether the advisories changed since their last scan. nil when there's no
  # database.
  def self.revision(path: Bundler::Audit::Database.path)
    commit_id, committed_at = git(path, "log", "-1", "--format=%H %cI")&.split
    {commit_id: commit_id, committed_at: committed_at} if commit_id
  end

  def self.prepare(path)
    if File.directory?(path)
      update(path)
    else
      Bundler::Audit::Database.download(path: path, quiet: true)
    end
  end
  private_class_method :prepare

  # The command's output, or nil when it failed.
  def self.git(path, *args)
    output, _error, status = Open3.capture3("git", "-C", path.to_s, *args)
    output.strip if status.success?
  end
  private_class_method :git

  def self.log_if_still_missing(path, logger)
    return if File.directory?(path)

    logger.error("[bundler-audit] ruby-advisory-db is still missing at #{path} after initializer ran; audits will 500 until this is fixed")
  end
  private_class_method :log_if_still_missing
end
