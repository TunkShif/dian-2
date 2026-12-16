module Dian
  class Settings < Marten::Conf::Settings
    namespace :dian

    # NapCat HTTP API endpoint (outbound actions)
    property napcat_http_url = ""

    # NapCat WebSocket endpoint (inbound event stream)
    property napcat_ws_url = ""

    # NapCat access token
    property napcat_token = ""

    # Steam Web API key
    property steam_api_key = ""

    # Global bot super-admin QQ IDs (bypass group role checks)
    property bot_admin_qq_ids = [] of String
  end
end
