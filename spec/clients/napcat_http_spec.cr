require "../spec_helper"

describe NapCat::HTTPClient do
  describe "#send_group_msg" do
    it "sends segments with Bearer auth and returns message_id" do
      captured_path = ""
      captured_auth = nil.as(String?)
      captured_body = ""

      handler = ->(ctx : HTTP::Server::Context) {
        captured_path = ctx.request.path
        captured_auth = ctx.request.headers["Authorization"]?
        captured_body = ctx.request.body.try(&.gets_to_end) || ""
        ctx.response.content_type = "application/json"
        ctx.response.print SpecFixtures.read("napcat/send_msg.json")
      }

      TestServer.with_http(handler) do |base_url|
        client = NapCat::HTTPClient.new(base_url, token: "my-secret")
        msg_id = client.send_group_msg(100_i64) do |msg|
          msg.text("hello")
          msg.at(12345_i64)
        end

        msg_id.should eq(987654_i64)
        captured_path.should eq("/send_msg")
        captured_auth.should eq("Bearer my-secret")

        payload = JSON.parse(captured_body)
        payload["message_type"].as_s.should eq("group")
        payload["group_id"].as_i64.should eq(100_i64)
        payload["message"][0]["type"].as_s.should eq("text")
        payload["message"][0]["data"]["text"].as_s.should eq("hello")
        payload["message"][1]["type"].as_s.should eq("at")
        payload["message"][1]["data"]["qq"].as_s.should eq("12345")
      end
    end
  end

  describe "#group_info and #group_list" do
    it "parses group info and group list from fixtures" do
      handler = ->(ctx : HTTP::Server::Context) {
        ctx.response.content_type = "application/json"
        case ctx.request.path
        when "/get_group_info"
          ctx.response.print SpecFixtures.read("napcat/group_info.json")
        when "/get_group_list"
          ctx.response.print SpecFixtures.read("napcat/group_list.json")
        else
          ctx.response.status = HTTP::Status::NOT_FOUND
        end
      }

      TestServer.with_http(handler) do |base_url|
        client = NapCat::HTTPClient.new(base_url)

        group = client.group_info(100200_i64)
        group.group_id.should eq(100200_i64)
        group.group_name.should eq("Dian Friends")
        group.member_count.should eq(42)

        groups = client.group_list
        groups.size.should eq(2)
        groups.map(&.group_id).should eq([100_i64, 200_i64])
      end
    end
  end

  describe "#group_member_info" do
    it "parses member details including role and display_name" do
      handler = ->(ctx : HTTP::Server::Context) {
        ctx.response.content_type = "application/json"
        ctx.response.print SpecFixtures.read("napcat/group_member_info.json")
      }

      TestServer.with_http(handler) do |base_url|
        client = NapCat::HTTPClient.new(base_url)
        member = client.group_member_info(200_i64, 12345_i64, no_cache: true).not_nil!

        member.group_id.should eq(200_i64)
        member.user_id.should eq(12345_i64)
        member.role.should eq(NapCat::Role::Admin)
        member.admin?.should be_true
        member.display_name.should eq("群昵称")
        member.robot?.should be_false
        member.join_time.should eq(Time.unix(1700000000))
      end
    end

    it "returns nil when NapCat reports member not found (retcode 1200)" do
      handler = ->(ctx : HTTP::Server::Context) {
        ctx.response.content_type = "application/json"
        ctx.response.print SpecFixtures.read("napcat/group_member_not_found.json")
      }

      TestServer.with_http(handler) do |base_url|
        client = NapCat::HTTPClient.new(base_url)
        client.group_member_info(100_i64, 12345_i64).should be_nil
      end
    end

    it "raises APIError on non-member-not-found API failures" do
      handler = ->(ctx : HTTP::Server::Context) {
        ctx.response.content_type = "application/json"
        ctx.response.print %({"status":"failed","retcode":1400,"data":null,"message":"invalid params","wording":"参数错误"})
      }

      TestServer.with_http(handler) do |base_url|
        client = NapCat::HTTPClient.new(base_url)
        expect_raises(NapCat::APIError, "参数错误") do
          client.group_member_info(100_i64, 12345_i64)
        end
      end
    end
  end
end
