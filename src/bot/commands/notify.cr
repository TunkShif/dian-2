require "../command"
require "../context"

module Bot
  module Commands
    class Notify < Command
      command "notify"
      category "group"
      require_role :admin
      usage I18n.t("bot.notify.usage")
      description I18n.t("bot.notify.description")
      details I18n.t("bot.notify.details")
      examples I18n.t("bot.notify.examples")

      def call(ctx : Context) : Nil
        tokens = ctx.arg_tokens.map(&.downcase)

        if tokens.empty? || (tokens.size == 1 && tokens[0] == "status")
          setting = GroupSetting.get(group_id: ctx.group_id)
          ctx.reply(format_status(setting))
          return
        end

        if tokens.size != 2
          ctx.reply_usage(I18n.t("bot.notify.invalid_args"))
          return
        end

        target = tokens[0]
        state = parse_toggle(tokens[1])

        if state.nil?
          ctx.reply_usage(I18n.t("bot.notify.invalid_state"))
          return
        end

        setting = GroupSetting.get(group_id: ctx.group_id) || GroupSetting.new(group_id: ctx.group_id)

        case target
        when "status"
          setting.steam_status_enabled = state
          setting.enabled = true if state
        when "achievements", "achievement", "ach"
          setting.steam_achievements_enabled = state
          setting.enabled = true if state
        when "daily"
          setting.daily_steam_summary_enabled = state
          setting.enabled = true if state
        when "bot"
          setting.enabled = state
        when "all"
          setting.enabled = state
          setting.steam_status_enabled = state
          setting.steam_achievements_enabled = state
          setting.daily_steam_summary_enabled = state
        else
          ctx.reply_usage(I18n.t("bot.notify.invalid_target"))
          return
        end

        setting.save!
        Bot::Log.info do
          "group notification setting updated (" \
          "group_id=#{ctx.group_id}, target=#{target}, enabled=#{state})"
        end

        ctx.reply("#{I18n.t("bot.notify.updated")}\n\n#{format_status(setting)}")
      end

      private def parse_toggle(raw : String) : Bool?
        case raw
        when "on", "true", "1", "enable", "enabled"     then true
        when "off", "false", "0", "disable", "disabled" then false
        else                                                 nil
        end
      end

      private def format_status(setting : GroupSetting?) : String
        enabled = setting.try(&.enabled?) || false
        status = setting.try(&.steam_status_enabled?) || false
        achievements = setting.try(&.steam_achievements_enabled?) || false
        daily = setting.try(&.daily_steam_summary_enabled?) || false

        lines = [
          I18n.t("bot.notify.status_header"),
          "• #{I18n.t("bot.notify.fields.bot")}: #{toggle_badge(enabled)}",
          "• #{I18n.t("bot.notify.fields.status")}: #{toggle_badge(status)}",
          "• #{I18n.t("bot.notify.fields.achievements")}: #{toggle_badge(achievements)}",
          "• #{I18n.t("bot.notify.fields.daily")}: #{toggle_badge(daily)}",
        ]
        lines.join("\n")
      end

      private def toggle_badge(flag : Bool) : String
        flag ? I18n.t("bot.notify.on_label") : I18n.t("bot.notify.off_label")
      end
    end
  end
end
