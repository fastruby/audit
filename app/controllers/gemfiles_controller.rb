class GemfilesController < ApplicationController
  API_KEY_HEADER = "X-API-Key".freeze

  # JSON clients authenticate with an API key instead of a session, so there's
  # no CSRF token to check. Browsers can't set the API key header cross-site.
  skip_forgery_protection if: :json_request?
  before_action :authenticate_api_key, if: :json_request?

  def create
    @file = Gemfile.new(gemfile_params)

    respond_to do |format|
      if @file.save
        format.html { redirect_to gemfile_path(id: @file.alpha_id) }
        format.json do
          render json: report_json(@file, @file.check_with_bundler_audit), status: :created,
                 location: gemfile_url(id: @file.alpha_id, format: :json)
        end
      else
        format.html do
          flash[:error] = @file.errors.full_messages.join('. ')
          redirect_to root_path
        end
        format.json do
          render json: {errors: @file.errors.full_messages}, status: :unprocessable_content
        end
      end
    end
  end

  def show
    @new_file = Gemfile.new
    @file = Gemfile.find_by!(alpha_id: params[:id])
    render_vulnerabilities(@file)

    @alpha_id = @file.alpha_id
    
    respond_to do |format|
      format.html
      format.json { render json: report_json(@file, @vulnerabilities) }
      format.pdf do
        render pdf: "vulnerabilities_list",
               template: "gemfiles/show",
               formats: [:html],
               layout: 'pdf'
      end
    end
  end

  private

  def gemfile_params
    params.permit(gemfile: [:file])[:gemfile]
  end

  def json_request?
    request.format.json?
  end

  def authenticate_api_key
    api_key = request.headers[API_KEY_HEADER].to_s
    allowed = Rails.configuration.x.api_keys.any? do |key|
      ActiveSupport::SecurityUtils.secure_compare(key, api_key)
    end

    render json: {error: "Unauthorized"}, status: :unauthorized unless allowed
  end

  def report_json(file, vulnerabilities)
    {
      id: file.alpha_id,
      vulnerabilities_count: vulnerabilities_count(vulnerabilities),
      **vulnerabilities,
      advisory_database: BundlerAuditDatabasePreparer.revision
    }
  end

  def render_vulnerabilities(file)
    @renderer = Redcarpet::Render::HTML.new(prettify: true)
    @markdown = Redcarpet::Markdown.new(@renderer, fenced_code_blocks: true)
    @vulnerabilities = file.check_with_bundler_audit
    @vulnerabilities_count = vulnerabilities_count(@vulnerabilities)
  end

  def vulnerabilities_count(vulnerabilities)
    vulnerabilities[:advisories].size + vulnerabilities[:warnings].size
  end
end
