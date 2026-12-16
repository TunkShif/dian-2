require "http/client"
require "json"
require "log"
require "uri"

module Steam
  class HTTPClient
    include Client

    NO_STATS_ERROR = "Requested app has no stats"

    # :nodoc:
    struct SummariesEnvelope
      include JSON::Serializable

      struct Body
        include JSON::Serializable
        getter players : Array(PlayerSummary) = [] of PlayerSummary
      end

      getter response : Body
    end

    # :nodoc:
    struct AchievementsEnvelope
      include JSON::Serializable

      struct PlayerStats
        include JSON::Serializable

        @[JSON::Field(key: "steamID")]
        getter steam_id : String?

        @[JSON::Field(key: "gameName")]
        getter game_name : String?

        getter? success : Bool = false
        getter achievements : Array(PlayerAchievement) = [] of PlayerAchievement
        getter error : String?
      end

      getter playerstats : PlayerStats
    end

    # :nodoc:
    struct SchemaEnvelope
      include JSON::Serializable

      struct AvailableGameStats
        include JSON::Serializable
        getter achievements : Array(GameSchema::Achievement) = [] of GameSchema::Achievement
      end

      struct Game
        include JSON::Serializable

        @[JSON::Field(key: "gameName")]
        getter game_name : String = ""

        @[JSON::Field(key: "gameVersion", converter: Steam::StringifiedConverter)]
        getter game_version : String?

        @[JSON::Field(key: "availableGameStats")]
        getter available_game_stats : AvailableGameStats?
      end

      getter game : Game?
    end

    def initialize(
      @api_key : String,
      endpoint : String = DEFAULT_ENDPOINT,
      @connect_timeout : Time::Span = 5.seconds,
      @read_timeout : Time::Span = 10.seconds,
    )
      @base_uri = URI.parse(endpoint.rchop('/'))
    end

    def player_summaries(steam_ids : Enumerable(String)) : Array(PlayerSummary)
      ids = steam_ids.to_a
      return [] of PlayerSummary if ids.empty?

      envelope = request(
        SummariesEnvelope,
        "/ISteamUser/GetPlayerSummaries/v0002/",
        {"steamids" => ids.join(",")},
        operation: "player_summaries",
      )
      envelope.response.players
    end

    def player_achievements(steam_id : String, app_id : String, locale : Locale = :en) : Array(PlayerAchievement)
      envelope = request(
        AchievementsEnvelope,
        "/ISteamUserStats/GetPlayerAchievements/v0001/",
        {
          "steamid" => steam_id,
          "appid"   => app_id,
          "l"       => locale.to_steam_param,
        },
        operation: "player_achievements",
        allow_400_json: true,
      )

      stats = envelope.playerstats
      return stats.achievements if stats.success?

      if stats.error == NO_STATS_ERROR
        raise NoStatsError.new(NO_STATS_ERROR)
      end

      raise APIError.new(stats.error || "Steam GetPlayerAchievements failed")
    end

    def game_schema(app_id : String, locale : Locale = :en) : GameSchema
      envelope = request(
        SchemaEnvelope,
        "/ISteamUserStats/GetSchemaForGame/v0002/",
        {
          "appid"  => app_id,
          "format" => "json",
          "l"      => locale.to_steam_param,
        },
        operation: "game_schema",
      )

      game = envelope.game || raise APIError.new("Missing game schema in Steam response for app #{app_id}")
      achievements = {} of String => GameSchema::Achievement
      game.available_game_stats.try(&.achievements).try(&.each do |ach|
        achievements[ach.api_name] = ach
      end)

      GameSchema.new(
        app_id: app_id,
        game_name: game.game_name,
        game_version: game.game_version,
        achievements: achievements,
      )
    end

    private def request(
      type : T.class,
      path : String,
      params : Hash(String, String),
      *,
      operation : String,
      allow_400_json : Bool = false,
    ) : T forall T
      query = URI::Params.encode(params.merge({"key" => @api_key}))
      request_path = "#{@base_uri.path.rchop('/')}#{path}?#{query}"
      headers = HTTP::Headers{"Accept" => "application/json"}

      http = HTTP::Client.new(@base_uri)
      http.connect_timeout = @connect_timeout
      http.read_timeout = @read_timeout

      response = begin
        http.get(request_path, headers: headers)
      ensure
        http.close
      end

      unless response.success? || (allow_400_json && response.status_code == 400)
        raise HTTPError.new(response.status_code, response.body)
      end

      type.from_json(response.body)
    rescue ex
      Log.warn(exception: ex) { "steam api request failed (operation=#{operation}, error=#{ex.class}: #{ex.message})" }
      raise ex
    end
  end
end
