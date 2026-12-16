require "base64"
require "http/client"
require "uri"

module Media
  Log = ::Log.for("dian.media")

  TRANSPARENT_DATA_URI = "data:image/svg+xml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHdpZHRoPSIxIiBoZWlnaHQ9IjEiLz4="

  module ImageFetcher
    abstract def fetch_data_uri(url : String?) : String
  end

  class HTTPImageFetcher
    include ImageFetcher

    DEFAULT_TIMEOUT = 5.seconds

    def initialize(
      @connect_timeout : Time::Span = DEFAULT_TIMEOUT,
      @read_timeout : Time::Span = DEFAULT_TIMEOUT,
    )
    end

    def fetch_data_uri(url : String?) : String
      return TRANSPARENT_DATA_URI if url.nil?

      trimmed = url.strip
      return TRANSPARENT_DATA_URI if trimmed.empty?
      return trimmed if trimmed.starts_with?("data:")

      uri = URI.parse(trimmed)
      return TRANSPARENT_DATA_URI unless uri.scheme.in?({"http", "https"}) && uri.host

      http = HTTP::Client.new(uri)
      http.connect_timeout = @connect_timeout
      http.read_timeout = @read_timeout

      response = begin
        http.get(uri.request_target)
      ensure
        http.close
      end

      unless response.success? && !response.body.empty?
        Log.warn { "failed to fetch banner image (url=#{trimmed}, status=#{response.status_code}); using transparent fallback" }
        return TRANSPARENT_DATA_URI
      end

      mime = normalize_content_type(response.headers["Content-Type"]?)
      "data:#{mime};base64,#{Base64.strict_encode(response.body)}"
    rescue ex
      Log.warn(exception: ex) { "failed to fetch banner image (url=#{url}, error=#{ex.class}: #{ex.message}); using transparent fallback" }
      TRANSPARENT_DATA_URI
    end

    private def normalize_content_type(header : String?) : String
      return "image/jpeg" unless header

      mime = header.split(";").first.strip.downcase
      mime.starts_with?("image/") ? mime : "image/jpeg"
    end
  end
end
