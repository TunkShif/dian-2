require "./command"
require "./confirmation_store"
require "./request"

module Bot
  class Context
    getter request : Request
    getter napcat : NapCat::Client
    getter router : Router
    getter command : Command
    getter confirmations : ConfirmationStore

    def initialize(
      @request : Request,
      @napcat : NapCat::Client,
      @router : Router,
      @command : Command,
      @confirmations : ConfirmationStore = ConfirmationStore.new,
    )
    end

    def group_id : String
      @request.group_id
    end

    def sender_id : String
      @request.sender_id
    end

    def sender_role : Role
      @request.sender_role
    end

    def raw_args : String
      @request.raw_args
    end

    # Collects whitespace-separated text tokens from both `raw_args` and any
    # trailing `NapCat::Segment::Text` segments (e.g. text typed after an @-mention).
    def arg_tokens : Array(String)
      tokens = [] of String
      tokens.concat(@request.raw_args.split) unless @request.raw_args.empty?

      @request.extra_segments.each do |seg|
        if seg.is_a?(NapCat::Segment::Text)
          tokens.concat(seg.text.split)
        end
      end

      tokens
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

    def request_confirmation(label : String = @command.name, &on_confirm : Context ->) : Nil
      @confirmations.request(group_id, sender_id, label, &on_confirm)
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
