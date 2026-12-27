require "../command"
require "../context"

module Bot
  module Commands
    class SteamStatus < Command
      command "steam:status", aliases: ["zgsm"]
      category "steam"
      usage I18n.t("bot.steam_status.usage")
      description I18n.t("bot.steam_status.description")
      details I18n.t("bot.steam_status.details")
      examples I18n.t("bot.steam_status.examples")
      throttle 10.seconds

      def initialize(
        @steam : Steam::Client = Dian.steam_client,
        @renderer : Media::SvgRenderer? = nil,
        @image_fetcher : Media::ImageFetcher = Dian.image_fetcher,
      )
      end

      def call(ctx : Context) : Nil
        target_qq = ctx.first_mention
        unless target_qq
          ctx.reply_usage(I18n.t("bot.steam_status.mention_required"))
          return
        end

        binding = SteamPlayer.get(qq_id: target_qq)
        unless binding
          ctx.reply(I18n.t("bot.steam_status.not_bound"))
          return
        end

        summary = begin
          @steam.player_summaries([binding.steam_id!]).first?
        rescue ex
          Bot::Log.warn(exception: ex) do
            "steam status command api failed (steam_id=#{binding.steam_id}, error=#{ex.class}: #{ex.message})"
          end
          ctx.reply(I18n.t("bot.steam_status.api_error"))
          return
        end

        unless summary
          ctx.reply(I18n.t("bot.steam_status.api_error"))
          return
        end

        reply_summary(ctx, target_qq, summary)
      end

      private def reply_summary(ctx : Context, target_qq : String, summary : Steam::PlayerSummary) : Nil
        if summary.playing?
          game = summary.playing_game_name.try(&.strip.presence) || summary.playing_game_id || I18n.t("steam.cards.default_game")
          text = I18n.t("steam.status.playing", player: summary.name, game: game)
          banner = render_banner(summary, target_qq, game)

          ctx.reply do |msg|
            msg.at(target_qq)
            msg.text(" #{text}")
            msg.image_base64(banner.bytes) if banner
          end
        else
          state_text = state_label(summary.state)
          text = I18n.t("bot.steam_status.state_line", player: summary.name, state: state_text)

          ctx.reply do |msg|
            msg.at(target_qq)
            msg.text(" #{text}")
          end
        end
      end

      private def render_banner(
        summary : Steam::PlayerSummary,
        target_qq : String,
        game : String,
      ) : Media::RenderedImage?
        renderer = @renderer
        return nil unless renderer

        event = SteamWatcher::StatusChanged.new(
          steam_id: summary.steam_id,
          qq_id: target_qq,
          player_name: summary.name,
          current_game_id: summary.playing_game_id || "",
          current_game_name: game,
          avatar_url: summary.avatar_url,
          persona_state: summary.state || Steam::PersonaState::Online,
        )
        svg = SteamWatcher::StatusCard.from_event(event, @image_fetcher).to_s
        renderer.render(svg)
      rescue ex
        Bot::Log.warn(exception: ex) do
          "steam status command banner render failed; falling back to text (steam_id=#{summary.steam_id}, error=#{ex.class}: #{ex.message})"
        end
        nil
      end

      private def state_label(state : Steam::PersonaState?) : String
        key = case state
              when nil       then "unknown"
              when .offline? then "offline"
              when .online?  then "online"
              when .busy?    then "busy"
              when .away?    then "away"
              when .snooze?  then "snooze"
              else                "unknown"
              end
        I18n.t("bot.steam_status.states.#{key}")
      end
    end
  end
end
