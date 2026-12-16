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
end
