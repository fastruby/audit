require "bundler/audit/database"
require "concurrent/atomic/read_write_lock"
require "open3"

# Clones or updates the local ruby-advisory-db checkout that
# Bundler::Audit::Scanner needs. Failures are logged instead of raised so a
# transient clone/update problem never takes down app boot -- but they must
# be logged, not swallowed, or every later scan fails with an opaque
# ArgumentError ("... is not a directory") and no trace of why.
#
# Git runs with -C instead of through bundler-audit's Database.download,
# #update! and #commit_id, which Dir.chdir: that changes the directory of the
# whole process, and Puma serves other requests from other threads meanwhile.
# Running git ourselves also lets us put a time limit on it.
module BundlerAuditDatabasePreparer
  # A dyno only restarts about once a day, so scans also refresh the database
  # when the last attempt is older than this.
  REFRESH_INTERVAL = 1.hour

  # A refresh can run inside a request, and every scan waits for it, so a
  # stalled pull must give up well before the router's 30s request timeout.
  PULL_TIMEOUT = 15.seconds
  # A full clone normally only happens at boot, where there's more time.
  CLONE_TIMEOUT = 2.minutes

  # Scans hold the read lock while they read advisory files, and updates hold
  # the write lock, so git never changes files a scan is reading. @mutex makes
  # sure only one of the threads that find the database stale updates it.
  @lock = Concurrent::ReadWriteLock.new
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

  # Refreshes the database if it's stale, then yields its revision while
  # holding off updates until the block returns. Read the advisories only
  # inside the block, so the revision is the one they came from.
  def self.with_database(path: Bundler::Audit::Database.path, logger: Rails.logger)
    refresh_if_stale(path: path, logger: logger)
    @lock.with_read_lock { yield revision(path: path) }
  end

  # git -C needs the parent directory to exist.
  def self.download(path, url: Bundler::Audit::Database::URL)
    parent = File.dirname(path)
    FileUtils.mkdir_p(parent)
    output = git(parent, "clone", "--quiet", url, path, timeout: CLONE_TIMEOUT)
    return if output.success

    raise Bundler::Audit::Database::DownloadFailed, "failed to download #{path.inspect}: #{output.error}"
  end

  # Like bundler-audit, does nothing unless the database is a git checkout, so
  # a plain copy isn't updated and git never acts on a repository around it.
  def self.update(path)
    return unless git_checkout?(path)

    output = git(path, "pull", "--quiet", "origin", "master", timeout: PULL_TIMEOUT)
    return if output.success

    raise Bundler::Audit::Database::UpdateFailed, "failed to update #{path.inspect}: #{output.error}"
  end

  # The commit the database is at and when it was made, so API clients can tell
  # whether the advisories changed since their last scan. nil when there's no
  # database, or it isn't a git checkout.
  def self.revision(path: Bundler::Audit::Database.path)
    return unless git_checkout?(path)

    output = git(path, "log", "-1", "--format=%H %cI")
    commit_id, committed_at = output.text.split if output.success
    {commit_id: commit_id, committed_at: committed_at} if commit_id
  end

  def self.prepare(path)
    @lock.with_write_lock do
      File.directory?(path) ? update(path) : download(path)
    end
  end
  private_class_method :prepare

  def self.git_checkout?(path)
    File.exist?(File.join(path, ".git"))
  end
  private_class_method :git_checkout?

  # What git printed, and whether it succeeded.
  GitOutput = Struct.new(:success, :text, :error)

  # Runs git in dir and kills it if it takes longer than timeout.
  def self.git(dir, *args, timeout: PULL_TIMEOUT)
    Open3.popen3("git", "-C", dir.to_s, *args, pgroup: true) do |stdin, stdout, stderr, process|
      stdin.close
      wait_for(process, [stdout, stderr], timeout) ||
        GitOutput.new(false, "", "git #{args.first} timed out after #{timeout}s")
    end
  end
  private_class_method :git

  # git's output once it exits, or nil if it took longer than timeout. Reads
  # the output while git runs, so git never blocks on a full pipe.
  def self.wait_for(process, outputs, timeout)
    readers = outputs.map { |io| read_in_background(io) }
    in_time = exited_in_time?(process, timeout)
    text, error = readers.map(&:value)
    GitOutput.new(process.value.success?, text, error) if in_time
  end
  private_class_method :wait_for

  def self.read_in_background(io)
    Thread.new { io.read.strip }
  end
  private_class_method :read_in_background

  # Waits up to timeout for git to exit. Otherwise kills it, and the helpers
  # it started (like git-remote-https), which share its process group.
  def self.exited_in_time?(process, timeout)
    return true if process.join(timeout)

    Process.kill("KILL", -process.pid)
    process.join
    false
  rescue Errno::ESRCH # It exited just after the timeout.
    true
  end
  private_class_method :exited_in_time?

  def self.log_if_still_missing(path, logger)
    return if File.directory?(path)

    logger.error("[bundler-audit] ruby-advisory-db is still missing at #{path} after initializer ran; audits will 500 until this is fixed")
  end
  private_class_method :log_if_still_missing
end
