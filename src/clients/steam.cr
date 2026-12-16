require "log"
require "./steam/models"

module Steam
  Log = ::Log.for("steam.client")

  DEFAULT_ENDPOINT = "https://api.steampowered.com"

  class Error < Exception
  end

  class HTTPError < Error
    getter status_code : Int32
    getter body : String

    def initialize(@status_code : Int32, @body : String, message : String? = nil)
      super(message || "Steam HTTP error (#{@status_code})")
    end
  end

  class APIError < Error
  end

  class NoStatsError < APIError
  end

  enum Locale
    En
    Zh

    def to_steam_param : String
      case self
      when .zh? then "schinese"
      else           "english"
      end
    end
  end

  module Client
    abstract def player_summaries(steam_ids : Enumerable(String)) : Array(PlayerSummary)
    abstract def player_achievements(steam_id : String, app_id : String, locale : Locale = :en) : Array(PlayerAchievement)
    abstract def game_schema(app_id : String, locale : Locale = :en) : GameSchema

    def player_summary(steam_id : String) : PlayerSummary?
      player_summaries([steam_id]).first?
    end
  end
end

require "./steam/http_client"
