require "ecr"
require "html"
require "./events"

module SteamWatcher
  struct StatusCard
    getter player_name : String
    getter game_name : String
    getter avatar_href : String
    getter status_bar_color : String

    def initialize(
      @player_name : String,
      @game_name : String,
      @avatar_href : String = Media::TRANSPARENT_DATA_URI,
      @status_bar_color : String = "#66c0f4",
    )
    end

    def self.from_event(
      event : StatusChanged,
      image_fetcher : Media::ImageFetcher = Media::HTTPImageFetcher.new,
    ) : self
      new(
        player_name: event.player_name.strip.presence || I18n.t("steam.cards.default_player"),
        game_name: event.game_label.strip.presence || I18n.t("steam.cards.default_game"),
        avatar_href: image_fetcher.fetch_data_uri(event.avatar_url),
        status_bar_color: state_color(event.persona_state),
      )
    end

    def self.state_color(state : Steam::PersonaState) : String
      case state
      when .online?  then "#66c0f4"
      when .busy?    then "#e46c5a"
      when .away?    then "#f0b84b"
      when .snooze?  then "#8c7bd8"
      when .offline? then "#49515e"
      else                "#66c0f4"
      end
    end

    ECR.def_to_s "#{__DIR__}/../../templates/banners/status_card.svg.ecr"
  end

  struct AchievementCard
    getter player_name : String
    getter game_name : String
    getter achievement_name : String
    getter icon_href : String

    def initialize(
      @player_name : String,
      @game_name : String,
      @achievement_name : String,
      @icon_href : String = Media::TRANSPARENT_DATA_URI,
    )
    end

    def self.from_event(
      event : AchievementUnlocked,
      achievement : AchievementUnlocked::Item,
      image_fetcher : Media::ImageFetcher = Media::HTTPImageFetcher.new,
    ) : self
      new(
        player_name: event.player_name.strip.presence || I18n.t("steam.cards.default_player"),
        game_name: event.game_label.strip.presence || I18n.t("steam.cards.default_game"),
        achievement_name: achievement.display_name.try(&.strip.presence) || achievement.api_name,
        icon_href: image_fetcher.fetch_data_uri(achievement.icon_url),
      )
    end

    ECR.def_to_s "#{__DIR__}/../../templates/banners/achievement_card.svg.ecr"
  end
end
