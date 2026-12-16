require "json"
require "./models"
require "./segments"

module NapCat
  abstract struct Event
    def self.from_json(string_or_io : String | IO) : Event
      new(JSON::PullParser.new(string_or_io))
    end

    def self.new(pull : JSON::PullParser) : Event
      from_any(JSON::Any.new(pull))
    end

    def self.from_any(raw : JSON::Any) : Event
      post_type = raw["post_type"]?.try(&.as_s?) || ""

      case post_type
      when "message"
        parse_message_event(raw)
      when "meta_event"
        Meta.new(
          self_id: raw["self_id"]?.try(&.as_i64?) || 0_i64,
          meta_event_type: raw["meta_event_type"]?.try(&.as_s?) || "",
          sub_type: raw["sub_type"]?.try(&.as_s?),
          time: parse_time(raw["time"]?),
        )
      else
        Unknown.new(post_type, raw)
      end
    end

    private def self.parse_message_event(raw : JSON::Any) : Event
      message_type = raw["message_type"]?.try(&.as_s?)
      self_id = raw["self_id"]?.try(&.as_i64?) || 0_i64
      user_id = raw["user_id"]?.try(&.as_i64?) || 0_i64
      message_id = raw["message_id"]?.try(&.as_i64?) || 0_i64
      raw_message = raw["raw_message"]?.try(&.as_s?) || ""
      segments = parse_segments(raw["message"]?)
      sender = raw["sender"]?.try { |s| Sender.from_json(s.to_json) }
      time = parse_time(raw["time"]?)

      case message_type
      when "group"
        group_id = raw["group_id"]?.try(&.as_i64?) || 0_i64
        GroupMessage.new(
          self_id: self_id,
          group_id: group_id,
          user_id: user_id,
          message_id: message_id,
          segments: segments,
          raw_message: raw_message,
          sender: sender,
          time: time,
        )
      when "private"
        PrivateMessage.new(
          self_id: self_id,
          user_id: user_id,
          message_id: message_id,
          segments: segments,
          raw_message: raw_message,
          sender: sender,
          time: time,
        )
      else
        Unknown.new("message", raw)
      end
    end

    private def self.parse_segments(node : JSON::Any?) : Array(Segment)
      return [] of Segment unless node

      if arr = node.as_a?
        arr.map { |item| Segment.from_any(item) }
      elsif str = node.as_s?
        [Segment::Text.new(str)] of Segment
      else
        [] of Segment
      end
    end

    private def self.parse_time(node : JSON::Any?) : Time
      if seconds = node.try(&.as_i64?)
        Time.unix(seconds)
      else
        Time.utc
      end
    end

    struct GroupMessage < Event
      getter self_id : Int64
      getter group_id : Int64
      getter user_id : Int64
      getter message_id : Int64
      getter segments : Array(Segment)
      getter raw_message : String
      getter sender : Sender?
      getter time : Time

      def initialize(
        @self_id : Int64,
        @group_id : Int64,
        @user_id : Int64,
        @message_id : Int64,
        @segments : Array(Segment) = [] of Segment,
        @raw_message : String = "",
        @sender : Sender? = nil,
        @time : Time = Time.utc,
      )
      end
    end

    struct PrivateMessage < Event
      getter self_id : Int64
      getter user_id : Int64
      getter message_id : Int64
      getter segments : Array(Segment)
      getter raw_message : String
      getter sender : Sender?
      getter time : Time

      def initialize(
        @self_id : Int64,
        @user_id : Int64,
        @message_id : Int64,
        @segments : Array(Segment) = [] of Segment,
        @raw_message : String = "",
        @sender : Sender? = nil,
        @time : Time = Time.utc,
      )
      end
    end

    struct Meta < Event
      getter self_id : Int64
      getter meta_event_type : String
      getter sub_type : String?
      getter time : Time

      def initialize(
        @self_id : Int64,
        @meta_event_type : String,
        @sub_type : String? = nil,
        @time : Time = Time.utc,
      )
      end

      def heartbeat? : Bool
        @meta_event_type == "heartbeat"
      end

      def lifecycle? : Bool
        @meta_event_type == "lifecycle"
      end
    end

    struct Unknown < Event
      getter post_type : String
      getter raw : JSON::Any

      def initialize(@post_type : String, @raw : JSON::Any)
      end
    end
  end
end
