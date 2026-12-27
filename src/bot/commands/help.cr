require "../command"
require "../context"

module Bot
  module Commands
    class Help < Command
      DEFAULT_PAGE_SIZE = 6
      CATEGORY_ORDER    = ["steam", "group", "general"]
      TOPIC_ALIASES     = {
        "roles"   => "roles",
        "role"    => "roles",
        "auth"    => "roles",
        "权限"      => "roles",
        "角色"      => "roles",
        "confirm" => "confirm",
        "tx"      => "confirm",
        "确认"      => "confirm",
        "事务"      => "confirm",
      }

      command "help", aliases: ["h"]
      category "general"
      usage I18n.t("bot.help.usage")
      description I18n.t("bot.help.description")
      details I18n.t("bot.help.details")
      examples I18n.t("bot.help.examples")

      def initialize(@page_size : Int32 = DEFAULT_PAGE_SIZE)
      end

      def call(ctx : Context) : Nil
        query = ctx.raw_args.strip

        if query.empty?
          ctx.reply(render_overview(ctx.router, 1))
          return
        end

        if page = query.to_i?
          ctx.reply(render_overview(ctx.router, page))
          return
        end

        normalized = query.lstrip("/").downcase

        # 1. Exact command or alias lookup
        if cmd = ctx.router.lookup(normalized)
          ctx.reply(render_command_detail(cmd))
          return
        end

        # 2. Concept / topic lookup
        if topic_key = TOPIC_ALIASES[normalized]?
          ctx.reply(I18n.t("bot.help.topics.#{topic_key}"))
          return
        end

        # 3. Keyword search across visible commands
        ctx.reply(render_search(ctx.router, normalized, query))
      end

      private def render_overview(router : Router, requested_page : Int32) : String
        visible = ordered_visible_commands(router)
        total_pages = Math.max(1, (visible.size + @page_size - 1) // @page_size)
        page = requested_page.clamp(1, total_pages)

        start_idx = (page - 1) * @page_size
        slice = visible[start_idx, @page_size]? || [] of Command

        sections = [I18n.t("bot.help.header")]
        sections.concat(render_grouped_blocks(slice))

        footer_parts = [] of String
        if total_pages > 1
          footer_parts << I18n.t("bot.help.page_footer", page: page, total: total_pages)
        end
        footer_parts << I18n.t("bot.help.hint")
        sections << footer_parts.join("\n")

        sections.join("\n\n")
      end

      private def render_search(router : Router, needle : String, original_query : String) : String
        matches = ordered_visible_commands(router).select do |cmd|
          matches_query?(cmd, needle)
        end

        if matches.empty?
          return I18n.t("bot.help.no_matches", query: original_query)
        end

        sections = [I18n.t("bot.help.search_header", query: original_query, count: matches.size)]
        sections.concat(render_grouped_blocks(matches))
        sections.join("\n\n")
      end

      private def render_command_detail(cmd : Command) : String
        lines = ["📌 #{format_invocation(cmd)}"]

        if !cmd.aliases.empty?
          alias_list = cmd.aliases.join(" / ") { |a| "/#{a}" }
          lines << "#{I18n.t("bot.help.detail_aliases")}: #{alias_list}"
        end

        lines << "#{I18n.t("bot.help.detail_category")}: #{category_label(cmd.category)}"
        lines << "#{I18n.t("bot.help.detail_role")}: #{cmd.required_role.label}"

        if desc = cmd.description.try(&.strip.presence)
          lines << ""
          lines << desc
        end

        if details = cmd.details.try(&.strip.presence)
          lines << ""
          lines << details
        end

        if cmd.confirmable?
          lines << ""
          lines << I18n.t("bot.help.detail_confirmable")
        elsif !cmd.paired_commands.empty?
          lines << ""
          lines << I18n.t("bot.help.detail_paired", commands: cmd.paired_commands.join(" · "))
        end

        if !cmd.examples.empty?
          lines << ""
          lines << I18n.t("bot.help.detail_examples")
          cmd.examples.each do |ex|
            lines << "  #{ex}"
          end
        end

        lines.join("\n")
      end

      private def ordered_visible_commands(router : Router) : Array(Command)
        visible = router.commands.reject(&.hidden_in_help?)
        by_category = visible.group_by(&.category)

        ordered_categories = CATEGORY_ORDER.select { |cat| by_category.has_key?(cat) }
        by_category.each_key do |cat|
          ordered_categories << cat unless ordered_categories.includes?(cat)
        end

        ordered_categories.flat_map { |cat| by_category[cat] }
      end

      private def render_grouped_blocks(commands : Array(Command)) : Array(String)
        grouped = {} of String => Array(Command)
        commands.each do |cmd|
          (grouped[cmd.category] ||= [] of Command) << cmd
        end

        grouped.map do |cat, cmds|
          entries = cmds.map { |cmd| format_entry(cmd) }.join("\n")
          "#{category_label(cat)}\n#{entries}"
        end
      end

      private def format_entry(cmd : Command) : String
        alias_suffix = if cmd.aliases.empty?
                         ""
                       else
                         alias_list = cmd.aliases.join(" / ") { |a| "/#{a}" }
                         I18n.t("bot.help.aliases", list: alias_list)
                       end

        pair_suffix = if cmd.confirmable?
                        " → /confirm · /cancel"
                      elsif !cmd.paired_commands.empty?
                        " → #{cmd.paired_commands.join(" · ")}"
                      else
                        ""
                      end

        line = "• #{format_invocation(cmd)}#{pair_suffix}#{alias_suffix}"
        if desc = cmd.description.try(&.strip.presence)
          "#{line}\n  #{desc}"
        else
          line
        end
      end

      private def format_invocation(cmd : Command) : String
        prefixes = [] of String
        if badge = cmd.required_role.badge
          prefixes << badge
        end
        prefixes << I18n.t("bot.help.reply_prefix") if cmd.reply_required?
        prefixes << I18n.t("bot.help.mention_prefix") if cmd.mention_required?

        prefixes.empty? ? cmd.usage : "#{prefixes.join(" ")} #{cmd.usage}"
      end

      private def category_label(category : String) : String
        key = "bot.help.categories.#{category}"
        translated = I18n.t(key)
        translated.starts_with?("missing translation:") ? category.capitalize : translated
      end

      private def matches_query?(cmd : Command, needle : String) : Bool
        haystacks = [
          cmd.name,
          cmd.category,
          category_label(cmd.category),
          cmd.usage,
          cmd.description || "",
          cmd.details || "",
        ]
        haystacks.concat(cmd.aliases)
        haystacks.concat(cmd.paired_commands)
        haystacks.any?(&.downcase.includes?(needle))
      end
    end
  end
end
