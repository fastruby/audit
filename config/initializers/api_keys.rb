# API keys allowed to use the JSON API (see GemfilesController). Set API_KEYS
# to a comma-separated list. When it's empty, every JSON request is rejected.
Rails.application.config.x.api_keys =
  ENV.fetch("API_KEYS", "").split(",").map(&:strip).reject(&:empty?)
