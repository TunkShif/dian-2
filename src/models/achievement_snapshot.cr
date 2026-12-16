require "json"

class AchievementSnapshot < Marten::Model
  enum CompletionState
    Active
    FullyUnlocked
    NoStats
    PrivateOrUnavailable
  end

  struct UnlockedEntry
    include JSON::Serializable

    getter unlocked_at : Time?
    getter display_name : String?
    getter description : String?

    def initialize(
      @unlocked_at : Time? = nil,
      @display_name : String? = nil,
      @description : String? = nil,
    )
    end
  end

  struct UnlockedMap
    include JSON::Serializable

    getter entries : Hash(String, UnlockedEntry)

    def initialize(@entries : Hash(String, UnlockedEntry) = {} of String => UnlockedEntry)
    end

    def has_key?(api_name : String) : Bool
      @entries.has_key?(api_name)
    end

    def [](api_name : String) : UnlockedEntry
      @entries[api_name]
    end

    def []?(api_name : String) : UnlockedEntry?
      @entries[api_name]?
    end

    def size : Int32
      @entries.size
    end

    def empty? : Bool
      @entries.empty?
    end
  end

  db_table :steam_achievement_snapshots

  field :id, :big_int, primary_key: true, auto: true
  field :steam_id, :string, max_size: 17
  field :qq_id, :string, max_size: 13
  field :app_id, :string, max_size: 32
  field :game_name, :string, max_size: 255, blank: true, null: true
  field :unlocked_achievements, :json, serializable: UnlockedMap, default: UnlockedMap.new
  field :completion_state, :enum, values: CompletionState, default: CompletionState::Active
  field :last_checked_at, :date_time, null: true
  with_timestamp_fields

  db_unique_constraint :unique_steam_player_app, [:steam_id, :app_id]
end
