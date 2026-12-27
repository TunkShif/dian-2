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
require "./clients/s3"
require "./media"
require "./dian"
require "./emails/**"
require "./models/**"
require "./features/**"
require "./bot"
require "./schemas/**"
require "./handlers/**"
