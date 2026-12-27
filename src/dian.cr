module Dian
  class_property steam : Steam::Client? = nil
  class_property napcat : NapCat::Client? = nil
  class_property s3 : S3::Client? = nil
  class_property renderer : Media::SvgRenderer? = nil
  class_property fetcher : Media::ImageFetcher? = nil
  class_property downloader : Media::AssetDownloader? = nil

  def self.steam_client : Steam::Client
    @@steam ||= Steam::HTTPClient.new(Marten.settings.dian.steam_api_key)
  end

  def self.napcat_client : NapCat::Client
    @@napcat ||= NapCat::HTTPClient.new(
      Marten.settings.dian.napcat_http_url,
      token: Marten.settings.dian.napcat_token,
    )
  end

  def self.s3_client : S3::Client
    @@s3 ||= begin
      settings = Marten.settings.dian
      S3::HTTPClient.new(
        S3::Config.new(
          endpoint: settings.s3_endpoint,
          bucket: settings.s3_bucket,
          access_key_id: settings.s3_access_key_id,
          secret_access_key: settings.s3_secret_access_key,
          region: settings.s3_region,
          path_style: settings.s3_path_style?,
        )
      )
    end
  end

  def self.svg_renderer : Media::SvgRenderer
    @@renderer ||= Media::ResvgRenderer.new
  end

  def self.image_fetcher : Media::ImageFetcher
    @@fetcher ||= Media::HTTPImageFetcher.new
  end

  def self.asset_downloader : Media::AssetDownloader
    @@downloader ||= Media::HTTPAssetDownloader.new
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
    @@s3 = nil
    @@renderer = nil
    @@fetcher = nil
    @@downloader = nil
  end
end
