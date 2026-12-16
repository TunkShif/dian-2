require "./cards"
require "./events"
require "./messages"

module SteamWatcher
  class StatusNotifier
    def initialize(
      @napcat : NapCat::Client = Dian.napcat_client,
      @renderer : Media::SvgRenderer? = nil,
      @image_fetcher : Media::ImageFetcher = Media::HTTPImageFetcher.new,
    )
    end

    def notify(event : StatusChanged) : Int32
      target_ids = GroupSetting.steam_status_target_ids
      if target_ids.empty?
        Log.info { "steam status notification skipped: no enabled groups (qq_id=#{event.qq_id}, game=#{event.game_label})" }
        return 0
      end

      banner = render_banner(event)
      sent_count = 0

      target_ids.each do |group_id|
        if send_group_notification(group_id, event, banner)
          sent_count += 1
        end
      end

      sent_count
    end

    private def send_group_notification(
      group_id : String,
      event : StatusChanged,
      banner : Media::RenderedImage?,
    ) : Bool
      member = @napcat.group_member_info(group_id, event.qq_id, no_cache: true)
      unless member
        Log.debug { "steam status notification skipped: member not in group (group_id=#{group_id}, qq_id=#{event.qq_id})" }
        return false
      end

      text = StatusMessage.new(member.display_name, event.game_label).to_s.strip
      message_id = if banner
                     @napcat.send_group_msg(group_id, [
                       NapCat::Segment::Text.new(text),
                       NapCat::Segment::Image.from_base64(banner.bytes),
                     ] of NapCat::Segment)
                   else
                     @napcat.send_group_msg(group_id, text)
                   end

      Log.info do
        "sent steam status notification (" \
        "group_id=#{group_id}, " \
        "qq_id=#{event.qq_id}, " \
        "game=#{event.game_label}, " \
        "banner=#{!banner.nil?}, " \
        "message_id=#{message_id})"
      end
      true
    rescue ex
      Log.warn(exception: ex) do
        "steam status notification failed (group_id=#{group_id}, qq_id=#{event.qq_id}, error=#{ex.class}: #{ex.message})"
      end
      false
    end

    private def render_banner(event : StatusChanged) : Media::RenderedImage?
      renderer = @renderer
      return nil unless renderer

      svg = StatusCard.from_event(event, @image_fetcher).to_s
      renderer.render(svg)
    rescue ex
      Log.warn(exception: ex) do
        "steam status banner render failed; falling back to text (steam_id=#{event.steam_id}, error=#{ex.class}: #{ex.message})"
      end
      nil
    end
  end
end
