require "log"

module Bot
  Log = ::Log.for("dian.bot")
end

require "./bot/role"
require "./bot/request"
require "./bot/parser"
require "./bot/throttle"
require "./bot/command"
require "./bot/transaction_store"
require "./bot/confirmation_store"
require "./bot/context"
require "./bot/transactional_command"
require "./bot/router"
require "./bot/message_interceptor"
require "./bot/dispatcher"
require "./bot/commands/**"
