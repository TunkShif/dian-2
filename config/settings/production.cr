Marten.configure :production do |config|
  config.debug = false
  config.host = "0.0.0.0"
  config.port = 8000

  if log_level = ENV["LOG_LEVEL"]?
    config.log_level = ::Log::Severity.parse(log_level)
  end

  # Configure key settings through environment variables.
  config.secret_key = ENV.fetch("MARTEN_SECRET_KEY")

  # MARTEN_ALLOWED_HOSTS should be a comma-separated list (eg. "example.com, www.example.com").
  config.allowed_hosts = ENV.fetch("MARTEN_ALLOWED_HOSTS")
    .split(",")
    .map(&.strip)
    .reject(&.empty?)

  # Secure session and CSRF cookies.
  config.sessions.cookie_secure = true
  config.sessions.cookie_http_only = true
  # Strict SameSite can break some cross-site flows. Adjust if needed.
  # config.sessions.cookie_same_site = "Strict"

  config.csrf.cookie_secure = true
  config.csrf.cookie_http_only = true
  # Strict SameSite can break some cross-site flows. Adjust if needed.
  # config.csrf.cookie_same_site = "Strict"

  # Enable template caching.
  config.templates.cached = true

  # If you're behind a proxy such as Caddy or Nginx, consider:
  # config.use_x_forwarded_host = true
  # config.use_x_forwarded_port = true
  # config.use_x_forwarded_proto = true

  # If you enable the SSL redirect middleware (Marten::Middleware::SSLRedirect):
  # config.ssl_redirect.host = "example.com"
  # config.ssl_redirect.exempted_paths = [/^\/healthz$/]

  # If you enable the HSTS middleware (Marten::Middleware::StrictTransportSecurity):
  # config.strict_transport_security.max_age = 31_536_000
  # config.strict_transport_security.include_sub_domains = true
  # config.strict_transport_security.preload = true

  # If you enable the CSP middleware (Marten::Middleware::ContentSecurityPolicy):
  # config.content_security_policy.default_src = [:self]

  # Runtime artifacts root (set by Docker image after `bin/manage collectartifacts`)
  if root_path = ENV["MARTEN_ROOT_PATH"]?
    config.root_path = root_path
  end

  # Persistent SQLite database path (mount a volume at /data in Docker)
  config.database do |db|
    db.backend = :sqlite
    db.name = Path[ENV.fetch("DATABASE_PATH", "dian.db")].expand
  end

  # NapCat & Steam settings
  config.dian.napcat_http_url = ENV.fetch("NAPCAT_HTTP_URL")
  config.dian.napcat_ws_url = ENV.fetch("NAPCAT_WS_URL")
  config.dian.napcat_token = ENV.fetch("NAPCAT_TOKEN")
  config.dian.steam_api_key = ENV.fetch("STEAM_API_KEY")
  if admin_ids = ENV["BOT_ADMIN_QQ_IDS"]?
    config.dian.bot_admin_qq_ids = admin_ids.split(",").map(&.strip).reject(&.empty?)
  end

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
