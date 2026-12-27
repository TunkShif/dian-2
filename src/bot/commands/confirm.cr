require "../command"
require "../context"

module Bot
  module Commands
    class Confirm < Command
      command "confirm", aliases: ["y"]
      category "general"
      usage "/confirm"
      description I18n.t("bot.confirm.confirm_description")
      details I18n.t("bot.help.topics.confirm")

      def call(ctx : Context) : Nil
        unless ctx.confirmations.confirm(ctx)
          ctx.reply(I18n.t("bot.confirm.nothing_pending"))
        end
      end
    end
  end
end
