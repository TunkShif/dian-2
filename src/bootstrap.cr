module Dian
  module Bootstrap
    Log = ::Log.for("dian.bootstrap")

    @@status_channel = Channel(SteamWatcher::StatusChanged).new(32)
    @@achievement_channel = Channel(SteamWatcher::AchievementUnlocked).new(32)
    @@status_poller : SteamWatcher::StatusPoller? = nil
    @@achievement_poller : SteamWatcher::AchievementPoller? = nil

    def self.start(
      steam : Steam::Client = Dian.steam_client,
      napcat : NapCat::Client = Dian.napcat_client,
      renderer : Media::SvgRenderer = Media::ResvgRenderer.new,
      image_fetcher : Media::ImageFetcher = Media::HTTPImageFetcher.new,
    ) : Nil
      @@status_channel = Channel(SteamWatcher::StatusChanged).new(32) if @@status_channel.closed?
      @@achievement_channel = Channel(SteamWatcher::AchievementUnlocked).new(32) if @@achievement_channel.closed?
      status_channel = @@status_channel
      achievement_channel = @@achievement_channel

      status_notifier = SteamWatcher::StatusNotifier.new(napcat, renderer: renderer, image_fetcher: image_fetcher)
      achievement_notifier = SteamWatcher::AchievementNotifier.new(napcat, renderer: renderer, image_fetcher: image_fetcher)

      spawn(name: "steam-status-notifier") do
        while event = status_channel.receive?
          status_notifier.notify(event)
        end
      end

      spawn(name: "steam-achievement-notifier") do
        while event = achievement_channel.receive?
          achievement_notifier.notify(event)
        end
      end

      if !Marten.settings.dian.steam_api_key.empty?
        status_poller = SteamWatcher::StatusPoller.new(steam) do |event|
          status_channel.send(event) unless status_channel.closed?
        end
        achievement_poller = SteamWatcher::AchievementPoller.new(steam) do |event|
          achievement_channel.send(event) unless achievement_channel.closed?
        end

        @@status_poller = status_poller.start
        @@achievement_poller = achievement_poller.start
        Log.info do
          "steam watchers started (" \
          "players=#{SteamPlayer.all.count}, " \
          "status_groups=#{GroupSetting.steam_status_target_ids.size}, " \
          "achievement_groups=#{GroupSetting.steam_achievements_target_ids.size})"
        end
      else
        Log.warn { "STEAM_API_KEY is empty; steam watchers not started" }
      end
    end

    def self.stop : Nil
      Log.info { "stopping background workers" }
      @@status_poller.try(&.stop)
      @@achievement_poller.try(&.stop)
      @@status_channel.close
      @@achievement_channel.close
      @@status_poller = nil
      @@achievement_poller = nil
    end
  end
end
