require "http/client"
require "json"
require "uri"

module NapCat
  class HTTPClient
    include Client

    # :nodoc:
    struct ResponseEnvelope
      include JSON::Serializable

      getter status : String = ""
      getter retcode : Int32 = -1
      getter data : JSON::Any?
      getter message : String?
      getter wording : String?

      def ok? : Bool
        @status == "ok" && @retcode == 0
      end
    end

    # :nodoc:
    struct SendMsgData
      include JSON::Serializable
      getter message_id : Int64
    end

    def initialize(
      base_url : String,
      @token : String = "",
      @connect_timeout : Time::Span = 5.seconds,
      @read_timeout : Time::Span = 10.seconds,
    )
      @base_uri = URI.parse(base_url.rchop('/'))
    end

    def send_group_msg(group_id : Int64 | String, message : Array(Segment)) : Int64
      data = call(SendMsgData, "send_msg", {
        message_type: "group",
        group_id:     group_id,
        message:      message,
      })
      data.message_id
    end

    def send_group_forward_msg(group_id : Int64 | String, messages : Array(Segment::Node)) : Int64
      data = call(JSON::Any, "send_group_forward_msg", {
        group_id: group_id,
        messages: messages,
      })
      if id = data.as_i64?
        id
      elsif id = data["message_id"]?.try(&.as_i64?)
        id
      else
        0_i64
      end
    end

    def send_private_msg(user_id : Int64 | String, message : Array(Segment)) : Int64
      data = call(SendMsgData, "send_msg", {
        message_type: "private",
        user_id:      user_id,
        message:      message,
      })
      data.message_id
    end

    def group_info(group_id : Int64 | String) : Group
      call(Group, "get_group_info", {group_id: group_id})
    end

    def group_list : Array(Group)
      call(Array(Group), "get_group_list", {} of String => String)
    end

    def group_member_info(
      group_id : Int64 | String,
      user_id : Int64 | String,
      *,
      no_cache : Bool = false,
    ) : GroupMember?
      call(GroupMember, "get_group_member_info", {
        group_id: group_id,
        user_id:  user_id,
        no_cache: no_cache,
      })
    rescue ex : APIError
      return nil if member_not_found?(ex)
      raise ex
    end

    def group_member_list(group_id : Int64 | String, *, no_cache : Bool = false) : Array(GroupMember)
      call(Array(GroupMember), "get_group_member_list", {
        group_id: group_id,
        no_cache: no_cache,
      })
    end

    # :nodoc:
    struct ForwardMsgData
      include JSON::Serializable
      getter messages : Array(Message) = [] of Message
    end

    # :nodoc:
    struct RecordData
      include JSON::Serializable
      getter base64 : String?
    end

    def get_msg(message_id : Int64 | String) : Message
      call(Message, "get_msg", {message_id: message_id})
    end

    def get_forward_msg(message_id : String) : Array(Message)
      call(ForwardMsgData, "get_forward_msg", {message_id: message_id}).messages
    end

    def get_record(file : String, out_format : String = "mp3") : Bytes?
      data = call(RecordData, "get_record", {file: file, out_format: out_format})
      encoded = data.base64.try(&.strip.presence)
      return nil unless encoded

      Base64.decode(encoded)
    end

    private def call(type : T.class, action : String, params) : T forall T
      request_path = "#{@base_uri.path.rchop('/')}/#{action}"
      headers = HTTP::Headers{
        "Content-Type" => "application/json",
        "Accept"       => "application/json",
      }
      unless @token.empty?
        headers["Authorization"] = "Bearer #{@token}"
      end

      http = HTTP::Client.new(@base_uri)
      http.connect_timeout = @connect_timeout
      http.read_timeout = @read_timeout

      response = begin
        http.post(request_path, headers: headers, body: params.to_json)
      ensure
        http.close
      end

      unless response.success?
        raise HTTPError.new(response.status_code, response.body)
      end

      envelope = ResponseEnvelope.from_json(response.body)
      unless envelope.ok?
        msg = envelope.wording.try(&.presence) ||
              envelope.message.try(&.presence) ||
              "NapCat API error on #{action} (retcode=#{envelope.retcode})"
        raise APIError.new(action, envelope.retcode, msg, envelope.wording)
      end

      data = envelope.data || raise APIError.new(action, envelope.retcode, "Missing data in NapCat response for #{action}")
      Log.debug { "napcat api call ok (action=#{action})" }
      type.from_json(data.to_json)
    rescue ex : APIError
      unless action == "get_group_member_info" && member_not_found?(ex)
        Log.warn(exception: ex) { "napcat api call failed (action=#{action}, retcode=#{ex.retcode}, error=#{ex.message})" }
      end
      raise ex
    rescue ex
      Log.warn(exception: ex) { "napcat http request failed (action=#{action}, error=#{ex.class}: #{ex.message})" }
      raise ex
    end

    private def member_not_found?(error : APIError) : Bool
      return false unless error.retcode == 1200

      [error.message, error.wording].any? do |text|
        text.try { |s| s.includes?("成员") && s.includes?("不存在") } || false
      end
    end
  end
end
