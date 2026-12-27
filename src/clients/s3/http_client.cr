require "http/client"
require "uri"

module S3
  class HTTPClient
    include Client

    EMPTY_BODY = Bytes.empty

    getter config : Config

    def initialize(
      @config : Config,
      @connect_timeout : Time::Span = 5.seconds,
      @read_timeout : Time::Span = 30.seconds,
    )
      @config.validate!
      @endpoint_uri = URI.parse(@config.endpoint.rchop('/'))
      @endpoint_host = @endpoint_uri.host || raise ConfigError.new("S3 endpoint must include a host")
    end

    def put_object(key : String, body : Bytes, content_type : String) : String
      headers = HTTP::Headers{
        "Content-Type"   => content_type,
        "Content-Length" => body.size.to_s,
      }

      response = execute("PUT", key, headers: headers, body: body)
      unless response.success?
        raise HTTPError.new("put_object", key, response.status_code, response.body)
      end

      etag = normalize_etag(response.headers["ETag"]?) || ""
      Log.debug { "s3 put_object ok (bucket=#{@config.bucket}, key=#{key}, bytes=#{body.size})" }
      etag
    end

    def get_object(key : String) : Object?
      response = execute("GET", key)
      return nil if response.status_code == 404

      unless response.success?
        raise HTTPError.new("get_object", key, response.status_code, response.body)
      end

      bytes = response.body.to_slice.dup
      Log.debug { "s3 get_object ok (bucket=#{@config.bucket}, key=#{key}, bytes=#{bytes.size})" }
      Object.new(
        bytes: bytes,
        content_type: response.headers["Content-Type"]?,
        etag: normalize_etag(response.headers["ETag"]?),
        content_length: parse_content_length(response.headers["Content-Length"]?),
      )
    end

    def head_object(key : String) : ObjectMeta?
      response = execute("HEAD", key)
      return nil if response.status_code == 404

      unless response.success?
        raise HTTPError.new("head_object", key, response.status_code, response.body)
      end

      Log.debug { "s3 head_object ok (bucket=#{@config.bucket}, key=#{key})" }
      ObjectMeta.new(
        content_type: response.headers["Content-Type"]?,
        content_length: parse_content_length(response.headers["Content-Length"]?),
        etag: normalize_etag(response.headers["ETag"]?),
      )
    end

    def delete_object(key : String) : Bool
      response = execute("DELETE", key)
      return false if response.status_code == 404

      unless response.success?
        raise HTTPError.new("delete_object", key, response.status_code, response.body)
      end

      Log.debug { "s3 delete_object ok (bucket=#{@config.bucket}, key=#{key})" }
      true
    end

    private def execute(
      method : String,
      key : String,
      *,
      headers : HTTP::Headers = HTTP::Headers.new,
      body : Bytes = EMPTY_BODY,
    ) : HTTP::Client::Response
      target_uri, request_path, host_header = build_target(key)

      req_headers = HTTP::Headers.new
      req_headers["Host"] = host_header
      headers.each do |name, values|
        values.each { |v| req_headers.add(name, v) }
      end

      signed_headers = SigV4.sign(
        method: method,
        path: request_path,
        headers: req_headers,
        payload: body,
        access_key_id: @config.access_key_id,
        secret_access_key: @config.secret_access_key,
        region: @config.region,
      )

      encoded_path = SigV4.encode_path(request_path)
      http = HTTP::Client.new(target_uri)
      http.connect_timeout = @connect_timeout
      http.read_timeout = @read_timeout

      begin
        request_body = body.empty? ? nil : IO::Memory.new(body)
        http.exec(method, encoded_path, headers: signed_headers, body: request_body)
      ensure
        http.close
      end
    rescue ex : HTTPError | ConfigError
      raise ex
    rescue ex
      Log.warn(exception: ex) do
        "s3 request failed (method=#{method}, bucket=#{@config.bucket}, key=#{key}, error=#{ex.class}: #{ex.message})"
      end
      raise Error.new("S3 #{method} request failed for '#{key}': #{ex.message}", cause: ex)
    end

    private def build_target(key : String) : Tuple(URI, String, String)
      base_path = @endpoint_uri.path.rchop('/')
      clean_key = key.lchop('/')

      if @config.path_style?
        target_host = @endpoint_host
        request_path = "#{base_path}/#{@config.bucket}/#{clean_key}"
      else
        target_host = "#{@config.bucket}.#{@endpoint_host}"
        request_path = "#{base_path}/#{clean_key}"
      end

      target_uri = URI.new(
        scheme: @endpoint_uri.scheme,
        host: target_host,
        port: @endpoint_uri.port,
      )

      host_header = format_host_header(target_host, @endpoint_uri.scheme, @endpoint_uri.port)
      {target_uri, request_path, host_header}
    end

    private def format_host_header(host : String, scheme : String?, port : Int32?) : String
      return host unless port

      default_port = scheme == "https" ? 443 : 80
      port == default_port ? host : "#{host}:#{port}"
    end

    private def normalize_etag(raw : String?) : String?
      raw.try(&.strip.lchop('"').rchop('"'))
    end

    private def parse_content_length(raw : String?) : Int64?
      raw.try(&.to_i64?)
    end
  end
end
