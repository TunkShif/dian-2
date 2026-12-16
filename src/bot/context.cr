require "./command"
require "./request"

module Bot
  class Context
    getter request : Request
    getter napcat : NapCat::Client
    getter router : Router
    getter command : Command

    def initialize(
      @request : Request,
      @napcat : NapCat::Client,
      @router : Router,
      @command : Command,
    )
    end

    def group_id : String
      @request.group_id
    end

    def sender_id : String
      @request.sender_id
    end

    def raw_args : String
      @request.raw_args
    end

    def reply_to_id : String?
      @request.reply_to_id
    end

    def mentions_bot? : Bool
      @request.mentions_bot?
    end

    def mentions : Array(String)
      @request.extra_segments.compact_map do |seg|
        if seg.is_a?(NapCat::Segment::At) && !seg.all?
          seg.qq
        end
      end
    end

    def first_mention : String?
      mentions.first?
    end

    def reply(text : String) : Int64
      @napcat.send_group_msg(group_id, text)
    end

    def reply(segments : Array(NapCat::Segment)) : Int64
      @napcat.send_group_msg(group_id, segments)
    end

    def reply(& : NapCat::MessageBuilder ->) : Int64
      builder = NapCat::MessageBuilder.new
      yield builder
      @napcat.send_group_msg(group_id, builder.segments)
    end

    def reply_usage(reason : String) : Int64
      reply("#{@command.usage}: #{reason}")
    end
  end
end
