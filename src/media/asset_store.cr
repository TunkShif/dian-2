require "digest/sha256"
require "http/client"
require "uri"
require "./sniff"

module Media
  class DownloadError < Exception
  end

  module AssetDownloader
    abstract def download(url : String) : Tuple(Bytes, String?)
  end

  class HTTPAssetDownloader
    include AssetDownloader

    DEFAULT_TIMEOUT = 15.seconds
    MAX_REDIRECTS   = 3

    def initialize(
      @connect_timeout : Time::Span = DEFAULT_TIMEOUT,
      @read_timeout : Time::Span = DEFAULT_TIMEOUT,
    )
    end

    def download(url : String) : Tuple(Bytes, String?)
      current_url = url.strip
      raise DownloadError.new("Empty media URL") if current_url.empty?

      MAX_REDIRECTS.times do
        uri = URI.parse(current_url)
        unless uri.scheme.in?({"http", "https"}) && uri.host
          raise DownloadError.new("Unsupported media URL scheme: #{current_url}")
        end

        http = HTTP::Client.new(uri)
        http.connect_timeout = @connect_timeout
        http.read_timeout = @read_timeout

        response = begin
          http.get(uri.request_target)
        ensure
          http.close
        end

        if response.status_code.in?({301, 302, 303, 307, 308})
          location = response.headers["Location"]?
          raise DownloadError.new("Redirect missing Location header for #{current_url}") unless location
          current_url = uri.resolve(location).to_s
          next
        end

        unless response.success?
          raise DownloadError.new("Media download failed (HTTP #{response.status_code}) for #{current_url}")
        end

        bytes = response.body.to_slice.dup
        raise DownloadError.new("Empty media response for #{current_url}") if bytes.empty?

        return {bytes, response.headers["Content-Type"]?}
      end

      raise DownloadError.new("Too many redirects downloading #{url}")
    rescue ex : DownloadError
      raise ex
    rescue ex
      raise DownloadError.new("Media download error for #{url}: #{ex.message}", cause: ex)
    end
  end

  # Persists binary media assets to S3 with dual deduplication:
  #   1. Pre-download fast path via `source_fingerprint` (filename + file_size)
  #   2. Content-addressed dedup via `sha256` of downloaded bytes
  class AssetStore
    def initialize(
      @s3 : S3::Client = Dian.s3_client,
      @downloader : AssetDownloader = Dian.asset_downloader,
    )
    end

    def self.source_fingerprint(filename : String, file_size : String) : String
      Digest::SHA256.hexdigest("#{filename}:#{file_size}")
    end

    def store_image(
      url : String,
      *,
      filename : String? = nil,
      file_size : String? = nil,
    ) : MediaAsset
      fingerprint = build_fingerprint(filename, file_size)
      if fingerprint && (existing = MediaAsset.get(source_fingerprint: fingerprint))
        return existing
      end

      bytes, content_type_hint = @downloader.download(url)
      store_image_bytes(
        bytes,
        content_type_hint: content_type_hint,
        source_fingerprint: fingerprint,
        original_url: url,
      )
    end

    def store_image_bytes(
      bytes : Bytes,
      *,
      content_type_hint : String? = nil,
      source_fingerprint : String? = nil,
      original_url : String? = nil,
    ) : MediaAsset
      sha256 = Digest::SHA256.hexdigest(bytes)
      if existing = MediaAsset.get(sha256: sha256)
        backfill_fingerprint(existing, source_fingerprint)
        return existing
      end

      content_type = Sniff.detect_mime(bytes, fallback: content_type_hint)
      dims = Sniff.detect_dimensions(bytes)
      ext = Sniff.extension_for(content_type)
      s3_key = "images/#{sha256}#{ext}"

      @s3.put_object(s3_key, bytes, content_type)

      begin
        MediaAsset.create!(
          sha256: sha256,
          source_fingerprint: source_fingerprint,
          kind: MediaAsset::Kind::Image,
          s3_key: s3_key,
          content_type: content_type,
          byte_size: bytes.size.to_i64,
          width: dims.try(&.[0]),
          height: dims.try(&.[1]),
          original_url: original_url,
        )
      rescue ex : SQLite3::Exception
        # Handle concurrent insert race on unique sha256
        if existing = MediaAsset.get(sha256: sha256)
          existing
        else
          raise ex
        end
      end
    end

    def find_by_fingerprint(filename : String?, file_size : String?) : MediaAsset?
      fingerprint = build_fingerprint(filename, file_size)
      return nil unless fingerprint

      MediaAsset.get(source_fingerprint: fingerprint)
    end

    def store_audio(
      url : String,
      *,
      filename : String? = nil,
      file_size : String? = nil,
      duration_ms : Int32? = nil,
    ) : MediaAsset
      fingerprint = build_fingerprint(filename, file_size)
      if fingerprint && (existing = MediaAsset.get(source_fingerprint: fingerprint))
        return existing
      end

      bytes, content_type_hint = @downloader.download(url)
      store_audio_bytes(
        bytes,
        content_type_hint: content_type_hint,
        source_fingerprint: fingerprint,
        original_url: url,
        duration_ms: duration_ms,
      )
    end

    def store_audio_bytes(
      bytes : Bytes,
      *,
      content_type_hint : String? = nil,
      source_fingerprint : String? = nil,
      original_url : String? = nil,
      duration_ms : Int32? = nil,
    ) : MediaAsset
      sha256 = Digest::SHA256.hexdigest(bytes)
      if existing = MediaAsset.get(sha256: sha256)
        backfill_fingerprint(existing, source_fingerprint)
        return existing
      end

      content_type = Sniff.detect_mime(bytes, fallback: content_type_hint)
      ext = Sniff.extension_for(content_type)
      s3_key = "audio/#{sha256}#{ext}"

      @s3.put_object(s3_key, bytes, content_type)

      begin
        MediaAsset.create!(
          sha256: sha256,
          source_fingerprint: source_fingerprint,
          kind: MediaAsset::Kind::Audio,
          s3_key: s3_key,
          content_type: content_type,
          byte_size: bytes.size.to_i64,
          duration_ms: duration_ms,
          original_url: original_url,
        )
      rescue ex : SQLite3::Exception
        if existing = MediaAsset.get(sha256: sha256)
          existing
        else
          raise ex
        end
      end
    end

    private def build_fingerprint(filename : String?, file_size : String?) : String?
      return nil unless filename && file_size
      return nil if filename.strip.empty? || file_size.strip.empty?

      self.class.source_fingerprint(filename.strip, file_size.strip)
    end

    private def backfill_fingerprint(asset : MediaAsset, fingerprint : String?) : Nil
      return unless fingerprint
      return unless asset.source_fingerprint.nil?

      asset.source_fingerprint = fingerprint
      asset.save
    end
  end
end
