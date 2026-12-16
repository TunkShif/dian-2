# Third party requirements.
require "marten"
require "sqlite3"

# Configuration requirements.
require "./settings"

require "../config/settings/base"
require "../config/settings/**"
require "../config/initializers/**"
require "../config/routes"

# Project requirements.
require "./clients/steam"
require "./clients/napcat"
require "./media/image_fetcher"
require "./media/svg_renderer"
require "./dian"
require "./emails/**"
require "./models/**"
require "./features/**"
require "./bot/request"
require "./bot/parser"
require "./bot/throttle"
require "./bot/command"
require "./bot/context"
require "./bot/transaction_store"
require "./bot/transactional_command"
require "./bot/router"
require "./bot/dispatcher"
require "./bot/commands/**"
require "./schemas/**"
require "./handlers/**"
