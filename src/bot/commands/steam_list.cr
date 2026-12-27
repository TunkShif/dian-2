require "../command"
require "../context"

module Bot
  module Commands
    class SteamList < Command
      command "steam:list", aliases: ["steam:players"]
      category "steam"
      usage "/steam:list"
      description I18n.t("bot.steam_list.description")

      def call(ctx : Context) : Nil
        members_by_qq = ctx.napcat.group_member_list(ctx.group_id).index_by(&.user_id.to_s)
        players = SteamPlayer.all.order(:id).to_a.select do |player|
          members_by_qq.has_key?(player.qq_id!)
        end

        if players.empty?
          ctx.reply(I18n.t("bot.steam_list.empty"))
          return
        end

        lines = [I18n.t("bot.steam_list.header", count: players.size)]
        players.each do |player|
          member = members_by_qq[player.qq_id!]
          group_name = member.display_name
          steam_name = player.display_name.try(&.strip.presence)

          label = if steam_name && steam_name != group_name
                    "#{group_name} — #{steam_name}"
                  else
                    group_name
                  end
          lines << "• #{label} (#{player.steam_id!})"
        end

        ctx.reply(lines.join("\n"))
      end
    end
  end
end
