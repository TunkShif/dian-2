require "./events"
require "./play_session_tracker"

module SteamWatcher
  class StatusPoller
    DEFAULT_INTERVAL = 10.minutes

    def initialize(
      @steam : Steam::Client = Dian.steam_client,
      @interval : Time::Span = DEFAULT_INTERVAL,
      &on_status_changed : StatusChanged ->
    )
      @on_status_changed = on_status_changed
      @snapshots = {} of String => Steam::PlayerSummary
      @session_tracker = PlaySessionTracker.new
      @stop_signal = Channel(Nil).new(1)
      @stopped = Atomic(Bool).new(false)
    end

    def initialize(
      @steam : Steam::Client = Dian.steam_client,
      @interval : Time::Span = DEFAULT_INTERVAL,
      @on_status_changed : Proc(StatusChanged, Nil) = ->(_event : StatusChanged) { nil },
    )
      @snapshots = {} of String => Steam::PlayerSummary
      @session_tracker = PlaySessionTracker.new
      @stop_signal = Channel(Nil).new(1)
      @stopped = Atomic(Bool).new(false)
    end

    def start : self
      spawn(name: "steam-status-poller") { run_loop }
      self
    end

    def stop : Nil
      return unless @stopped.compare_and_set(false, true).last

      select
      when @stop_signal.send(nil)
      else
      end
    end

    def poll_once(now : Time = Time.utc) : Array(StatusChanged)
      bindings = SteamPlayer.all.to_a
      if bindings.empty?
        Log.debug { "steam status poll skipped: no players configured" }
        return [] of StatusChanged
      end

      bindings_by_steam_id = bindings.index_by(&.steam_id!)
      steam_ids = bindings_by_steam_id.keys

      summaries = @steam.player_summaries(steam_ids)
      events = [] of StatusChanged

      summaries.each do |current|
        previous = @snapshots[current.steam_id]?
        binding = bindings_by_steam_id[current.steam_id]?

        if finalized = @session_tracker.track(previous, current, binding, now)
          finalized.to_model.save!
          Log.info do
            "play session recorded (" \
            "steam_id=#{finalized.steam_id}, " \
            "game=#{finalized.game_name || finalized.app_id}, " \
            "duration=#{finalized.duration_seconds}s, " \
            "reason=#{finalized.end_reason})"
          end
        end

        if binding && (current_game_id = current.playing_game_id) && playing_changed?(previous, current)
          event = StatusChanged.new(
            steam_id: current.steam_id,
            qq_id: binding.qq_id!,
            player_name: current.name,
            previous_game_id: previous.try(&.playing_game_id),
            previous_game_name: previous.try(&.playing_game_name),
            current_game_id: current_game_id,
            current_game_name: current.playing_game_name,
            avatar_url: current.avatar_url,
            persona_state: current.state || Steam::PersonaState::Online,
            changed_at: now,
          )
          Log.info do
            "steam status changed (" \
            "steam_id=#{event.steam_id}, " \
            "qq_id=#{event.qq_id}, " \
            "player=#{event.player_name}, " \
            "game=#{event.game_label})"
          end
          events << event
        end

        @snapshots[current.steam_id] = current
      end

      Log.debug do
        "steam status poll completed (players=#{bindings.size}, summaries=#{summaries.size}, events=#{events.size})"
      end

      events.each { |event| @on_status_changed.call(event) }
      events
    rescue ex
      Log.warn(exception: ex) { "steam status poll failed (error=#{ex.class}: #{ex.message})" }
      [] of StatusChanged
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

    private def playing_changed?(
      previous : Steam::PlayerSummary?,
      current : Steam::PlayerSummary,
    ) : Bool
      return false unless previous
      return false unless current.playing?

      previous.playing_game_id != current.playing_game_id
    end
  end
end
