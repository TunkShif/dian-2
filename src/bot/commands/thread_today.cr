module Bot
  module Commands
    class ThreadToday < Command
      DATE_PATTERN = /\A(\d{1,2})[-\/](\d{1,2})\z/
      MAX_RESULTS  = 5

      command "thread:today", aliases: ["today", "otd", "hist"]
      category "archive"
      throttle 5.seconds
      usage I18n.t("bot.thread_today.usage")
      description I18n.t("bot.thread_today.description")
      details I18n.t("bot.thread_today.details")
      examples I18n.t("bot.thread_today.examples")

      def initialize(
        @service : Archive::Service = Archive::Service.new,
        @presenter : Archive::Presenter = Archive::Presenter.new,
      )
      end

      def throttle_key(request : Request) : String
        "#{request.group_id}:#{request.sender_id}:#{name}"
      end

      def call(ctx : Context) : Nil
        tokens = ctx.arg_tokens
        if tokens.size > 1
          ctx.reply_usage(I18n.t("bot.thread_today.invalid_args"))
          return
        end

        month : Int32? = nil
        day : Int32? = nil
        if raw_date = tokens.first?
          parsed = parse_month_day(raw_date)
          unless parsed
            ctx.reply_usage(I18n.t("bot.thread_today.invalid_date"))
            return
          end
          month, day = parsed
        end

        mentions = ctx.mentions
        if mentions.size > 1
          ctx.reply_usage(I18n.t("bot.thread_today.invalid_args"))
          return
        end

        target_sender = mentions.first?
        result = @service.on_this_day(
          ctx.group_id,
          sender_id: target_sender,
          month: month,
          day: day,
          limit: MAX_RESULTS,
        )

        if result.empty?
          key = target_sender ? "bot.thread_today.empty_for_user" : "bot.thread_today.empty"
          ctx.reply(I18n.t(key))
          return
        end

        @presenter.deliver_on_this_day(result, ctx.group_id, ctx.napcat)
      end

      private def parse_month_day(raw : String) : Tuple(Int32, Int32)?
        match = DATE_PATTERN.match(raw)
        return nil unless match

        month = match[1].to_i?
        day = match[2].to_i?
        return nil unless month && day
        return nil unless month >= 1 && month <= 12

        # Validate day against a leap year (2024) so 02-29 is accepted.
        max_day = Time.days_in_month(2024, month)
        return nil unless day >= 1 && day <= max_day

        {month, day}
      end
    end
  end
end
