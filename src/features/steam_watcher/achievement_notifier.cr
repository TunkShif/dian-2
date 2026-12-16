require "./cards"
require "./events"
require "./messages"

module SteamWatcher
  class AchievementNotifier
    BATCH_THRESHOLD = 3

    def initialize(
      @napcat : NapCat::Client = Dian.napcat_client,
      @renderer : Media::SvgRenderer? = nil,
      @image_fetcher : Media::ImageFetcher = Media::HTTPImageFetcher.new,
    )
    end

    def notify(event : AchievementUnlocked) : Int32
      return 0 if event.achievements.empty?

      target_ids = GroupSetting.steam_achievements_target_ids
      if target_ids.empty?
        Log.info do
          "steam achievement notification skipped: no enabled groups (" \
          "qq_id=#{event.qq_id}, game=#{event.game_label}, count=#{event.achievements.size})"
        end
        return 0
      end

      banners = render_banners(event)
      sent_count = 0

      target_ids.each do |group_id|
        sent_count += send_group_notification(group_id, event, banners)
      end

      sent_count
    end

    private def send_group_notification(
      group_id : String,
      event : AchievementUnlocked,
      banners : Array(Media::RenderedImage?),
    ) : Int32
      member = @napcat.group_member_info(group_id, event.qq_id, no_cache: true)
      unless member
        Log.debug do
          "steam achievement notification skipped: member not in group (group_id=#{group_id}, qq_id=#{event.qq_id})"
        end
        return 0
      end

      texts = render_messages(member.display_name, event)
      sent = 0

      texts.each_with_index do |text, idx|
        banner = banners[idx]?
        if banner
          @napcat.send_group_msg(group_id, [
            NapCat::Segment::Text.new(text),
            NapCat::Segment::Image.from_base64(banner.bytes),
          ] of NapCat::Segment)
        else
          @napcat.send_group_msg(group_id, text)
        end
        sent += 1
      end

      Log.info do
        "sent steam achievement notification (" \
        "group_id=#{group_id}, " \
        "qq_id=#{event.qq_id}, " \
        "game=#{event.game_label}, " \
        "achievements=#{event.achievements.size}, " \
        "banners=#{banners.compact.size}, " \
        "messages=#{sent})"
      end

      sent
    rescue ex
      Log.warn(exception: ex) do
        "steam achievement notification failed (group_id=#{group_id}, qq_id=#{event.qq_id}, error=#{ex.class}: #{ex.message})"
      end
      0
    end

    private def render_messages(display_name : String, event : AchievementUnlocked) : Array(String)
      if event.achievements.size >= BATCH_THRESHOLD
        [AchievementMessage.new(display_name, event.game_label, event.achievements).to_s.strip]
      else
        event.achievements.map do |ach|
          AchievementMessage.new(display_name, event.game_label, [ach]).to_s.strip
        end
      end
    end

    private def render_banners(event : AchievementUnlocked) : Array(Media::RenderedImage?)
      renderer = @renderer
      return [] of Media::RenderedImage? unless renderer

      targets = if event.achievements.size >= BATCH_THRESHOLD
                  [event.achievements.first]
                else
                  event.achievements
                end

      targets.map do |ach|
        begin
          svg = AchievementCard.from_event(event, ach, @image_fetcher).to_s
          renderer.render(svg)
        rescue ex
          Log.warn(exception: ex) do
            "steam achievement banner render failed; falling back to text (" \
            "steam_id=#{event.steam_id}, achievement=#{ach.api_name}, error=#{ex.class}: #{ex.message})"
          end
          nil
        end
      end
    end
  end
end
