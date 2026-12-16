require "../steam/game_schema_cache"
require "./events"

module SteamWatcher
  class AchievementPoller
    DEFAULT_INTERVAL = 5.minutes

    @schema_cache : Steam::GameSchemaCache

    def initialize(
      @steam : Steam::Client = Dian.steam_client,
      schema_cache : Steam::GameSchemaCache? = nil,
      @locale : Steam::Locale = AchievementPoller.default_steam_locale,
      @interval : Time::Span = DEFAULT_INTERVAL,
      &on_achievement_unlocked : AchievementUnlocked ->
    )
      @schema_cache = schema_cache || Steam::GameSchemaCache.new(@steam)
      @on_achievement_unlocked = on_achievement_unlocked
      @stop_signal = Channel(Nil).new(1)
      @stopped = Atomic(Bool).new(false)
    end

    def initialize(
      @steam : Steam::Client = Dian.steam_client,
      schema_cache : Steam::GameSchemaCache? = nil,
      @locale : Steam::Locale = AchievementPoller.default_steam_locale,
      @interval : Time::Span = DEFAULT_INTERVAL,
      @on_achievement_unlocked : Proc(AchievementUnlocked, Nil) = ->(_event : AchievementUnlocked) { nil },
    )
      @schema_cache = schema_cache || Steam::GameSchemaCache.new(@steam)
      @stop_signal = Channel(Nil).new(1)
      @stopped = Atomic(Bool).new(false)
    end

    def start : self
      spawn(name: "steam-achievement-poller") { run_loop }
      self
    end

    def stop : Nil
      return unless @stopped.compare_and_set(false, true).last

      select
      when @stop_signal.send(nil)
      else
      end
    end

    def poll_once(now : Time = Time.utc) : Array(AchievementUnlocked)
      bindings = SteamPlayer.all.to_a
      if bindings.empty?
        Log.debug { "steam achievement poll skipped: no players configured" }
        return [] of AchievementUnlocked
      end

      bindings_by_steam_id = bindings.index_by(&.steam_id!)
      summaries = @steam.player_summaries(bindings_by_steam_id.keys)

      active_sessions = {} of {String, String} => Steam::PlayerSummary
      summaries.each do |summary|
        next unless summary.playing?
        next unless app_id = summary.playing_game_id
        active_sessions[{summary.steam_id, app_id}] = summary
      end

      snapshots_by_key = {} of {String, String} => AchievementSnapshot
      AchievementSnapshot.all.each do |snapshot|
        snapshots_by_key[{snapshot.steam_id!, snapshot.app_id!}] = snapshot
      end

      events = [] of AchievementUnlocked

      active_sessions.each do |key, summary|
        binding = bindings_by_steam_id[summary.steam_id]?
        next unless binding

        previous = snapshots_by_key[key]?
        if event = poll_active_session(previous, binding, summary, key[1], now)
          events << event
        end
      end

      snapshots_by_key.each do |key, snapshot|
        next if active_sessions.has_key?(key)

        if event = finalize_inactive_session(snapshot, now)
          events << event
        end
      end

      Log.debug do
        "steam achievement poll completed (" \
        "players=#{bindings.size}, " \
        "active_sessions=#{active_sessions.size}, " \
        "events=#{events.size})"
      end

      events.each { |event| @on_achievement_unlocked.call(event) }
      events
    rescue ex
      Log.warn(exception: ex) { "steam achievement poll failed (error=#{ex.class}: #{ex.message})" }
      [] of AchievementUnlocked
    end

    private def run_loop : Nil
      until @stopped.get
        poll_once
        select
        when @stop_signal.receive
          break
        when timeout(@interval)
        end
      end
    end

    private def poll_active_session(
      previous : AchievementSnapshot?,
      binding : SteamPlayer,
      summary : Steam::PlayerSummary,
      app_id : String,
      now : Time,
    ) : AchievementUnlocked?

      if previous && skip_state?(previous.completion_state!)
        previous.game_name = summary.playing_game_name
        previous.last_checked_at = now
        previous.save!
        return nil
      end

      achievements = @steam.player_achievements(summary.steam_id, app_id, @locale)
      current_unlocked = build_unlocked_map(achievements)
      next_state = completion_state_for(achievements)

      if previous.nil?
        AchievementSnapshot.create!(
          steam_id: summary.steam_id,
          qq_id: binding.qq_id!,
          app_id: app_id,
          game_name: summary.playing_game_name,
          unlocked_achievements: current_unlocked,
          completion_state: next_state,
          last_checked_at: now,
        )
        Log.info do
          "steam achievement baseline created (" \
          "steam_id=#{summary.steam_id}, " \
          "app_id=#{app_id}, " \
          "game=#{summary.playing_game_name || app_id}, " \
          "unlocked=#{current_unlocked.size})"
        end
        return nil
      end

      event = build_diff_event(
        previous: previous,
        current_unlocked: current_unlocked,
        player_name: summary.name,
        game_name: summary.playing_game_name || previous.game_name,
        changed_at: now,
      )

      previous.game_name = summary.playing_game_name
      previous.unlocked_achievements = current_unlocked
      previous.completion_state = next_state
      previous.last_checked_at = now
      previous.save!

      event
    rescue Steam::NoStatsError
      mark_no_stats(previous, binding, summary, app_id, now)
      nil
    rescue ex
      Log.warn(exception: ex) do
        "steam achievement session poll failed (steam_id=#{summary.steam_id}, app_id=#{summary.playing_game_id}, error=#{ex.class}: #{ex.message})"
      end
      nil
    end

    private def finalize_inactive_session(snapshot : AchievementSnapshot, now : Time) : AchievementUnlocked?
      if skip_state?(snapshot.completion_state!)
        snapshot.delete
        return nil
      end

      achievements = @steam.player_achievements(snapshot.steam_id!, snapshot.app_id!, @locale)
      current_unlocked = build_unlocked_map(achievements)

      event = build_diff_event(
        previous: snapshot,
        current_unlocked: current_unlocked,
        player_name: snapshot.steam_id!,
        game_name: snapshot.game_name,
        changed_at: now,
      )

      snapshot.delete
      event
    rescue Steam::NoStatsError
      snapshot.delete
      nil
    rescue ex
      Log.warn(exception: ex) do
        "steam achievement finalization failed (steam_id=#{snapshot.steam_id}, app_id=#{snapshot.app_id}, error=#{ex.class}: #{ex.message})"
      end
      nil
    end

    private def build_diff_event(
      previous : AchievementSnapshot,
      current_unlocked : AchievementSnapshot::UnlockedMap,
      player_name : String,
      game_name : String?,
      changed_at : Time,
    ) : AchievementUnlocked?
      previous_map = previous.unlocked_achievements || AchievementSnapshot::UnlockedMap.new
      new_unlocks = current_unlocked.entries.reject { |api_name, _| previous_map.has_key?(api_name) }
      return nil if new_unlocks.empty?

      sorted = new_unlocks.to_a.sort_by { |(_, entry)| entry.unlocked_at.try(&.to_unix) || 0_i64 }
      schema = @schema_cache.fetch(previous.app_id!, @locale)

      items = sorted.map do |(api_name, entry)|
        schema_ach = schema.try(&.achievements[api_name]?)
        AchievementUnlocked::Item.new(
          api_name: api_name,
          display_name: entry.display_name.try(&.presence) || schema_ach.try(&.display_name),
          description: entry.description.try(&.presence) || schema_ach.try(&.description),
          icon_url: schema_ach.try(&.icon_url),
          unlocked_at: entry.unlocked_at,
          hidden: schema_ach.try(&.hidden?) || false,
        )
      end

      event = AchievementUnlocked.new(
        steam_id: previous.steam_id!,
        qq_id: previous.qq_id!,
        player_name: player_name,
        app_id: previous.app_id!,
        game_name: game_name,
        changed_at: changed_at,
        achievements: items,
      )
      Log.info do
        "steam achievements unlocked (" \
        "steam_id=#{event.steam_id}, " \
        "qq_id=#{event.qq_id}, " \
        "game=#{event.game_label}, " \
        "count=#{event.achievements.size})"
      end
      event
    end

    private def mark_no_stats(
      previous : AchievementSnapshot?,
      binding : SteamPlayer,
      summary : Steam::PlayerSummary,
      app_id : String,
      now : Time,
    ) : Nil
      if previous
        previous.game_name = summary.playing_game_name
        previous.completion_state = AchievementSnapshot::CompletionState::NoStats
        previous.last_checked_at = now
        previous.save!
      else
        AchievementSnapshot.create!(
          steam_id: summary.steam_id,
          qq_id: binding.qq_id!,
          app_id: app_id,
          game_name: summary.playing_game_name,
          unlocked_achievements: AchievementSnapshot::UnlockedMap.new,
          completion_state: AchievementSnapshot::CompletionState::NoStats,
          last_checked_at: now,
        )
      end
    end

    private def build_unlocked_map(
      achievements : Array(Steam::PlayerAchievement),
    ) : AchievementSnapshot::UnlockedMap
      entries = {} of String => AchievementSnapshot::UnlockedEntry
      achievements.each do |ach|
        next unless ach.achieved?

        entries[ach.api_name] = AchievementSnapshot::UnlockedEntry.new(
          unlocked_at: ach.unlocked_at,
          display_name: ach.display_name,
          description: ach.description,
        )
      end
      AchievementSnapshot::UnlockedMap.new(entries)
    end

    private def completion_state_for(
      achievements : Array(Steam::PlayerAchievement),
    ) : AchievementSnapshot::CompletionState
      if !achievements.empty? && achievements.all?(&.achieved?)
        AchievementSnapshot::CompletionState::FullyUnlocked
      else
        AchievementSnapshot::CompletionState::Active
      end
    end

    private def skip_state?(state : AchievementSnapshot::CompletionState) : Bool
      state.no_stats? || state.fully_unlocked?
    end

    def self.default_steam_locale : Steam::Locale
      Marten.settings.i18n.default_locale == "zh" ? Steam::Locale::Zh : Steam::Locale::En
    end
  end
end
