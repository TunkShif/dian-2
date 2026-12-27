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
    msg.segments[3].as(NapCat::Segment::Face).type.should eq("face")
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

  it "automatically reconnects after server disconnects and resumes receiving events" do
    connections = Atomic(Int32).new(0)

    ws_handler = ->(ws : HTTP::WebSocket, _ctx : HTTP::Server::Context) {
      count = connections.add(1) + 1
      ws.send(SpecFixtures.read("napcat/event_group_message.json"))
      ws.close if count == 1
    }

    TestServer.with_websocket(ws_handler) do |ws_url|
      stream = NapCat::EventStream.new(
        ws_url,
        initial_backoff: 20.milliseconds,
        max_backoff: 50.milliseconds,
      ).start

      begin
        2.times do
          event = select
          when ev = stream.events.receive
            ev
          when timeout(2.seconds)
            fail("Timed out waiting for NapCat event across reconnect")
          end

          event.should be_a(NapCat::Event::GroupMessage)
        end

        connections.get.should be >= 2
      ensure
        stream.stop
      end
    end
  end

  it "backs off exponentially instead of hammering when a server flaps immediately" do
    timestamps = [] of Time::Instant
    reached = Channel(Nil).new(1)

    ws_handler = ->(ws : HTTP::WebSocket, _ctx : HTTP::Server::Context) {
      timestamps << Time.instant
      reached.send(nil) if timestamps.size == 3
      ws.close
    }

    TestServer.with_websocket(ws_handler) do |ws_url|
      stream = NapCat::EventStream.new(
        ws_url,
        initial_backoff: 40.milliseconds,
        max_backoff: 200.milliseconds,
        min_uptime: 5.seconds,
      ).start

      begin
        select
        when reached.receive
        when timeout(2.seconds)
          fail("Timed out waiting for 3 reconnect attempts")
        end
      ensure
        stream.stop
      end

      first_gap = timestamps[1] - timestamps[0]
      second_gap = timestamps[2] - timestamps[1]
      second_gap.should be > first_gap
    end
  end

  it "keeps the connection alive across inactivity_timeout when messages or pongs arrive" do
    connections = Atomic(Int32).new(0)

    ws_handler = ->(ws : HTTP::WebSocket, _ctx : HTTP::Server::Context) {
      connections.add(1)
      5.times do
        break if ws.closed?
        ws.send(SpecFixtures.read("napcat/event_meta_heartbeat.json"))
        sleep 25.milliseconds
      end
    }

    TestServer.with_websocket(ws_handler) do |ws_url|
      stream = NapCat::EventStream.new(
        ws_url,
        ping_interval: 25.milliseconds,
        inactivity_timeout: 60.milliseconds,
        initial_backoff: 20.milliseconds,
      ).start

      begin
        sleep 130.milliseconds
        connections.get.should eq(1)
      ensure
        stream.stop
      end
    end
  end
end
