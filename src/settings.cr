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

    # S3-compatible object storage settings (e.g. GarageHQ, MinIO, R2, AWS S3)
    property s3_endpoint = ""
    property s3_region = "garage"
    property s3_bucket = ""
    property s3_access_key_id = ""
    property s3_secret_access_key = ""
    property? s3_path_style = true

    # Daily On-This-Day digest schedule (UTC+8)
    property on_this_day_hour : Int32 = 10
    property on_this_day_minute : Int32 = 0
  end
end
