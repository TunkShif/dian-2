module Bot
  module Commands
    class GroupCluster < Command
      command "group:cluster", aliases: ["gcluster", "glist"]
      category "group"
      require_role :super_admin
      usage I18n.t("bot.group_cluster.cluster_usage")
      description I18n.t("bot.group_cluster.cluster_description")
      details I18n.t("bot.group_cluster.cluster_details")
      examples I18n.t("bot.group_cluster.cluster_examples")

      def call(ctx : Context) : Nil
        tokens = ctx.arg_tokens
        if tokens.size > 1
          ctx.reply_usage(I18n.t("bot.group_cluster.invalid_cluster_args"))
          return
        end

        if requested = tokens.first?
          render_single_cluster(ctx, requested)
          return
        end

        if current_cluster = GroupClusterMember.cluster_name_for(ctx.group_id)
          render_single_cluster(ctx, current_cluster)
        else
          render_all_clusters(ctx)
        end
      end

      private def render_single_cluster(ctx : Context, cluster : String) : Nil
        group_ids = GroupClusterMember.group_ids_in_cluster(cluster)
        if group_ids.empty?
          ctx.reply(I18n.t("bot.group_cluster.cluster_not_found", cluster: cluster))
          return
        end

        stats = Archive::Service.group_stats(group_ids)
        total_threads = group_ids.sum(0_i64) { |gid| stats[gid]?.try(&.thread_count) || 0_i64 }

        lines = [
          I18n.t("bot.group_cluster.detail_header", cluster: cluster, groups: group_ids.size, total: total_threads),
        ]
        group_ids.each do |gid|
          marker = gid == ctx.group_id ? I18n.t("bot.group_cluster.current_badge") : ""
          if stat = stats[gid]?
            range = (stat.earliest_at && stat.latest_at) ? " (#{stat.earliest_at} ~ #{stat.latest_at})" : ""
            lines << "• #{gid}#{marker}: #{I18n.t("bot.group_cluster.thread_count", count: stat.thread_count)}#{range}"
          else
            lines << "• #{gid}#{marker}: #{I18n.t("bot.group_cluster.thread_count", count: 0)}"
          end
        end

        ctx.reply(lines.join("\n"))
      end

      private def render_all_clusters(ctx : Context) : Nil
        clusters = GroupClusterMember.clusters_map
        if clusters.empty?
          ctx.reply(I18n.t("bot.group_cluster.empty"))
          return
        end

        all_gids = clusters.values.flatten.uniq!
        stats = Archive::Service.group_stats(all_gids)

        lines = [I18n.t("bot.group_cluster.list_header", count: clusters.size)]
        clusters.each do |cname, gids|
          total = gids.sum(0_i64) { |gid| stats[gid]?.try(&.thread_count) || 0_i64 }
          lines << "• #{cname} (#{gids.size}): #{gids.join(", ")} — #{I18n.t("bot.group_cluster.thread_count", count: total)}"
        end

        ctx.reply(lines.join("\n"))
      end
    end
  end
end
