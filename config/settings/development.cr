Marten.configure :development do |config|
  config.debug = true
  config.host = "127.0.0.1"
  config.port = 8000

  # Print sent emails to the standard output in development.
  # https://martenframework.com/docs/development/reference/settings#emailing-settings
  config.emailing.backend = Marten::Emailing::Backend::Development.new(print_emails: true)

  # NapCat & Steam settings for local development
  config.dian.napcat_http_url = ENV.fetch("NAPCAT_HTTP_URL", "http://127.0.0.1:2778")
  config.dian.napcat_ws_url = ENV.fetch("NAPCAT_WS_URL", "ws://127.0.0.1:3001")
  config.dian.napcat_token = ENV.fetch("NAPCAT_TOKEN", "__napcat_token__")
  config.dian.steam_api_key = ENV.fetch("STEAM_API_KEY", "")

  # S3-compatible storage settings (e.g. GarageHQ)
  config.dian.s3_endpoint = ENV.fetch("S3_ENDPOINT", "")
  config.dian.s3_region = ENV.fetch("S3_REGION", "garage")
  config.dian.s3_bucket = ENV.fetch("S3_BUCKET", "")
  config.dian.s3_access_key_id = ENV.fetch("S3_ACCESS_KEY_ID", "")
  config.dian.s3_secret_access_key = ENV.fetch("S3_SECRET_ACCESS_KEY", "")
  config.dian.s3_path_style = ENV.fetch("S3_PATH_STYLE", "true") != "false"

  config.dian.on_this_day_hour = ENV.fetch("ON_THIS_DAY_HOUR", "10").to_i? || 10
  config.dian.on_this_day_minute = ENV.fetch("ON_THIS_DAY_MINUTE", "0").to_i? || 0
end
