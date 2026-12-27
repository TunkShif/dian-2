require "base64"
require "json"

module NapCat
  abstract struct Segment
    abstract def type : String
    abstract def to_json(json : JSON::Builder) : Nil

    def self.from_json(string_or_io : String | IO) : Segment
      new(JSON::PullParser.new(string_or_io))
    end

    def self.new(pull : JSON::PullParser) : Segment
      from_any(JSON::Any.new(pull))
    end

    def self.from_any(raw : JSON::Any) : Segment
      seg_type = raw["type"]?.try(&.as_s?) || ""
      data = raw["data"]? || JSON::Any.new({} of String => JSON::Any)

      case seg_type
      when "text"
        Text.new(data["text"]?.try(&.as_s?) || "")
      when "at"
        At.new(stringify_any(data["qq"]?))
      when "reply"
        Reply.new(stringify_any(data["id"]?))
      when "image"
        Image.new(
          file: data["file"]?.try(&.as_s?) || "",
          url: data["url"]?.try(&.as_s?),
          summary: data["summary"]?.try(&.as_s?),
          sub_type: data["sub_type"]?.try(&.as_i?),
          file_size: data["file_size"]?.try(&.as_s?),
        )
      when "face"
        Face.new(stringify_any(data["id"]?))
      when "forward"
        Forward.new(
          id: stringify_any(data["id"]?),
          content: data["content"]?.try(&.as_a?),
        )
      when "record"
        Record.new(
          file: data["file"]?.try(&.as_s?) || "",
          url: data["url"]?.try(&.as_s?),
          file_size: data["file_size"]?.try(&.as_s?),
        )
      else
        Unknown.new(seg_type, data)
      end
    end

    private def self.stringify_any(value : JSON::Any?) : String
      return "" unless value

      case raw = value.raw
      when String then raw
      when Int64  then raw.to_s
      else             raw.to_s
      end
    end

    struct Text < Segment
      getter text : String

      def initialize(@text : String)
      end

      def type : String
        "text"
      end

      def to_json(json : JSON::Builder) : Nil
        json.object do
          json.field "type", type
          json.field "data" do
            json.object do
              json.field "text", @text
            end
          end
        end
      end
    end

    struct At < Segment
      getter qq : String

      def initialize(qq : Int64 | Int32 | String)
        @qq = qq.to_s
      end

      def type : String
        "at"
      end

      def all? : Bool
        @qq == "all"
      end

      def to_json(json : JSON::Builder) : Nil
        json.object do
          json.field "type", type
          json.field "data" do
            json.object do
              json.field "qq", @qq
            end
          end
        end
      end
    end

    struct Reply < Segment
      getter id : String

      def initialize(id : Int64 | Int32 | String)
        @id = id.to_s
      end

      def type : String
        "reply"
      end

      def to_json(json : JSON::Builder) : Nil
        json.object do
          json.field "type", type
          json.field "data" do
            json.object do
              json.field "id", @id
            end
          end
        end
      end
    end

    struct Image < Segment
      getter file : String
      getter url : String?
      getter summary : String?
      getter sub_type : Int32?
      getter file_size : String?

      def initialize(
        @file : String,
        @url : String? = nil,
        @summary : String? = nil,
        @sub_type : Int32? = nil,
        @file_size : String? = nil,
      )
      end

      def self.from_base64(bytes : Bytes) : self
        new("base64://#{Base64.strict_encode(bytes)}")
      end

      def type : String
        "image"
      end

      def to_json(json : JSON::Builder) : Nil
        json.object do
          json.field "type", type
          json.field "data" do
            json.object do
              json.field "file", @file
            end
          end
        end
      end
    end

    struct Face < Segment
      getter id : String

      def initialize(id : Int64 | Int32 | String)
        @id = id.to_s
      end

      def type : String
        "face"
      end

      def to_json(json : JSON::Builder) : Nil
        json.object do
          json.field "type", type
          json.field "data" do
            json.object do
              json.field "id", @id
            end
          end
        end
      end
    end

    struct Forward < Segment
      getter id : String
      getter content : Array(JSON::Any)?

      def initialize(@id : String, @content : Array(JSON::Any)? = nil)
      end

      def type : String
        "forward"
      end

      def to_json(json : JSON::Builder) : Nil
        json.object do
          json.field "type", type
          json.field "data" do
            json.object do
              json.field "id", @id
            end
          end
        end
      end
    end

    struct Record < Segment
      getter file : String
      getter url : String?
      getter file_size : String?

      def initialize(@file : String, @url : String? = nil, @file_size : String? = nil)
      end

      def self.from_base64(bytes : Bytes) : self
        new("base64://#{Base64.strict_encode(bytes)}")
      end

      def type : String
        "record"
      end

      def to_json(json : JSON::Builder) : Nil
        json.object do
          json.field "type", type
          json.field "data" do
            json.object do
              json.field "file", @file
            end
          end
        end
      end
    end

    struct Node < Segment
      getter user_id : String
      getter nickname : String
      getter content : Array(Segment)

      def initialize(@user_id : String, @nickname : String, @content : Array(Segment))
      end

      def type : String
        "node"
      end

      def to_json(json : JSON::Builder) : Nil
        json.object do
          json.field "type", type
          json.field "data" do
            json.object do
              json.field "user_id", @user_id
              json.field "nickname", @nickname
              json.field "content", @content
            end
          end
        end
      end
    end

    struct Unknown < Segment
      getter type : String
      getter data : JSON::Any

      def initialize(@type : String, @data : JSON::Any)
      end

      def to_json(json : JSON::Builder) : Nil
        json.object do
          json.field "type", @type
          json.field "data", @data
        end
      end
    end
  end

  class MessageBuilder
    getter segments : Array(Segment)

    def initialize
      @segments = [] of Segment
    end

    def text(content : String) : self
      @segments << Segment::Text.new(content)
      self
    end

    def at(qq : Int64 | Int32 | String) : self
      @segments << Segment::At.new(qq)
      self
    end

    def reply(message_id : Int64 | Int32 | String) : self
      @segments << Segment::Reply.new(message_id)
      self
    end

    def image(file : String) : self
      @segments << Segment::Image.new(file)
      self
    end

    def image_base64(bytes : Bytes) : self
      @segments << Segment::Image.from_base64(bytes)
      self
    end

    def <<(segment : Segment) : self
      @segments << segment
      self
    end
  end
end
