require "./events"
require "./messages"

module SteamWatcher
  class StatusNotifier
    def initialize(@napcat : NapCat::Client = Dian.napcat_client)
    end

    def notify(event : StatusChanged) : Int32
      target_ids = GroupSetting.steam_status_target_ids
      if target_ids.empty?
        Log.info { "steam status notification skipped: no enabled groups (qq_id=#{event.qq_id}, game=#{event.game_label})" }
        return 0
      end

      sent_count = 0

      target_ids.each do |group_id|
        if send_group_notification(group_id, event)
          sent_count += 1
        end
      end

      sent_count
    end

    private def send_group_notification(group_id : String, event : StatusChanged) : Bool
      member = @napcat.group_member_info(group_id, event.qq_id, no_cache: true)
      unless member
        Log.debug { "steam status notification skipped: member not in group (group_id=#{group_id}, qq_id=#{event.qq_id})" }
        return false
      end

      text = StatusMessage.new(member.display_name, event.game_label).to_s.strip
      message_id = @napcat.send_group_msg(group_id, text)
      Log.info do
        "sent steam status notification (" \
        "group_id=#{group_id}, " \
        "qq_id=#{event.qq_id}, " \
        "game=#{event.game_label}, " \
        "message_id=#{message_id})"
      end
      true
    rescue ex
      Log.warn(exception: ex) do
        "steam status notification failed (group_id=#{group_id}, qq_id=#{event.qq_id}, error=#{ex.class}: #{ex.message})"
      end
      false
    end
  end
end
