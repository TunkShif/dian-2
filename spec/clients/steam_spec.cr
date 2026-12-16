require "../spec_helper"

describe Steam::HTTPClient do
  describe "#player_summaries" do
    it "short-circuits when steam_ids is empty" do
      called = false
      handler = ->(ctx : HTTP::Server::Context) {
        called = true
        ctx.response.status = HTTP::Status::INTERNAL_SERVER_ERROR
      }

      TestServer.with_http(handler) do |base_url|
        client = Steam::HTTPClient.new("secret-key", endpoint: base_url)
        client.player_summaries([] of String).should be_empty
      end

      called.should be_false
    end

    it "fetches and parses player summaries from fixture" do
      captured_path = ""
      captured_query = URI::Params.new

      handler = ->(ctx : HTTP::Server::Context) {
        captured_path = ctx.request.path
        captured_query = ctx.request.query_params
        ctx.response.content_type = "application/json"
        ctx.response.print SpecFixtures.read("steam/player_summaries.json")
      }

      TestServer.with_http(handler) do |base_url|
        client = Steam::HTTPClient.new("secret-key", endpoint: base_url)
        summaries = client.player_summaries(["76561198000000000"])

        captured_path.should eq("/ISteamUser/GetPlayerSummaries/v0002/")
        captured_query["key"].should eq("secret-key")
        captured_query["steamids"].should eq("76561198000000000")

        summaries.size.should eq(1)
        summary = summaries.first
        summary.steam_id.should eq("76561198000000000")
        summary.name.should eq("test player")
        summary.state.should eq(Steam::PersonaState::Online)
        summary.last_logoff.should eq(Time.unix(1700000000))
        summary.created_at.should eq(Time.unix(1600000000))
        summary.playing?.should be_true
        summary.playing_game_id.should eq("730")
        summary.playing_game_name.should eq("Counter-Strike 2")
      end
    end

    it "raises HTTPError on non-200 responses" do
      handler = ->(ctx : HTTP::Server::Context) {
        ctx.response.status = HTTP::Status::INTERNAL_SERVER_ERROR
        ctx.response.print "server error"
      }

      TestServer.with_http(handler) do |base_url|
        client = Steam::HTTPClient.new("secret-key", endpoint: base_url)
        expect_raises(Steam::HTTPError) do
          client.player_summaries(["76561198000000000"])
        end
      end
    end
  end

  describe "#player_achievements" do
    it "fetches and normalizes achievements with locale" do
      captured_query = URI::Params.new

      handler = ->(ctx : HTTP::Server::Context) {
        captured_query = ctx.request.query_params
        ctx.response.content_type = "application/json"
        ctx.response.print SpecFixtures.read("steam/player_achievements.json")
      }

      TestServer.with_http(handler) do |base_url|
        client = Steam::HTTPClient.new("secret-key", endpoint: base_url)
        achievements = client.player_achievements("76561198000000000", "730", :zh)

        captured_query["steamid"].should eq("76561198000000000")
        captured_query["appid"].should eq("730")
        captured_query["l"].should eq("schinese")

        achievements.size.should eq(2)
        unlocked, locked = achievements

        unlocked.api_name.should eq("PLAY_CS2")
        unlocked.achieved?.should be_true
        unlocked.unlocked_at.should eq(Time.unix(1718171077))
        unlocked.display_name.should eq("全新的开始")

        locked.api_name.should eq("LOCKED_ACH")
        locked.achieved?.should be_false
        locked.unlocked_at.should be_nil
      end
    end

    it "raises NoStatsError when the game has no stats (HTTP 200 or 400)" do
      [HTTP::Status::OK, HTTP::Status::BAD_REQUEST].each do |status|
        handler = ->(ctx : HTTP::Server::Context) {
          ctx.response.status = status
          ctx.response.content_type = "application/json"
          ctx.response.print SpecFixtures.read("steam/player_achievements_no_stats.json")
        }

        TestServer.with_http(handler) do |base_url|
          client = Steam::HTTPClient.new("secret-key", endpoint: base_url)
          expect_raises(Steam::NoStatsError) do
            client.player_achievements("76561198000000000", "730", :zh)
          end
        end
      end
    end
  end

  describe "#game_schema" do
    it "fetches and indexes achievements by api_name" do
      handler = ->(ctx : HTTP::Server::Context) {
        ctx.response.content_type = "application/json"
        ctx.response.print SpecFixtures.read("steam/game_schema.json")
      }

      TestServer.with_http(handler) do |base_url|
        client = Steam::HTTPClient.new("secret-key", endpoint: base_url)
        schema = client.game_schema("1245620", :zh)

        schema.app_id.should eq("1245620")
        schema.game_name.should eq("ELDEN RING")
        schema.game_version.should eq("47")

        ach = schema.achievements["ACH01"]
        ach.display_name.should eq("艾尔登之王")
        ach.hidden?.should be_true
        ach.icon_url.should eq("https://cdn.example/ach01.jpg")
      end
    end
  end
end
