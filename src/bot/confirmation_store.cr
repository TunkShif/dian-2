require "./transaction_store"

module Bot
  class Context
  end

  struct PendingConfirmation
    getter label : String
    getter on_confirm : Proc(Context, Nil)
    getter on_cancel : Proc(Context, Nil)?

    def initialize(
      @label : String,
      @on_confirm : Proc(Context, Nil),
      @on_cancel : Proc(Context, Nil)? = nil,
    )
    end
  end

  # Shared per-(group, user) confirmation store for two-step commands.
  #
  # Backed by `TransactionStore` with single-slot replacement and expiry timeout
  # so unconfirmed actions safely expire without mutating state.
  class ConfirmationStore
    DEFAULT_TIMEOUT = 2.minutes

    @store : TransactionStore(Tuple(String, String), PendingConfirmation)

    def initialize(timeout : Time::Span = DEFAULT_TIMEOUT)
      @store = TransactionStore(Tuple(String, String), PendingConfirmation).new(timeout)
    end

    def request(
      group_id : String,
      sender_id : String,
      label : String,
      &on_confirm : Context ->
    ) : Nil
      pending = PendingConfirmation.new(label: label, on_confirm: on_confirm)
      @store.stage({group_id, sender_id}, group_id, pending, replace: true) do |scope, _gid, _entries|
        Log.debug { "pending confirmation expired (label=#{label}, group_id=#{scope[0]}, sender_id=#{scope[1]})" }
      end
    end

    def confirm(ctx : Context) : PendingConfirmation?
      entries = @store.take({ctx.group_id, ctx.sender_id})
      pending = entries.try(&.last?)
      return nil unless pending

      pending.on_confirm.call(ctx)
      pending
    end

    def cancel(ctx : Context) : PendingConfirmation?
      entries = @store.take({ctx.group_id, ctx.sender_id})
      pending = entries.try(&.last?)
      return nil unless pending

      pending.on_cancel.try(&.call(ctx))
      pending
    end

    def pending?(group_id : String, sender_id : String) : Bool
      @store.pending_count({group_id, sender_id}) > 0
    end

    def stop : Nil
      @store.stop
    end
  end
end
