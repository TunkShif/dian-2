require "./context"
require "./parser"
require "./router"
require "./throttle"

module Bot
  class Dispatcher
    def initialize(
      @router : Router,
      @napcat : NapCat::Client = Dian.napcat_client,
      @throttle : Throttle = Throttle.new,
    )
    end

    def run(events : Channel(NapCat::Event)) : Nil
      while event = events.receive?
        next unless event.is_a?(NapCat::Event::GroupMessage)

        spawn(name: "bot-command-dispatch") do
          dispatch(event)
        end
      end
    end

    def dispatch(event : NapCat::Event) : Bool
      return false unless event.is_a?(NapCat::Event::GroupMessage)

      request = Parser.parse(event)
      return false unless request

      command = @router.lookup(request.name)
      return false unless command

      if command.mention_required? && !request.mentions_bot?
        return false
      end

      ctx = Context.new(request, @napcat, @router, command)

      if command.reply_required? && request.reply_to_id.nil?
        ctx.reply_usage(I18n.t("bot.errors.reply_required"))
        return true
      end

      if policy = command.throttle_policy
        key = command.throttle_key(request)
        unless @throttle.allow?(key, policy)
          Log.debug { "bot command throttled (command=#{command.name}, group_id=#{request.group_id}, sender_id=#{request.sender_id})" }
          if msg = policy.reply_message
            ctx.reply(msg)
          end
          return true
        end
      end

      Log.info do
        "dispatching bot command (" \
        "command=#{command.name}, " \
        "group_id=#{request.group_id}, " \
        "sender_id=#{request.sender_id})"
      end

      begin
        command.call(ctx)
      rescue ex
        Log.warn(exception: ex) do
          "bot command failed (" \
          "command=#{command.name}, " \
          "group_id=#{request.group_id}, " \
          "sender_id=#{request.sender_id}, " \
          "error=#{ex.class}: #{ex.message})"
        end
        safe_reply(ctx, I18n.t("bot.errors.command_failed"))
      end

      true
    end

    private def safe_reply(ctx : Context, message : String) : Nil
      ctx.reply(message)
    rescue ex
      Log.warn(exception: ex) do
        "bot error reply failed (group_id=#{ctx.group_id}, error=#{ex.class}: #{ex.message})"
      end
    end
  end
end
