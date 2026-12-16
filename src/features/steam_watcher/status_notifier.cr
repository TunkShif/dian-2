require "./events"
require "./messages"

module SteamWatcher
  class StatusNotifier
    def initialize(@napcat : NapCat::Client = Dian.napcat_client)
    end

    def notify(event : StatusChanged) : Int32
      sent_count = 0

      GroupSetting.steam_status_target_ids.each do |group_id|
        if send_group_notification(group_id, event)
          sent_count += 1
        end
      end

      sent_count
    end

    private def send_group_notification(group_id : String, event : StatusChanged) : Bool
      member = @napcat.group_member_info(group_id, event.qq_id, no_cache: true)
      return false unless member

      text = StatusMessage.new(member.display_name, event.game_label).to_s.strip
      @napcat.send_group_msg(group_id, text)
      true
    rescue ex
      Log.warn(exception: ex) do
        "steam status notification failed (group_id=#{group_id}, qq_id=#{event.qq_id})"
      end
      false
    end
  end
end
