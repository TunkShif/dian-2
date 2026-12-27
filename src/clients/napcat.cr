require "log"
require "./napcat/segments"
require "./napcat/models"
require "./napcat/events"

module NapCat
  Log = ::Log.for("napcat.client")

  class Error < Exception
  end

  class HTTPError < Error
    getter status_code : Int32
    getter body : String

    def initialize(@status_code : Int32, @body : String, message : String? = nil)
      super(message || "NapCat HTTP error (#{@status_code})")
    end
  end

  class APIError < Error
    getter action : String
    getter retcode : Int32
    getter wording : String?

    def initialize(@action : String, @retcode : Int32, message : String, @wording : String? = nil)
      super(message)
    end
  end

  module Client
    abstract def send_group_msg(group_id : Int64 | String, message : Array(Segment)) : Int64
    abstract def send_group_forward_msg(group_id : Int64 | String, messages : Array(Segment::Node)) : Int64
    abstract def send_private_msg(user_id : Int64 | String, message : Array(Segment)) : Int64
    abstract def group_info(group_id : Int64 | String) : Group
    abstract def group_list : Array(Group)
    abstract def group_member_info(group_id : Int64 | String, user_id : Int64 | String, *, no_cache : Bool = false) : GroupMember?
    abstract def group_member_list(group_id : Int64 | String, *, no_cache : Bool = false) : Array(GroupMember)
    abstract def get_msg(message_id : Int64 | String) : Message
    abstract def get_forward_msg(message_id : String) : Array(Message)
    abstract def get_record(file : String, out_format : String = "mp3") : Bytes?

    def send_group_msg(group_id : Int64 | String, text : String) : Int64
      send_group_msg(group_id, [Segment::Text.new(text)] of Segment)
    end

    def send_group_msg(group_id : Int64 | String, & : MessageBuilder ->) : Int64
      builder = MessageBuilder.new
      yield builder
      send_group_msg(group_id, builder.segments)
    end

    def send_private_msg(user_id : Int64 | String, text : String) : Int64
      send_private_msg(user_id, [Segment::Text.new(text)] of Segment)
    end

    def send_private_msg(user_id : Int64 | String, & : MessageBuilder ->) : Int64
      builder = MessageBuilder.new
      yield builder
      send_private_msg(user_id, builder.segments)
    end

    def find_group_member(
      group_ids : Enumerable(Int64 | String),
      user_id : Int64 | String,
      *,
      no_cache : Bool = false,
    ) : GroupMember?
      group_ids.each do |gid|
        if member = group_member_info(gid, user_id, no_cache: no_cache)
          return member
        end
      end
      nil
    end

    def find_group_member_in_any_group(user_id : Int64 | String, *, no_cache : Bool = false) : GroupMember?
      find_group_member(group_list.map(&.group_id), user_id, no_cache: no_cache)
    end
  end
end

require "./napcat/http"
require "./napcat/websocket"
