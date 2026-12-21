require "bundler/audit/scanner"
require "open-uri"

class Gemfile < ApplicationRecord
  has_attached_file :file

  validates :file, presence: true

  # Validate content type
  validates_attachment_content_type :file, content_type: /\Atext/

  # Validate filename
  validates_attachment_file_name :file, matches: [/lock\Z/]

  validate :file_must_be_a_lockfile, if: -> { file.staged? && errors.empty? }

  validates :alpha_id, uniqueness: true

  before_validation :generate_alpha_id, on: :create

  # Explicitly do not validate
  # do_not_validate_attachment_file_type :avatar
  # validates_attachment_content_type :file, content_type: /\Aimage\/.*\z/

  # The ruby-advisory-db revision the last check_with_bundler_audit used.
  attr_reader :advisory_database

  def check_with_bundler_audit
    BundlerAuditDatabasePreparer.with_database do |revision|
      @advisory_database = revision
      scan
    end
  end

  def extract_dir_from(file)
    path_parts = Pathname(file).each_filename.to_a
    "/" + File.join(path_parts[0..-2])
  end

  def extract_filename_from(file)
    Pathname(file).each_filename.to_a.last
  end

  def temp_file
    return @temp_file if @temp_file
    return file unless file.url.start_with?("//")

    prefix = alpha_id
    suffix = ".lock"
    @temp_file = Tempfile.new [prefix, suffix], "#{Rails.root}/tmp"
    uri = "https:#{file.url}"
    @temp_file.write(URI.open(uri).read)
    @temp_file.close
    @temp_file
  end

  def scanner
    Bundler::Audit::Scanner.new(
      File.dirname(temp_file.path),
      File.basename(temp_file.path)
    )
  end

  private

  def scan
    @result = {warnings: [], advisories: []}

    scanner.scan do |result|
      case result
      when Bundler::Audit::Results::InsecureSource
        @result[:warnings] << "Insecure Source URI found: #{result.source}"
      when Bundler::Audit::Results::UnpatchedGem
        @result[:advisories] << advisory_attributes(result.gem, result.advisory)
      end
    end

    @result
  end


  # id is the advisory's file name in ruby-advisory-db, usually its CVE or
  # GHSA id, but not always: cve_id and ghsa_id say which ids it has. The
  # versions are requirements, like ">= 7.1.5".
  # :reek:FeatureEnvy
  def advisory_attributes(gem, advisory)
    name = gem.name
    version = gem.version.to_s
    {
      label: "#{name}@#{version}",
      name: name,
      version: version,
      id: advisory.id,
      cve_id: advisory.cve_id,
      ghsa_id: advisory.ghsa_id,
      url: advisory.url,
      title: advisory.title,
      description: advisory.description,
      criticality: advisory.criticality&.to_s,
      cvss_v2: advisory.cvss_v2,
      cvss_v3: advisory.cvss_v3,
      date: advisory.date&.iso8601,
      patched_versions: Array(advisory.patched_versions).map(&:to_s),
      unaffected_versions: Array(advisory.unaffected_versions).map(&:to_s)
    }
  def file_must_be_a_lockfile
    return if staged_lockfile_has_sources?

    errors.add(:file, "is not a valid Gemfile.lock")
  end

  def staged_lockfile_has_sources?
    contents = File.read(file.staged_path)
    Bundler.ui.silence { Bundler::LockfileParser.new(contents).sources.any? }
  rescue Bundler::LockfileError
    false
  end

  def generate_alpha_id
    return if alpha_id.present?

    self.alpha_id = SecureRandom.hex(2).upcase +  SecureRandom.hex(2).upcase
  end
end
