require "../command"
require "../context"
require "../transactional_command"

module Bot
  module Commands
    class Confirm < Command
      command "confirm", aliases: ["y"]
      category "general"
      usage "/confirm"
      description I18n.t("bot.confirm.confirm_description")
      details I18n.t("bot.help.topics.confirm")

      def initialize(@transactions : Array(PendingTransaction) = [] of PendingTransaction)
      end

      def call(ctx : Context) : Nil
        return if ctx.confirmations.confirm(ctx)
        return if @transactions.any?(&.try_commit(ctx))

        ctx.reply(I18n.t("bot.confirm.nothing_pending"))
      end
    end
  end
end
