require "../command"
require "../context"
require "../transactional_command"

module Bot
  module Commands
    class Cancel < Command
      command "cancel", aliases: ["n"]
      category "general"
      usage "/cancel"
      description I18n.t("bot.confirm.cancel_description")

      def initialize(@transactions : Array(PendingTransaction) = [] of PendingTransaction)
      end

      def call(ctx : Context) : Nil
        if pending = ctx.confirmations.cancel(ctx)
          ctx.reply(I18n.t("bot.confirm.cancelled", action: pending.label))
          return
        end

        return if @transactions.any?(&.try_cancel(ctx))

        ctx.reply(I18n.t("bot.confirm.nothing_pending"))
      end
    end
  end
end
