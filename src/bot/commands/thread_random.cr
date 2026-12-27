module Bot
  module Commands
    class ThreadRandom < Command
      command "thread:random", aliases: ["dian", "lucky"]
      category "archive"
      throttle 5.seconds
      usage I18n.t("bot.thread_random.usage")
      description I18n.t("bot.thread_random.description")
      details I18n.t("bot.thread_random.details")
      examples I18n.t("bot.thread_random.examples")

      def initialize(
        @service : Archive::Service = Archive::Service.new,
        @presenter : Archive::Presenter = Archive::Presenter.new,
      )
      end

      def call(ctx : Context) : Nil
        unless ctx.arg_tokens.empty?
          ctx.reply_usage(I18n.t("bot.thread_random.invalid_args"))
          return
        end

        mentions = ctx.mentions
        if mentions.size > 1
          ctx.reply_usage(I18n.t("bot.thread_random.invalid_args"))
          return
        end

        target_sender = mentions.first?
        thread = @service.random_thread(ctx.group_id, sender_id: target_sender)

        unless thread
          key = target_sender ? "bot.thread_random.empty_for_user" : "bot.thread_random.empty"
          ctx.reply(I18n.t(key))
          return
        end

        @presenter.deliver(thread, ctx.group_id, ctx.napcat)
      end
    end
  end
end
