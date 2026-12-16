require "../command"
require "../context"

module Bot
  module Commands
    class Help < Command
      command "help", aliases: ["h"]
      usage "/help"
      description_key "bot.help.description"

      def call(ctx : Context) : Nil
        unless ctx.raw_args.empty? && ctx.request.extra_segments.empty?
          ctx.reply_usage(I18n.t("bot.errors.no_args_expected"))
          return
        end

        blocks = [I18n.t("bot.help.header")]
        ctx.router.commands.each do |cmd|
          blocks << format_entry(cmd)
        end

        ctx.reply(blocks.join("\n\n"))
      end

      private def format_entry(cmd : Command) : String
        prefixes = [] of String
        prefixes << I18n.t("bot.help.reply_prefix") if cmd.reply_required?
        prefixes << I18n.t("bot.help.mention_prefix") if cmd.mention_required?

        invocation = prefixes.empty? ? cmd.usage : "#{prefixes.join(" ")} #{cmd.usage}"
        alias_suffix = if cmd.aliases.empty?
                         ""
                       else
                         alias_list = cmd.aliases.join(" / ") { |a| "/#{a}" }
                         I18n.t("bot.help.aliases", list: alias_list)
                       end

        line = "• #{invocation}#{alias_suffix}"
        if desc = cmd.description.try(&.strip.presence)
          "#{line}\n  #{desc}"
        else
          line
        end
      end
    end
  end
end
