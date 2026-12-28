module Bot
  module Commands
    class GroupLink < Command
      MAX_CLUSTER_NAME_LENGTH = 64

      command "group:link", aliases: ["glink"]
      category "group"
      require_role :super_admin
      usage I18n.t("bot.group_cluster.link_usage")
      description I18n.t("bot.group_cluster.link_description")
      details I18n.t("bot.group_cluster.link_details")
      examples I18n.t("bot.group_cluster.link_examples")

      def call(ctx : Context) : Nil
        tokens = ctx.arg_tokens
        if tokens.empty?
          ctx.reply_usage(I18n.t("bot.group_cluster.cluster_required"))
          return
        end

        cluster = tokens.first.strip
        if cluster.empty? || cluster.size > MAX_CLUSTER_NAME_LENGTH
          ctx.reply_usage(I18n.t("bot.group_cluster.invalid_cluster", max: MAX_CLUSTER_NAME_LENGTH))
          return
        end

        target_groups = tokens.size > 1 ? tokens[1..] : [ctx.group_id]
        invalid = target_groups.reject(&.matches?(/\A\d+\z/))
        unless invalid.empty?
          ctx.reply_usage(I18n.t("bot.group_cluster.invalid_group_id", value: invalid.first))
          return
        end

        linked, moved = GroupClusterMember.link_groups(cluster, target_groups)
        members = GroupClusterMember.group_ids_in_cluster(cluster)
        ctx.reply(
          I18n.t(
            "bot.group_cluster.linked",
            cluster: cluster,
            linked: linked,
            moved: moved,
            total: members.size,
            groups: members.join(", "),
          )
        )
      end
    end
  end
end
