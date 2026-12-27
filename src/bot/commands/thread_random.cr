module Bot
  module Commands
    class ThreadRandom < Command
      MAX_COUNT = 5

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

      # Ignore raw_args in the throttle key so users cannot bypass the cooldown
      # by alternating `/lucky 1`, `/lucky 2`, etc.
      def throttle_key(request : Request) : String
        "#{request.group_id}:#{request.sender_id}:#{name}"
      end

      def call(ctx : Context) : Nil
        tokens = ctx.arg_tokens
        if tokens.size > 1
          ctx.reply_usage(I18n.t("bot.thread_random.invalid_args"))
          return
        end

        count = 1
        if raw_count = tokens.first?
          parsed = raw_count.to_i?
          unless parsed && parsed >= 1 && parsed <= MAX_COUNT
            ctx.reply_usage(I18n.t("bot.thread_random.invalid_count", max: MAX_COUNT))
            return
          end
          count = parsed
        end

        mentions = ctx.mentions
        if mentions.size > 1
          ctx.reply_usage(I18n.t("bot.thread_random.invalid_args"))
          return
        end

        target_sender = mentions.first?
        threads = @service.random_threads(ctx.group_id, count, sender_id: target_sender)

        if threads.empty?
          key = target_sender ? "bot.thread_random.empty_for_user" : "bot.thread_random.empty"
          ctx.reply(I18n.t(key))
          return
        end

        @presenter.deliver_batch(threads, ctx.group_id, ctx.napcat)
      end
    end
  end
end
