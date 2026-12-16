module SteamWatcher
  class PlaySessionTracker
    struct OpenSession
      getter qq_id : String
      getter steam_id : String
      getter app_id : String
      getter game_name : String?
      getter player_display_name : String?
      getter started_at : Time
      getter last_seen_at : Time

      def initialize(
        @qq_id : String,
        @steam_id : String,
        @app_id : String,
        @game_name : String?,
        @player_display_name : String?,
        @started_at : Time,
        last_seen_at : Time? = nil,
      )
        @last_seen_at = last_seen_at || @started_at
      end

      def touch(seen_at : Time) : self
        OpenSession.new(
          qq_id: @qq_id,
          steam_id: @steam_id,
          app_id: @app_id,
          game_name: @game_name,
          player_display_name: @player_display_name,
          started_at: @started_at,
          last_seen_at: seen_at,
        )
      end
    end

    struct FinalizedSession
      getter qq_id : String
      getter steam_id : String
      getter app_id : String
      getter game_name : String?
      getter player_display_name : String?
      getter started_at : Time
      getter ended_at : Time
      getter duration_seconds : Int32
      getter end_reason : PlaySession::EndReason

      def initialize(
        @qq_id : String,
        @steam_id : String,
        @app_id : String,
        @game_name : String?,
        @player_display_name : String?,
        @started_at : Time,
        @ended_at : Time,
        @duration_seconds : Int32,
        @end_reason : PlaySession::EndReason,
      )
      end

      def to_model : PlaySession
        PlaySession.new(
          qq_id: @qq_id,
          steam_id: @steam_id,
          app_id: @app_id,
          game_name: @game_name,
          player_display_name: @player_display_name,
          started_at: @started_at,
          ended_at: @ended_at,
          duration_seconds: @duration_seconds,
          session_end_reason: @end_reason,
        )
      end
    end

    getter open_sessions : Hash(String, OpenSession)

    def initialize
      @open_sessions = {} of String => OpenSession
    end

    def track(
      previous : Steam::PlayerSummary?,
      current : Steam::PlayerSummary,
      binding : SteamPlayer?,
      changed_at : Time,
    ) : FinalizedSession?
      return nil unless binding

      if previous.nil?
        open_session(current, binding, changed_at) if current.playing?
        return nil
      end

      if !previous.playing? && current.playing?
        open_session(current, binding, changed_at)
        nil
      elsif previous.playing? && same_game?(previous, current)
        if existing = @open_sessions[current.steam_id]?
          @open_sessions[current.steam_id] = existing.touch(changed_at)
        end
        nil
      elsif previous.playing? && current.playing?
        finalized = finalize_session(current.steam_id, changed_at, PlaySession::EndReason::Switched)
        open_session(current, binding, changed_at)
        finalized
      elsif previous.playing?
        finalize_session(current.steam_id, changed_at, PlaySession::EndReason::Stopped)
      else
        nil
      end
    end

    private def open_session(
      current : Steam::PlayerSummary,
      binding : SteamPlayer,
      changed_at : Time,
    ) : Nil
      app_id = current.playing_game_id
      return unless app_id

      @open_sessions[current.steam_id] = OpenSession.new(
        qq_id: binding.qq_id!,
        steam_id: current.steam_id,
        app_id: app_id,
        game_name: current.playing_game_name,
        player_display_name: binding.display_name.try(&.presence) || current.name,
        started_at: changed_at,
      )
    end

    private def finalize_session(
      steam_id : String,
      ended_at : Time,
      reason : PlaySession::EndReason,
    ) : FinalizedSession?
      session = @open_sessions.delete(steam_id)
      return nil unless session

      duration = (ended_at - session.started_at).total_seconds.to_i
      FinalizedSession.new(
        qq_id: session.qq_id,
        steam_id: session.steam_id,
        app_id: session.app_id,
        game_name: session.game_name,
        player_display_name: session.player_display_name,
        started_at: session.started_at,
        ended_at: ended_at,
        duration_seconds: Math.max(duration, 0),
        end_reason: reason,
      )
    end

    private def same_game?(previous : Steam::PlayerSummary, current : Steam::PlayerSummary) : Bool
      previous.playing_game_id == current.playing_game_id
    end
  end
end
