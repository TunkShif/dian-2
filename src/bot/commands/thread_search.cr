module Bot
  module Commands
    class ThreadSearch < Command
      MAX_RESULTS = 5

      command "thread:search", aliases: ["search", "find", "s"]
      category "archive"
      throttle 5.seconds
      usage I18n.t("bot.thread_search.usage")
      description I18n.t("bot.thread_search.description")
      details I18n.t("bot.thread_search.details")
      examples I18n.t("bot.thread_search.examples")

      def initialize(
        @service : Archive::Service = Archive::Service.new,
        @presenter : Archive::Presenter = Archive::Presenter.new,
      )
      end

      def throttle_key(request : Request) : String
        "#{request.group_id}:#{request.sender_id}:#{name}"
      end

      def call(ctx : Context) : Nil
        mentions = ctx.mentions
        if mentions.size > 1
          ctx.reply_usage(I18n.t("bot.thread_search.invalid_args"))
          return
        end

        query = ctx.raw_args.strip
        if query.empty?
          ctx.reply_usage(I18n.t("bot.thread_search.query_required"))
          return
        end

        target_sender = mentions.first?
        result = @service.search_threads(
          ctx.group_id,
          query,
          sender_id: target_sender,
          limit: MAX_RESULTS,
        )

        if result.empty?
          key = target_sender ? "bot.thread_search.empty_for_user" : "bot.thread_search.empty"
          ctx.reply(I18n.t(key, query: query))
          return
        end

        @presenter.deliver_search(result, ctx.group_id, ctx.napcat)
      end
    end
  end
end
