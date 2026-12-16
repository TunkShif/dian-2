module Dian
  class_property steam : Steam::Client? = nil
  class_property napcat : NapCat::Client? = nil
  class_property renderer : Media::SvgRenderer? = nil
  class_property fetcher : Media::ImageFetcher? = nil

  def self.steam_client : Steam::Client
    @@steam ||= Steam::HTTPClient.new(Marten.settings.dian.steam_api_key)
  end

  def self.napcat_client : NapCat::Client
    @@napcat ||= NapCat::HTTPClient.new(
      Marten.settings.dian.napcat_http_url,
      token: Marten.settings.dian.napcat_token,
    )
  end

  def self.svg_renderer : Media::SvgRenderer
    @@renderer ||= Media::ResvgRenderer.new
  end

  def self.image_fetcher : Media::ImageFetcher
    @@fetcher ||= Media::HTTPImageFetcher.new
  end

  def self.napcat_event_stream : NapCat::EventStream
    NapCat::EventStream.new(
      Marten.settings.dian.napcat_ws_url,
      token: Marten.settings.dian.napcat_token,
    )
  end

  def self.reset_clients! : Nil
    @@steam = nil
    @@napcat = nil
    @@renderer = nil
    @@fetcher = nil
  end
end
