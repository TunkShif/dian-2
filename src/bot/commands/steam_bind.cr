require "../command"
require "../context"

module Bot
  module Commands
    class SteamBind < Command
      command "steam:bind"
      category "steam"
      confirmable true
      usage I18n.t("bot.steam_bind.usage")
      description I18n.t("bot.steam_bind.description")
      details I18n.t("bot.steam_bind.details")
      examples I18n.t("bot.steam_bind.examples")

      def initialize(@steam : Steam::Client = Dian.steam_client)
      end

      def call(ctx : Context) : Nil
        target_qq = ctx.first_mention || ctx.sender_id
        steam_id = ctx.arg_tokens.first?

        if target_qq != ctx.sender_id && ctx.sender_role < Role::Admin
          ctx.reply(I18n.t("bot.errors.permission_denied", role: Role::Admin.label))
          return
        end

        unless steam_id
          ctx.reply_usage(I18n.t("bot.steam_bind.args_required"))
          return
        end

        unless steam_id.matches?(SteamPlayer::STEAM_ID_FORMAT)
          ctx.reply_usage(I18n.t("bot.steam_bind.invalid_steam_id"))
          return
        end

        if conflict = SteamPlayer.get(steam_id: steam_id)
          if conflict.qq_id != target_qq
            ctx.reply(I18n.t("bot.steam_bind.steam_id_taken", qq_id: conflict.qq_id!))
            return
          end
        end

        existing = SteamPlayer.get(qq_id: target_qq)

        summary = begin
          @steam.player_summaries([steam_id]).first?
        rescue ex
          Bot::Log.warn(exception: ex) do
            "steam bind api lookup failed (steam_id=#{steam_id}, error=#{ex.class}: #{ex.message})"
          end
          ctx.reply(I18n.t("bot.steam_status.api_error"))
          return
        end

        unless summary
          ctx.reply(I18n.t("bot.steam_bind.profile_not_found", steam_id: steam_id))
          return
        end

        display_name = summary.name
        ctx.request_confirmation("steam:bind") do |confirm_ctx|
          if record = SteamPlayer.get(qq_id: target_qq)
            record.steam_id = steam_id
            record.display_name = display_name
            record.save!
          else
            SteamPlayer.create!(
              qq_id: target_qq,
              steam_id: steam_id,
              display_name: display_name,
            )
          end

          Bot::Log.info { "steam account bound (qq_id=#{target_qq}, steam_id=#{steam_id}, player=#{display_name})" }
          confirm_ctx.reply(I18n.t("bot.steam_bind.bound", player: display_name, steam_id: steam_id, qq_id: target_qq))
        end

        preview_key = existing ? "bot.steam_bind.preview_rebind" : "bot.steam_bind.preview"
        preview_text = I18n.t(
          preview_key,
          player: display_name,
          steam_id: steam_id,
          qq_id: target_qq,
          old_steam_id: existing.try(&.steam_id) || "",
        )

        ctx.reply do |msg|
          msg.at(target_qq)
          msg.text("\n#{preview_text}")
        end
      end
    end
  end
end
