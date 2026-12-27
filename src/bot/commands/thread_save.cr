module Bot
  module Commands
    class ThreadSave < Command
      command "thread:save", aliases: ["sj", "rd"]
      category "archive"
      reply_required true
      usage I18n.t("bot.thread_save.usage")
      description I18n.t("bot.thread_save.description")
      details I18n.t("bot.thread_save.details")
      examples I18n.t("bot.thread_save.examples")

      def initialize(@service : Archive::Service = Archive::Service.new)
      end

      def call(ctx : Context) : Nil
        unless ctx.raw_args.empty? && ctx.request.extra_segments.empty?
          ctx.reply_usage(I18n.t("bot.errors.no_args_expected"))
          return
        end

        reply_id = ctx.reply_to_id
        unless reply_id
          ctx.reply_usage(I18n.t("bot.errors.reply_required"))
          return
        end

        @service.save_single(ctx.group_id, ctx.sender_id, reply_id)
        ctx.reply(I18n.t("bot.thread_save.saved"))
      rescue Archive::DuplicateError
        ctx.reply(I18n.t("bot.thread_save.duplicate"))
      rescue Archive::FetchError
        ctx.reply(I18n.t("bot.thread_save.fetch_failed"))
      end
    end
  end
end
