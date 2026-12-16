require "./events"
require "./messages"

module SteamWatcher
  class AchievementNotifier
    BATCH_THRESHOLD = 3

    def initialize(@napcat : NapCat::Client = Dian.napcat_client)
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

      sent_count = 0

      target_ids.each do |group_id|
        sent_count += send_group_notification(group_id, event)
      end

      sent_count
    end

    private def send_group_notification(group_id : String, event : AchievementUnlocked) : Int32
      member = @napcat.group_member_info(group_id, event.qq_id, no_cache: true)
      unless member
        Log.debug do
          "steam achievement notification skipped: member not in group (group_id=#{group_id}, qq_id=#{event.qq_id})"
        end
        return 0
      end

      payloads = render_messages(member.display_name, event)
      sent = 0

      payloads.each do |text|
        @napcat.send_group_msg(group_id, text)
        sent += 1
      end

      Log.info do
        "sent steam achievement notification (" \
        "group_id=#{group_id}, " \
        "qq_id=#{event.qq_id}, " \
        "game=#{event.game_label}, " \
        "achievements=#{event.achievements.size}, " \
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
  end
end
