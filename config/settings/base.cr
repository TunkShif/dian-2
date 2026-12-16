Marten.configure do |config|
  # IMPORTANT: please ensure that the secret key value is kept secret!
  config.secret_key = "__insecure_a5d723348eb278d9d4cb7d3e01f375f0c665b079f3f829c293656ad8ce453aae__"

  # Installed applications
  # https://martenframework.com/docs/development/reference/settings#installed_apps
  config.installed_apps = [] of Marten::Apps::Config.class

  # Application middlewares
  # https://martenframework.com/docs/development/reference/settings#middleware
  config.middleware = [
    Marten::Middleware::Session,
    Marten::Middleware::Flash,
    Marten::Middleware::GZip,
    Marten::Middleware::XFrameOptions,
    Marten::Middleware::XContentTypeOptions,
    Marten::Middleware::CrossOriginOpenerPolicy,
    Marten::Middleware::ReferrerPolicy,
  ]

  # Databases
  # https://martenframework.com/docs/development/reference/settings#database-settings
  config.database do |db|
    db.backend = :sqlite
    db.name = Path["dian.db"].expand
    db.options = {
      "journal_mode" => "WAL",
      "busy_timeout" => "5000",
    }
  end

  # Templates context producers
  # https://martenframework.com/docs/development/reference/settings#context_producers
  config.templates.context_producers = [
    Marten::Template::ContextProducer::Request,
    Marten::Template::ContextProducer::Flash,
    Marten::Template::ContextProducer::Debug,
    Marten::Template::ContextProducer::I18n,
  ]

  # Internationalization
  config.i18n.available_locales = [:zh, :en]
  config.i18n.default_locale = :zh
  config.i18n.fallbacks = [:en]
end
