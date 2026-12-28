module Dian
  module Bootstrap
    Log = ::Log.for("dian.bootstrap")

    @@status_channel = Channel(SteamWatcher::StatusChanged).new(32)
    @@achievement_channel = Channel(SteamWatcher::AchievementUnlocked).new(32)
    @@status_poller : SteamWatcher::StatusPoller? = nil
    @@achievement_poller : SteamWatcher::AchievementPoller? = nil
    @@event_stream : NapCat::EventStream? = nil
    @@dispatcher : Bot::Dispatcher? = nil
    @@thread_append : Bot::Commands::ThreadAppend? = nil
    @@thread_quiz : Bot::Commands::ThreadQuiz? = nil
    @@on_this_day_scheduler : Archive::OnThisDayScheduler? = nil

    def self.start(
      steam : Steam::Client = Dian.steam_client,
      napcat : NapCat::Client = Dian.napcat_client,
      renderer : Media::SvgRenderer = Dian.svg_renderer,
      image_fetcher : Media::ImageFetcher = Dian.image_fetcher,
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

      start_bot(steam, napcat, renderer, image_fetcher)
    end

    def self.stop : Nil
      Log.info { "stopping background workers" }
      @@event_stream.try(&.stop)
      @@dispatcher.try(&.stop)
      @@thread_append.try(&.stop)
      @@thread_quiz.try(&.stop)
      @@on_this_day_scheduler.try(&.stop)
      @@status_poller.try(&.stop)
      @@achievement_poller.try(&.stop)
      @@status_channel.close
      @@achievement_channel.close
      @@event_stream = nil
      @@dispatcher = nil
      @@thread_append = nil
      @@thread_quiz = nil
      @@on_this_day_scheduler = nil
      @@status_poller = nil
      @@achievement_poller = nil
    end

    private def self.start_bot(
      steam : Steam::Client,
      napcat : NapCat::Client,
      renderer : Media::SvgRenderer,
      image_fetcher : Media::ImageFetcher,
    ) : Nil
      ws_url = Marten.settings.dian.napcat_ws_url
      if ws_url.empty?
        Log.warn { "NAPCAT_WS_URL is empty; bot command dispatcher not started" }
        return
      end

      archive_service = Archive::Service.new(napcat: napcat)
      archive_presenter = Archive::Presenter.new
      thread_append = Bot::Commands::ThreadAppend.new(service: archive_service)
      thread_quiz = Bot::Commands::ThreadQuiz.new(service: archive_service)
      @@thread_append = thread_append
      @@thread_quiz = thread_quiz

      pending_transactions = [thread_append] of Bot::PendingTransaction

      commands = [
        Bot::Commands::Help.new,
        Bot::Commands::Confirm.new(transactions: pending_transactions),
        Bot::Commands::Cancel.new(transactions: pending_transactions),
        Bot::Commands::ThreadSave.new(service: archive_service),
        Bot::Commands::ThreadRandom.new(service: archive_service, presenter: archive_presenter),
        Bot::Commands::ThreadPic.new(service: archive_service, presenter: archive_presenter),
        Bot::Commands::ThreadVoice.new(service: archive_service, presenter: archive_presenter),
        Bot::Commands::ThreadSearch.new(service: archive_service, presenter: archive_presenter),
        Bot::Commands::ThreadToday.new(service: archive_service, presenter: archive_presenter),
        thread_quiz,
        Bot::Commands::SteamStatus.new(steam: steam, renderer: renderer, image_fetcher: image_fetcher),
        Bot::Commands::SteamBind.new(steam: steam),
        Bot::Commands::SteamUnbind.new,
        Bot::Commands::SteamList.new,
        Bot::Commands::Notify.new,
        Bot::Commands::GroupLink.new,
        Bot::Commands::GroupUnlink.new,
        Bot::Commands::GroupCluster.new,
      ] of Bot::Command
      commands.concat(thread_append.commands)

      router = Bot::Router.new(commands)

      dispatcher = Bot::Dispatcher.new(
        router: router,
        napcat: napcat,
        interceptors: [thread_quiz] of Bot::MessageInterceptor,
      )
      @@dispatcher = dispatcher
      stream = NapCat::EventStream.new(ws_url, token: Marten.settings.dian.napcat_token).start
      @@event_stream = stream

      spawn(name: "bot-event-consumer") do
        dispatcher.run(stream.events)
      end

      settings = Marten.settings.dian
      @@on_this_day_scheduler = Archive::OnThisDayScheduler.new(
        service: archive_service,
        presenter: archive_presenter,
        napcat: napcat,
        hour: settings.on_this_day_hour,
        minute: settings.on_this_day_minute,
      ).start

      Log.info do
        "bot command dispatcher started (commands=#{router.commands.map(&.name).join(",")})"
      end
    end
  end
end
