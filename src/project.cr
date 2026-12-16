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
require "./schemas/**"
require "./handlers/**"
