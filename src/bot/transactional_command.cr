require "./command"
require "./context"
require "./transaction_store"

module Bot
  # Non-generic interface allowing shared `/confirm` (`/y`) and `/cancel` (`/n`)
  # commands to commit or cancel pending transactional sessions.
  module PendingTransaction
    abstract def try_commit(ctx : Context) : Bool
    abstract def try_cancel(ctx : Context) : Bool
  end

  # Base class for multi-turn transactional commands (stage -> commit / cancel).
  #
  # Exposes its stage, commit, and optional cancel steps as standard
  # `Bot::Command` instances so `Bot::Router` and `Bot::Dispatcher` handle them
  # uniformly alongside single-shot commands.
  abstract class TransactionalCommand(Scope, Entry)
    include PendingTransaction
    DEFAULT_TIMEOUT = 5.minutes

    @store : TransactionStore(Scope, Entry)

    def initialize(timeout : Time::Span = default_timeout)
      @store = TransactionStore(Scope, Entry).new(timeout)
    end

    abstract def stage_command_name : String
    abstract def commit_command_name : String
    abstract def scope(ctx : Context) : Scope
    abstract def stage(ctx : Context) : Entry?
    abstract def commit(
      scope : Scope,
      entries : Array(Entry),
      reason : CommitReason,
      group_id : String,
      napcat : NapCat::Client,
    ) : Nil

    def category : String
      "general"
    end

    def required_role : Role
      Role::Member
    end

    def timeout_policy : TimeoutPolicy
      TimeoutPolicy::AutoCommit
    end

    def replace_on_stage? : Bool
      false
    end

    def stage_aliases : Array(String)
      [] of String
    end

    def commit_aliases : Array(String)
      [] of String
    end

    def cancel_command_name : String?
      nil
    end

    def cancel_aliases : Array(String)
      [] of String
    end

    def stage_usage : String
      "/#{stage_command_name}"
    end

    def commit_usage : String
      "/#{commit_command_name}"
    end

    def cancel_usage : String
      "/#{cancel_command_name}"
    end

    def stage_description : String?
      nil
    end

    def commit_description : String?
      nil
    end

    def cancel_description : String?
      nil
    end

    def stage_reply_required? : Bool
      false
    end

    def stage_mention_required? : Bool
      false
    end

    def commit_mention_required? : Bool
      false
    end

    def cancel_mention_required? : Bool
      false
    end

    def default_timeout : Time::Span
      DEFAULT_TIMEOUT
    end

    def on_cancel(ctx : Context, discarded : Array(Entry)) : Nil
      ctx.reply(I18n.t("bot.transaction.cancelled", count: discarded.size))
    end

    def on_expire(
      scope : Scope,
      entries : Array(Entry),
      group_id : String,
      napcat : NapCat::Client,
    ) : Nil
    end

    def paired_help_commands : Array(String)
      pairs = ["/#{commit_command_name}"]
      if cancel_name = cancel_command_name
        pairs << "/#{cancel_name}"
      end
      pairs
    end

    def commands : Array(Command)
      list = [
        StageCommand(Scope, Entry).new(self),
        CommitCommand(Scope, Entry).new(self),
      ] of Command

      if cancel_name = cancel_command_name
        list << CancelCommand(Scope, Entry).new(self, cancel_name)
      end

      list
    end

    def stop : Nil
      @store.stop
    end

    # :nodoc:
    def handle_stage(ctx : Context) : Nil
      entry = stage(ctx)
      return unless entry

      napcat = ctx.napcat
      policy = timeout_policy
      @store.stage(scope(ctx), ctx.group_id, entry, replace: replace_on_stage?) do |timed_out_scope, group_id, entries|
        case policy
        when .auto_commit?
          commit(timed_out_scope, entries, CommitReason::Timeout, group_id, napcat)
        when .expire?
          on_expire(timed_out_scope, entries, group_id, napcat)
        end
      end
    end

    def try_commit(ctx : Context) : Bool
      target_scope = scope(ctx)
      entries = @store.take(target_scope)
      return false if entries.nil? || entries.empty?

      commit(target_scope, entries, CommitReason::Manual, ctx.group_id, ctx.napcat)
      true
    end

    def try_cancel(ctx : Context) : Bool
      target_scope = scope(ctx)
      entries = @store.take(target_scope)
      return false if entries.nil? || entries.empty?

      on_cancel(ctx, entries)
      true
    end

    # :nodoc:
    def handle_commit(ctx : Context) : Nil
      unless try_commit(ctx)
        ctx.reply(I18n.t("bot.transaction.nothing_to_commit"))
      end
    end

    # :nodoc:
    def handle_cancel(ctx : Context) : Nil
      unless try_cancel(ctx)
        ctx.reply(I18n.t("bot.transaction.nothing_to_cancel"))
      end
    end

    private class StageCommand(S, E) < Command
      def initialize(@tx : TransactionalCommand(S, E))
      end

      def name : String
        @tx.stage_command_name
      end

      def category : String
        @tx.category
      end

      def required_role : Role
        @tx.required_role
      end

      def aliases : Array(String)
        @tx.stage_aliases
      end

      def usage : String
        @tx.stage_usage
      end

      def description : String?
        @tx.stage_description
      end

      def paired_commands : Array(String)
        @tx.paired_help_commands
      end

      def reply_required? : Bool
        @tx.stage_reply_required?
      end

      def mention_required? : Bool
        @tx.stage_mention_required?
      end

      def call(ctx : Context) : Nil
        @tx.handle_stage(ctx)
      end
    end

    private class CommitCommand(S, E) < Command
      def initialize(@tx : TransactionalCommand(S, E))
      end

      def name : String
        @tx.commit_command_name
      end

      def category : String
        @tx.category
      end

      def required_role : Role
        @tx.required_role
      end

      def aliases : Array(String)
        @tx.commit_aliases
      end

      def usage : String
        @tx.commit_usage
      end

      def description : String?
        @tx.commit_description
      end

      def hidden_in_help? : Bool
        true
      end

      def mention_required? : Bool
        @tx.commit_mention_required?
      end

      def call(ctx : Context) : Nil
        @tx.handle_commit(ctx)
      end
    end

    private class CancelCommand(S, E) < Command
      getter name : String

      def initialize(@tx : TransactionalCommand(S, E), @name : String)
      end

      def category : String
        @tx.category
      end

      def required_role : Role
        @tx.required_role
      end

      def aliases : Array(String)
        @tx.cancel_aliases
      end

      def usage : String
        @tx.cancel_usage
      end

      def description : String?
        @tx.cancel_description
      end

      def hidden_in_help? : Bool
        true
      end

      def mention_required? : Bool
        @tx.cancel_mention_required?
      end

      def call(ctx : Context) : Nil
        @tx.handle_cancel(ctx)
      end
    end
  end
end
