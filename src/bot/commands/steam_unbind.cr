require "../command"
require "../context"

module Bot
  module Commands
    class SteamUnbind < Command
      command "steam:unbind"
      category "steam"
      require_role :admin
      confirmable true
      usage I18n.t("bot.steam_unbind.usage")
      description I18n.t("bot.steam_unbind.description")
      details I18n.t("bot.steam_unbind.details")
      examples I18n.t("bot.steam_unbind.examples")

      def call(ctx : Context) : Nil
        target_qq = ctx.first_mention
        unless target_qq
          ctx.reply_usage(I18n.t("bot.steam_status.mention_required"))
          return
        end

        existing = SteamPlayer.get(qq_id: target_qq)
        unless existing
          ctx.reply(I18n.t("bot.steam_status.not_bound"))
          return
        end

        player_name = existing.display_name.try(&.strip.presence) || existing.steam_id!
        steam_id = existing.steam_id!

        ctx.request_confirmation("steam:unbind") do |confirm_ctx|
          if record = SteamPlayer.get(qq_id: target_qq)
            record.delete
            Bot::Log.info { "steam account unbound (qq_id=#{target_qq}, steam_id=#{steam_id})" }
            confirm_ctx.reply(I18n.t("bot.steam_unbind.unbound", player: player_name, steam_id: steam_id, qq_id: target_qq))
          else
            confirm_ctx.reply(I18n.t("bot.steam_status.not_bound"))
          end
        end

        preview = I18n.t("bot.steam_unbind.preview", player: player_name, steam_id: steam_id, qq_id: target_qq)
        ctx.reply do |msg|
          msg.at(target_qq)
          msg.text("\n#{preview}")
        end
      end
    end
  end
end
