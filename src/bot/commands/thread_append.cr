module Bot
  module Commands
    class ThreadAppend < TransactionalCommand(Tuple(String, String), NapCat::Message)
      def initialize(
        @service : Archive::Service = Archive::Service.new,
        timeout : Time::Span = DEFAULT_TIMEOUT,
      )
        super(timeout)
      end

      def category : String
        "archive"
      end

      def stage_command_name : String
        "thread:append"
      end

      def stage_aliases : Array(String)
        ["ssj", "rrd"]
      end

      def stage_reply_required? : Bool
        true
      end

      def stage_usage : String
        I18n.t("bot.thread_append.stage_usage")
      end

      def stage_description : String?
        I18n.t("bot.thread_append.stage_description")
      end

      def commit_command_name : String
        "thread:done"
      end

      def commit_aliases : Array(String)
        ["done"]
      end

      def commit_usage : String
        I18n.t("bot.thread_append.commit_usage")
      end

      def commit_description : String?
        I18n.t("bot.thread_append.commit_description")
      end

      def cancel_command_name : String?
        "thread:cancel"
      end

      def cancel_aliases : Array(String)
        ["tc"]
      end

      def cancel_usage : String
        I18n.t("bot.thread_append.cancel_usage")
      end

      def cancel_description : String?
        I18n.t("bot.thread_append.cancel_description")
      end

      def scope(ctx : Context) : Tuple(String, String)
        {ctx.group_id, ctx.sender_id}
      end

      def stage(ctx : Context) : NapCat::Message?
        unless ctx.raw_args.empty? && ctx.request.extra_segments.empty?
          ctx.reply_usage(I18n.t("bot.errors.no_args_expected"))
          return nil
        end

        reply_id = ctx.reply_to_id
        unless reply_id
          ctx.reply_usage(I18n.t("bot.errors.reply_required"))
          return nil
        end

        @service.fetch_message(reply_id)
      rescue Archive::FetchError
        ctx.reply(I18n.t("bot.thread_save.fetch_failed"))
        nil
      end

      def commit(
        scope : Tuple(String, String),
        entries : Array(NapCat::Message),
        reason : CommitReason,
        group_id : String,
        napcat : NapCat::Client,
      ) : Nil
        _, creator_id = scope
        @service.save_batch(group_id, creator_id, entries)
        napcat.send_group_msg(group_id, I18n.t("bot.thread_append.saved", count: entries.size))
      end
    end
  end
end
