module Bot
  module Commands
    class ThreadVoice < Command
      command "thread:voice", aliases: ["voice", "audio"]
      category "archive"
      throttle 5.seconds
      usage I18n.t("bot.thread_voice.usage")
      description I18n.t("bot.thread_voice.description")
      details I18n.t("bot.thread_voice.details")
      examples I18n.t("bot.thread_voice.examples")

      def initialize(
        @service : Archive::Service = Archive::Service.new,
        @presenter : Archive::Presenter = Archive::Presenter.new,
      )
      end

      def throttle_key(request : Request) : String
        "#{request.group_id}:#{request.sender_id}:#{name}"
      end

      def call(ctx : Context) : Nil
        unless ctx.arg_tokens.empty?
          ctx.reply_usage(I18n.t("bot.thread_voice.invalid_args"))
          return
        end

        mentions = ctx.mentions
        if mentions.size > 1
          ctx.reply_usage(I18n.t("bot.thread_voice.invalid_args"))
          return
        end

        target_sender = mentions.first?
        thread = @service.random_thread(
          ctx.group_id,
          sender_id: target_sender,
          segment_type: "audio",
        )

        unless thread
          key = target_sender ? "bot.thread_voice.empty_for_user" : "bot.thread_voice.empty"
          ctx.reply(I18n.t(key))
          return
        end

        @presenter.deliver(thread, ctx.group_id, ctx.napcat)
      end
    end
  end
end
