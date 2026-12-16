require "http/web_socket"
require "uri"

module NapCat
  class EventStream
    DEFAULT_INITIAL_BACKOFF = 1.second
    DEFAULT_MAX_BACKOFF     = 30.seconds

    getter events : Channel(Event)

    def initialize(
      @url : String,
      @token : String = "",
      *,
      buffer_size : Int32 = 64,
      @initial_backoff : Time::Span = DEFAULT_INITIAL_BACKOFF,
      @max_backoff : Time::Span = DEFAULT_MAX_BACKOFF,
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

      begin
        @ws.try(&.close)
      rescue
      end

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
          connected = connect_and_read
          attempt = 0 if connected
        rescue ex
          break if stopped?

          Log.warn(exception: ex) do
            "napcat ws error (attempt=#{attempt + 1})"
          end
        end

        break if stopped?

        attempt += 1
        backoff = next_backoff(attempt)
        Log.info { "napcat ws reconnecting in #{backoff.total_seconds.round(1)}s (attempt=#{attempt})" }
        wait_or_stop(backoff)
      end
    end

    private def connect_and_read : Bool
      headers = HTTP::Headers.new
      headers["Authorization"] = "Bearer #{@token}" unless @token.empty?

      ws = HTTP::WebSocket.new(URI.parse(@url), headers: headers)
      @ws = ws
      Log.info { "napcat ws connected (#{@url})" }

      ws.on_message do |raw|
        handle_frame(raw)
      end

      ws.on_close do |code, reason|
        Log.info { "napcat ws closed (code=#{code}, reason=#{reason})" }
      end

      ws.run
      true
    ensure
      @ws = nil
    end

    private def handle_frame(raw : String) : Nil
      event = Event.from_json(raw)
      case event
      when Event::Meta
        Log.debug { "napcat meta event (type=#{event.meta_event_type}, sub_type=#{event.sub_type})" }
      when Event::Unknown
        Log.debug { "napcat unknown event ignored (post_type=#{event.post_type})" }
      else
        begin
          @events.send(event)
        rescue Channel::ClosedError
        end
      end
    rescue ex : JSON::ParseException
      Log.warn(exception: ex) { "invalid napcat ws payload dropped" }
    end

    private def next_backoff(attempt : Int32) : Time::Span
      seconds = (@initial_backoff.total_seconds * attempt).clamp(
        @initial_backoff.total_seconds,
        @max_backoff.total_seconds,
      )
      seconds.seconds
    end

    private def wait_or_stop(duration : Time::Span) : Nil
      select
      when @stop_signal.receive
      when timeout(duration)
      end
    end
  end
end
