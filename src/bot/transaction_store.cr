module Bot
  enum CommitReason
    Manual
    Timeout
  end

  enum TimeoutPolicy
    AutoCommit
    Expire
  end

  # Thread-safe, strongly-typed staging buffer with sliding inactivity timeouts.
  class TransactionStore(Scope, Entry)
    private class Transaction(E)
      property entries : Array(E)
      property group_id : String
      property cancel : Channel(Nil)

      def initialize(@group_id : String, @entries : Array(E), @cancel : Channel(Nil))
      end
    end

    def initialize(@timeout : Time::Span = 5.minutes)
      @transactions = {} of Scope => Transaction(Entry)
      @mutex = Mutex.new
      @stopped = Atomic(Bool).new(false)
    end

    def stage(
      scope : Scope,
      group_id : String,
      entry : Entry,
      *,
      replace : Bool = false,
      &on_timeout : Scope, String, Array(Entry) ->
    ) : Int32
      return 0 if @stopped.get

      cancel = Channel(Nil).new(1)
      count = 0

      @mutex.synchronize do
        if existing = @transactions[scope]?
          existing.cancel.close
          if replace
            existing.entries = [entry]
          else
            existing.entries << entry
          end
          existing.group_id = group_id
          existing.cancel = cancel
          count = existing.entries.size
        else
          @transactions[scope] = Transaction(Entry).new(group_id, [entry], cancel)
          count = 1
        end
      end

      spawn_timer(scope, cancel, on_timeout)
      count
    end

    def take(scope : Scope) : Array(Entry)?
      @mutex.synchronize do
        tx = @transactions.delete(scope)
        return nil unless tx

        tx.cancel.close
        tx.entries
      end
    end

    def pending_count(scope : Scope) : Int32
      @mutex.synchronize do
        @transactions[scope]?.try(&.entries.size) || 0
      end
    end

    def stop : Nil
      return unless @stopped.compare_and_set(false, true).last

      @mutex.synchronize do
        @transactions.each_value { |tx| tx.cancel.close }
        @transactions.clear
      end
    end

    private def spawn_timer(
      scope : Scope,
      cancel : Channel(Nil),
      on_timeout : Proc(Scope, String, Array(Entry), Nil),
    ) : Nil
      spawn(name: "bot-transaction-timeout") do
        select
        when cancel.receive?
          # Cancelled by a newer stage, manual commit/cancel, or stop.
        when timeout(@timeout)
          next if @stopped.get

          timed_out = @mutex.synchronize do
            tx = @transactions[scope]?
            next nil unless tx && tx.cancel.same?(cancel)

            @transactions.delete(scope)
            {tx.group_id, tx.entries}
          end

          if timed_out
            group_id, entries = timed_out
            begin
              on_timeout.call(scope, group_id, entries)
            rescue ex
              Log.warn(exception: ex) do
                "transaction timeout handler failed (group_id=#{group_id}, error=#{ex.class}: #{ex.message})"
              end
            end
          end
        end
      end
    end
  end
end
