module SteamWatcher
  Log = ::Log.for("dian.steam_watcher")

  struct StatusChanged
    getter steam_id : String
    getter qq_id : String
    getter player_name : String
    getter previous_game_id : String?
    getter previous_game_name : String?
    getter current_game_id : String
    getter current_game_name : String?
    getter avatar_url : String?
    getter persona_state : Steam::PersonaState
    getter changed_at : Time

    def initialize(
      @steam_id : String,
      @qq_id : String,
      @player_name : String,
      @current_game_id : String,
      @current_game_name : String? = nil,
      @previous_game_id : String? = nil,
      @previous_game_name : String? = nil,
      @avatar_url : String? = nil,
      @persona_state : Steam::PersonaState = Steam::PersonaState::Online,
      @changed_at : Time = Time.utc,
    )
    end

    def game_label : String
      @current_game_name.try(&.strip.presence) || @current_game_id
    end
  end

  struct AchievementUnlocked
    struct Item
      getter api_name : String
      getter display_name : String?
      getter description : String?
      getter icon_url : String?
      getter unlocked_at : Time?
      getter? hidden : Bool

      def initialize(
        @api_name : String,
        @display_name : String? = nil,
        @description : String? = nil,
        @icon_url : String? = nil,
        @unlocked_at : Time? = nil,
        @hidden : Bool = false,
      )
      end

      def label : String
        name = @display_name.try(&.strip.presence) || @api_name
        @hidden ? "#{I18n.t("steam.achievements.hidden_badge")} #{name}" : name
      end

      def clean_description : String?
        @description.try(&.strip.presence)
      end
    end

    getter steam_id : String
    getter qq_id : String
    getter player_name : String
    getter app_id : String
    getter game_name : String?
    getter changed_at : Time
    getter achievements : Array(Item)

    def initialize(
      @steam_id : String,
      @qq_id : String,
      @player_name : String,
      @app_id : String,
      @achievements : Array(Item),
      @game_name : String? = nil,
      @changed_at : Time = Time.utc,
    )
    end

    def game_label : String
      @game_name.try(&.strip.presence) || @app_id
    end
  end
end
