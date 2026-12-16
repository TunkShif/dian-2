module Bot
  class Throttle
    struct Policy
      getter window : Time::Span
      getter reply_message : String?

      def initialize(@window : Time::Span, @reply_message : String? = nil)
      end
    end

    SWEEP_THRESHOLD = 256

    def initialize
      @entries = {} of String => Time::Instant
      @mutex = Mutex.new
    end

    # Returns true if the invocation is allowed, false if throttled.
    def allow?(key : String, policy : Policy, now : Time::Instant = Time.instant) : Bool
      @mutex.synchronize do
        sweep_expired(now) if @entries.size >= SWEEP_THRESHOLD

        if (expires_at = @entries[key]?) && expires_at > now
          return false
        end

        @entries[key] = now + policy.window
        true
      end
    end

    def clear : Nil
      @mutex.synchronize { @entries.clear }
    end

    private def sweep_expired(now : Time::Instant) : Nil
      @entries.reject! { |_, expires_at| expires_at <= now }
    end
  end
end
