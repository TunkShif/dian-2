require "digest/md5"

class FakeS3Client
  include S3::Client

  struct StoredObject
    getter bytes : Bytes
    getter content_type : String
    getter etag : String

    def initialize(@bytes : Bytes, @content_type : String, @etag : String)
    end
  end

  getter objects : Hash(String, StoredObject)
  getter put_calls : Array(String)
  getter get_calls : Array(String)
  getter head_calls : Array(String)
  getter delete_calls : Array(String)
  property put_error : Exception? = nil
  property get_error : Exception? = nil

  def initialize
    @objects = {} of String => StoredObject
    @put_calls = [] of String
    @get_calls = [] of String
    @head_calls = [] of String
    @delete_calls = [] of String
  end

  def put_object(key : String, body : Bytes, content_type : String) : String
    @put_calls << key
    if err = @put_error
      raise err
    end

    etag = Digest::MD5.hexdigest(body)
    @objects[key] = StoredObject.new(body.dup, content_type, etag)
    etag
  end

  def get_object(key : String) : S3::Object?
    @get_calls << key
    if err = @get_error
      raise err
    end

    stored = @objects[key]?
    return nil unless stored

    S3::Object.new(
      bytes: stored.bytes.dup,
      content_type: stored.content_type,
      etag: stored.etag,
      content_length: stored.bytes.size.to_i64,
    )
  end

  def head_object(key : String) : S3::ObjectMeta?
    @head_calls << key
    stored = @objects[key]?
    return nil unless stored

    S3::ObjectMeta.new(
      content_type: stored.content_type,
      content_length: stored.bytes.size.to_i64,
      etag: stored.etag,
    )
  end

  def delete_object(key : String) : Bool
    @delete_calls << key
    !@objects.delete(key).nil?
  end
end
