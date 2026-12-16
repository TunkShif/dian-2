require "ecr"
require "./events"

module SteamWatcher
  struct StatusMessage
    def initialize(@display_name : String, @game_name : String)
    end

    ECR.def_to_s "#{__DIR__}/../../templates/notifications/status_changed.txt.ecr"
  end

  struct AchievementMessage
    def initialize(
      @display_name : String,
      @game_name : String,
      @achievements : Array(AchievementUnlocked::Item),
    )
    end

    ECR.def_to_s "#{__DIR__}/../../templates/notifications/achievement_unlocked.txt.ecr"
  end
end
