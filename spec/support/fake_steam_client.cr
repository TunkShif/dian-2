require "json"

class FakeSteamClient
  include Steam::Client

  getter summaries = {} of String => Steam::PlayerSummary
  getter achievements = {} of {String, String} => Array(Steam::PlayerAchievement)
  getter no_stats_apps = Set(String).new
  getter schemas = {} of String => Steam::GameSchema

  def add_summary(summary : Steam::PlayerSummary) : self
    @summaries[summary.steam_id] = summary
    self
  end

  def load_summaries_fixture(relative_path : String) : self
    raw = JSON.parse(SpecFixtures.read(relative_path))
    raw["response"]["players"].as_a.each do |node|
      add_summary(Steam::PlayerSummary.from_json(node.to_json))
    end
    self
  end

  def set_achievements(steam_id : String, app_id : String, list : Array(Steam::PlayerAchievement)) : self
    @achievements[{steam_id, app_id}] = list
    self
  end

  def load_achievements_fixture(steam_id : String, app_id : String, relative_path : String) : self
    raw = JSON.parse(SpecFixtures.read(relative_path))
    stats = raw["playerstats"]
    if stats["success"].as_bool
      list = stats["achievements"].as_a.map { |node| Steam::PlayerAchievement.from_json(node.to_json) }
      set_achievements(steam_id, app_id, list)
    elsif stats["error"]?.try(&.as_s?) == Steam::HTTPClient::NO_STATS_ERROR
      @no_stats_apps.add(app_id)
    end
    self
  end

  def add_schema(schema : Steam::GameSchema) : self
    @schemas[schema.app_id] = schema
    self
  end

  def load_schema_fixture(app_id : String, relative_path : String) : self
    raw = JSON.parse(SpecFixtures.read(relative_path))
    game = raw["game"]
    achievements = {} of String => Steam::GameSchema::Achievement
    game["availableGameStats"]?.try(&.["achievements"]?).try(&.as_a?).try(&.each do |node|
      ach = Steam::GameSchema::Achievement.from_json(node.to_json)
      achievements[ach.api_name] = ach
    end)

    add_schema(Steam::GameSchema.new(
      app_id: app_id,
      game_name: game["gameName"].as_s,
      game_version: game["gameVersion"]?.try(&.raw.to_s),
      achievements: achievements,
    ))
  end

  def player_summaries(steam_ids : Enumerable(String)) : Array(Steam::PlayerSummary)
    steam_ids.compact_map { |id| @summaries[id]? }
  end

  def player_achievements(steam_id : String, app_id : String, locale : Steam::Locale = :en) : Array(Steam::PlayerAchievement)
    raise Steam::NoStatsError.new(Steam::HTTPClient::NO_STATS_ERROR) if @no_stats_apps.includes?(app_id)

    @achievements.fetch({steam_id, app_id}) { [] of Steam::PlayerAchievement }
  end

  def game_schema(app_id : String, locale : Steam::Locale = :en) : Steam::GameSchema
    @schemas.fetch(app_id) { raise Steam::APIError.new("Missing fake schema for app #{app_id}") }
  end
end
