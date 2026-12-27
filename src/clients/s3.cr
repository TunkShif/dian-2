require "log"

module S3
  Log = ::Log.for("s3.client")

  class Error < Exception
  end

  class ConfigError < Error
  end

  class HTTPError < Error
    getter action : String
    getter key : String
    getter status_code : Int32
    getter body : String

    def initialize(
      @action : String,
      @key : String,
      @status_code : Int32,
      @body : String,
      message : String? = nil,
    )
      super(message || "S3 #{@action} failed for '#{@key}' (HTTP #{@status_code})")
    end
  end

  struct Config
    getter endpoint : String
    getter region : String
    getter bucket : String
    getter access_key_id : String
    getter secret_access_key : String
    getter? path_style : Bool

    def initialize(
      @endpoint : String,
      @bucket : String,
      @access_key_id : String,
      @secret_access_key : String,
      @region : String = "garage",
      @path_style : Bool = true,
    )
    end

    def validate! : Nil
      raise ConfigError.new("S3 endpoint is required") if @endpoint.strip.empty?
      raise ConfigError.new("S3 bucket is required") if @bucket.strip.empty?
      raise ConfigError.new("S3 access_key_id is required") if @access_key_id.strip.empty?
      raise ConfigError.new("S3 secret_access_key is required") if @secret_access_key.strip.empty?
      raise ConfigError.new("S3 region is required") if @region.strip.empty?
    end
  end

  struct ObjectMeta
    getter content_type : String?
    getter content_length : Int64?
    getter etag : String?

    def initialize(
      @content_type : String? = nil,
      @content_length : Int64? = nil,
      @etag : String? = nil,
    )
    end
  end

  struct Object
    getter bytes : Bytes
    getter content_type : String?
    getter etag : String?
    getter content_length : Int64

    def initialize(
      @bytes : Bytes,
      @content_type : String? = nil,
      @etag : String? = nil,
      content_length : Int64? = nil,
    )
      @content_length = content_length || @bytes.size.to_i64
    end
  end

  module Client
    abstract def put_object(key : String, body : Bytes, content_type : String) : String
    abstract def get_object(key : String) : Object?
    abstract def head_object(key : String) : ObjectMeta?
    abstract def delete_object(key : String) : Bool

    def exists?(key : String) : Bool
      !head_object(key).nil?
    end
  end
end

require "./s3/sig_v4"
require "./s3/http_client"
