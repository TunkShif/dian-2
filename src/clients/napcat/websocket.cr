require "http/web_socket"
require "uri"

module NapCat
  class EventStream
    DEFAULT_INITIAL_BACKOFF    = 1.second
    DEFAULT_MAX_BACKOFF        = 30.seconds
    DEFAULT_MIN_UPTIME         = 10.seconds
    DEFAULT_PING_INTERVAL      = 30.seconds
    DEFAULT_INACTIVITY_TIMEOUT = 60.seconds

    getter events : Channel(Event)

    def initialize(
      @url : String,
      @token : String = "",
      *,
      buffer_size : Int32 = 64,
      @initial_backoff : Time::Span = DEFAULT_INITIAL_BACKOFF,
      @max_backoff : Time::Span = DEFAULT_MAX_BACKOFF,
      @min_uptime : Time::Span = DEFAULT_MIN_UPTIME,
      @ping_interval : Time::Span = DEFAULT_PING_INTERVAL,
      @inactivity_timeout : Time::Span = DEFAULT_INACTIVITY_TIMEOUT,
    )
      @events = Channel(Event).new(buffer_size)
      @stop_signal = Channel(Nil).new(1)
      @stopped = Atomic(Bool).new(false)
      @ws = nil.as(HTTP::WebSocket?)
    end

    def start : self
      spawn(name: "napcat-event-stream") { run_loop }
      self
    end

    def stop : Nil
      return unless @stopped.compare_and_set(false, true).last

      close_ws(@ws)

      select
      when @stop_signal.send(nil)
      else
      end

      @events.close
    end

    def stopped? : Bool
      @stopped.get
    end

    private def run_loop : Nil
      attempt = 0

      until stopped?
        begin
          uptime = connect_and_read
          attempt = 0 if uptime >= @min_uptime
        rescue ex
          break if stopped?

          Log.warn(exception: ex) do
            "napcat ws error (attempt=#{attempt + 1}, error=#{ex.class}: #{ex.message})"
          end
        end

        break if stopped?

        attempt += 1
        backoff = next_backoff(attempt)
        Log.info { "napcat ws reconnecting in #{backoff.total_seconds.round(1)}s (attempt=#{attempt})" }
        wait_or_stop(backoff)
      end
    end

    # Reference-type wrapper around `Atomic(Int64)` so `connect_and_read` and
    # `spawn_watchdog` share the same activity timestamp (Crystal's `Atomic` is
    # a value-type struct and would otherwise be copied on method call).
    private class ActivityTracker
      def initialize(@connected_at : Time::Instant = Time.instant)
        @last_ms = Atomic(Int64).new(0_i64)
      end

      def touch : Nil
        @last_ms.set((Time.instant - @connected_at).total_milliseconds.to_i64)
      end

      def idle_ms : Int64
        (Time.instant - @connected_at).total_milliseconds.to_i64 - @last_ms.get
      end
    end

    private def connect_and_read : Time::Span
      headers = HTTP::Headers.new
      headers["Authorization"] = "Bearer #{@token}" unless @token.empty?

      ws = HTTP::WebSocket.new(URI.parse(@url), headers: headers)
      @ws = ws
      connected_at = Time.instant
      activity = ActivityTracker.new(connected_at)
      watchdog_done = Channel(Nil).new(1)

      Log.info { "napcat ws connected (#{@url})" }

      ws.on_message do |raw|
        activity.touch
        handle_frame(raw)
      end

      ws.on_pong do |_|
        activity.touch
      end

      ws.on_ping do |_|
        activity.touch
      end

      ws.on_close do |code, reason|
        Log.info { "napcat ws closed (code=#{code}, reason=#{reason})" }
      end

      spawn_watchdog(ws, activity, watchdog_done)

      ws.run
      Time.instant - connected_at
    ensure
      watchdog_done.try(&.close)
      close_ws(ws)
      @ws = nil
    end

    private def spawn_watchdog(
      ws : HTTP::WebSocket,
      activity : ActivityTracker,
      done : Channel(Nil),
    ) : Nil
      return unless @ping_interval > Time::Span::ZERO && @inactivity_timeout > Time::Span::ZERO

      spawn(name: "napcat-ws-watchdog") do
        loop do
          select
          when done.receive?
            break
          when timeout(@ping_interval)
            break if stopped?

            idle_ms = activity.idle_ms
            if idle_ms >= @inactivity_timeout.total_milliseconds
              Log.warn { "napcat ws inactive for #{(idle_ms / 1000.0).round(1)}s; closing to reconnect" }
              close_ws(ws)
              break
            end

            begin
              ws.ping
            rescue ex
              Log.warn(exception: ex) { "napcat ws ping failed; closing to reconnect" }
              close_ws(ws)
              break
            end
          end
        end
      end
    end

    private def close_ws(ws : HTTP::WebSocket?) : Nil
      return unless ws

      begin
        ws.close unless ws.closed?
      rescue
      end
    end

    private def handle_frame(raw : String) : Nil
      event = Event.from_json(raw)
      case event
      when Event::Meta
        Log.debug { "napcat meta event (type=#{event.meta_event_type}, sub_type=#{event.sub_type})" }
      when Event::Unknown
        Log.debug { "napcat unknown event ignored (post_type=#{event.post_type})" }
      when Event::GroupMessage
        Log.debug { "napcat ws group message (group_id=#{event.group_id}, user_id=#{event.user_id}, message_id=#{event.message_id})" }
        enqueue_event(event)
      when Event::PrivateMessage
        Log.debug { "napcat ws private message (user_id=#{event.user_id}, message_id=#{event.message_id})" }
        enqueue_event(event)
      else
        enqueue_event(event)
      end
    rescue ex : JSON::ParseException
      Log.warn(exception: ex) { "invalid napcat ws payload dropped" }
    end

    private def enqueue_event(event : Event) : Nil
      @events.send(event)
    rescue Channel::ClosedError
    end

    private def next_backoff(attempt : Int32) : Time::Span
      exponent = (attempt - 1).clamp(0, 10)
      base = (@initial_backoff.total_seconds * (2 ** exponent)).clamp(
        @initial_backoff.total_seconds,
        @max_backoff.total_seconds,
      )
      jitter = Random.rand(0.8..1.2)
      (base * jitter).clamp(@initial_backoff.total_seconds, @max_backoff.total_seconds).seconds
    end

    private def wait_or_stop(duration : Time::Span) : Nil
      select
      when @stop_signal.receive
      when timeout(duration)
      end
    end
  end
end
