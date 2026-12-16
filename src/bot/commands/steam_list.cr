require "../command"
require "../context"

module Bot
  module Commands
    class SteamList < Command
      command "steam:list", aliases: ["steam:players"]
      category "steam"
      usage "/steam:list"
      description_key "bot.steam_list.description"

      def call(ctx : Context) : Nil
        players = SteamPlayer.all.order(:id).to_a
        if players.empty?
          ctx.reply(I18n.t("bot.steam_list.empty"))
          return
        end

        lines = [I18n.t("bot.steam_list.header", count: players.size)]
        players.each do |player|
          name = player.display_name.try(&.strip.presence) || player.qq_id!
          lines << "• #{name} (QQ: #{player.qq_id!}, Steam: #{player.steam_id!})"
        end

        ctx.reply(lines.join("\n"))
      end
    end
  end
end
