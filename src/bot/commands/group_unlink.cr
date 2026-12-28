module Bot
  module Commands
    class GroupUnlink < Command
      command "group:unlink", aliases: ["gunlink"]
      category "group"
      require_role :super_admin
      usage I18n.t("bot.group_cluster.unlink_usage")
      description I18n.t("bot.group_cluster.unlink_description")
      details I18n.t("bot.group_cluster.unlink_details")
      examples I18n.t("bot.group_cluster.unlink_examples")

      def call(ctx : Context) : Nil
        tokens = ctx.arg_tokens
        target_groups = tokens.empty? ? [ctx.group_id] : tokens
        invalid = target_groups.reject(&.matches?(/\A\d+\z/))
        unless invalid.empty?
          ctx.reply_usage(I18n.t("bot.group_cluster.invalid_group_id", value: invalid.first))
          return
        end

        removed = GroupClusterMember.unlink_groups(target_groups)
        if removed.empty?
          ctx.reply(I18n.t("bot.group_cluster.not_linked"))
          return
        end

        summary = removed.map { |(gid, cname)| "#{gid} (#{cname})" }.join(", ")
        ctx.reply(I18n.t("bot.group_cluster.unlinked", count: removed.size, groups: summary))
      end
    end
  end
end
