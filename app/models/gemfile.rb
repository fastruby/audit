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

  def check_with_bundler_audit
    @result = {warnings: [], advisories: []}

    scanner.scan do |result|
      case result
      when Bundler::Audit::Results::InsecureSource
        @result[:warnings] << "Insecure Source URI found: #{result.source}"
      when Bundler::Audit::Results::UnpatchedGem
        @result[:advisories] << {
          label: "#{result.gem.name}@#{result.gem.version.to_s}",
          name: result.gem.name,
          version: result.gem.version.to_s,
          id: result.advisory.id,
          url: result.advisory.url,
          title: result.advisory.title,
          description: result.advisory.description
        }
      end
    end

    @result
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
