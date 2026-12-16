require "../spec_helper"

describe NapCat::Event do
  it "parses group message events including unknown segments gracefully" do
    event = NapCat::Event.from_json(SpecFixtures.read("napcat/event_group_message.json"))
    event.should be_a(NapCat::Event::GroupMessage)

    msg = event.as(NapCat::Event::GroupMessage)
    msg.self_id.should eq(999999_i64)
    msg.group_id.should eq(200_i64)
    msg.user_id.should eq(12345_i64)
    msg.message_id.should eq(555666_i64)
    msg.time.should eq(Time.unix(1718171077))
    msg.sender.not_nil!.display_name.should eq("群昵称")

    msg.segments.size.should eq(4)
    msg.segments[0].as(NapCat::Segment::At).qq.should eq("999999")
    msg.segments[1].as(NapCat::Segment::Text).text.should eq(" /steam:status ")
    msg.segments[2].as(NapCat::Segment::At).qq.should eq("67890")
    msg.segments[3].as(NapCat::Segment::Unknown).type.should eq("face")
  end

  it "parses heartbeat meta events" do
    event = NapCat::Event.from_json(SpecFixtures.read("napcat/event_meta_heartbeat.json"))
    event.should be_a(NapCat::Event::Meta)
    event.as(NapCat::Event::Meta).heartbeat?.should be_true
  end
end

describe NapCat::EventStream do
  it "connects with Bearer auth, skips meta/invalid frames, and emits typed events" do
    captured_auth = nil.as(String?)

    ws_handler = ->(ws : HTTP::WebSocket, ctx : HTTP::Server::Context) {
      captured_auth = ctx.request.headers["Authorization"]?
      ws.send(SpecFixtures.read("napcat/event_meta_heartbeat.json"))
      ws.send("{not valid json")
      ws.send(SpecFixtures.read("napcat/event_group_message.json"))
    }

    TestServer.with_websocket(ws_handler) do |ws_url|
      stream = NapCat::EventStream.new(
        ws_url,
        token: "ws-secret",
        initial_backoff: 50.milliseconds,
        max_backoff: 100.milliseconds,
      ).start

      begin
        event = select
        when ev = stream.events.receive
          ev
        when timeout(2.seconds)
          fail("Timed out waiting for NapCat event")
        end

        event.should be_a(NapCat::Event::GroupMessage)
        event.as(NapCat::Event::GroupMessage).group_id.should eq(200_i64)
        captured_auth.should eq("Bearer ws-secret")
      ensure
        stream.stop
      end

      stream.stopped?.should be_true
    end
  end
end
