require "json"

module Steam
  enum PersonaState
    Offline        = 0
    Online         = 1
    Busy           = 2
    Away           = 3
    Snooze         = 4
    LookingToTrade = 5
    LookingToPlay  = 6
  end

  # :nodoc:
  module BoolIntConverter
    def self.from_json(pull : JSON::PullParser) : Bool
      case pull.kind
      when .int?  then pull.read_int == 1
      when .bool? then pull.read_bool
      when .null?
        pull.read_null
        false
      else
        pull.skip
        false
      end
    end

    def self.to_json(value : Bool, json : JSON::Builder) : Nil
      json.number(value ? 1 : 0)
    end
  end

  # :nodoc:
  module OptionalEpochConverter
    def self.from_json(pull : JSON::PullParser) : Time?
      case pull.kind
      when .null?
        pull.read_null
        nil
      when .int?
        seconds = pull.read_int
        seconds > 0 ? Time.unix(seconds) : nil
      else
        pull.skip
        nil
      end
    end

    def self.to_json(value : Time?, json : JSON::Builder) : Nil
      value ? json.number(value.to_unix) : json.null
    end
  end

  # :nodoc:
  module StringifiedConverter
    def self.from_json(pull : JSON::PullParser) : String?
      case pull.kind
      when .null?
        pull.read_null
        nil
      when .string? then pull.read_string
      when .int?    then pull.read_int.to_s
      when .float?  then pull.read_float.to_s
      else
        pull.skip
        nil
      end
    end

    def self.to_json(value : String?, json : JSON::Builder) : Nil
      value ? json.string(value) : json.null
    end
  end

  # :nodoc:
  module PersonaStateConverter
    def self.from_json(pull : JSON::PullParser) : PersonaState?
      case pull.kind
      when .null?
        pull.read_null
        nil
      when .int?
        PersonaState.from_value?(pull.read_int.to_i)
      else
        pull.skip
        nil
      end
    end

    def self.to_json(value : PersonaState?, json : JSON::Builder) : Nil
      value ? json.number(value.value) : json.null
    end
  end

  struct PlayerSummary
    include JSON::Serializable

    @[JSON::Field(key: "steamid")]
    getter steam_id : String

    @[JSON::Field(key: "personaname")]
    getter name : String

    @[JSON::Field(key: "profileurl")]
    getter profile_url : String?

    @[JSON::Field(key: "avatarfull")]
    getter avatar_url : String?

    @[JSON::Field(key: "personastate", converter: Steam::PersonaStateConverter)]
    getter state : PersonaState?

    @[JSON::Field(key: "lastlogoff", converter: Steam::OptionalEpochConverter)]
    getter last_logoff : Time?

    @[JSON::Field(key: "timecreated", converter: Steam::OptionalEpochConverter)]
    getter created_at : Time?

    @[JSON::Field(key: "gameid", converter: Steam::StringifiedConverter)]
    getter playing_game_id : String?

    @[JSON::Field(key: "gameextrainfo")]
    getter playing_game_name : String?

    def initialize(
      @steam_id : String,
      @name : String,
      @profile_url : String? = nil,
      @avatar_url : String? = nil,
      @state : PersonaState? = nil,
      @last_logoff : Time? = nil,
      @created_at : Time? = nil,
      @playing_game_id : String? = nil,
      @playing_game_name : String? = nil,
    )
    end

    def playing? : Bool
      !@playing_game_id.try(&.presence).nil?
    end
  end

  struct PlayerAchievement
    include JSON::Serializable

    @[JSON::Field(key: "apiname")]
    getter api_name : String

    @[JSON::Field(key: "achieved", converter: Steam::BoolIntConverter)]
    getter? achieved : Bool = false

    @[JSON::Field(key: "unlocktime", converter: Steam::OptionalEpochConverter)]
    getter unlocked_at : Time?

    @[JSON::Field(key: "name")]
    getter display_name : String?

    getter description : String?

    def initialize(
      @api_name : String,
      @achieved : Bool = false,
      @unlocked_at : Time? = nil,
      @display_name : String? = nil,
      @description : String? = nil,
    )
    end
  end

  struct GameSchema
    struct Achievement
      include JSON::Serializable

      @[JSON::Field(key: "name")]
      getter api_name : String

      @[JSON::Field(key: "displayName")]
      getter display_name : String?

      getter description : String?

      @[JSON::Field(key: "hidden", converter: Steam::BoolIntConverter)]
      getter? hidden : Bool = false

      @[JSON::Field(key: "icon")]
      getter icon_url : String?

      @[JSON::Field(key: "icongray")]
      getter icon_gray_url : String?

      def initialize(
        @api_name : String,
        @display_name : String? = nil,
        @description : String? = nil,
        @hidden : Bool = false,
        @icon_url : String? = nil,
        @icon_gray_url : String? = nil,
      )
      end
    end

    getter app_id : String
    getter game_name : String
    getter game_version : String?
    getter achievements : Hash(String, Achievement)

    def initialize(
      @app_id : String,
      @game_name : String,
      @game_version : String? = nil,
      @achievements : Hash(String, Achievement) = {} of String => Achievement,
    )
    end
  end
end
