require "../../spec_helper"

describe SteamWatcher::StatusPoller do
  it "seeds initial snapshot without emitting, then emits StatusChanged and persists PlaySession" do
    SteamPlayer.create!(steam_id: "76561198000000000", qq_id: "12345", display_name: "Alice")

    steam = FakeSteamClient.new
    steam.add_summary(Steam::PlayerSummary.new(
      steam_id: "76561198000000000",
      name: "AliceSteam",
      state: Steam::PersonaState::Online,
    ))

    emitted = [] of SteamWatcher::StatusChanged
    poller = SteamWatcher::StatusPoller.new(steam: steam) { |ev| emitted << ev }

    t0 = Time.utc(2026, 12, 16, 10, 0, 0)
    poller.poll_once(t0).should be_empty
    emitted.should be_empty

    # Starts playing CS2
    steam.add_summary(Steam::PlayerSummary.new(
      steam_id: "76561198000000000",
      name: "AliceSteam",
      state: Steam::PersonaState::Online,
      playing_game_id: "730",
      playing_game_name: "Counter-Strike 2",
    ))

    t1 = t0 + 10.minutes
    events = poller.poll_once(t1)
    events.size.should eq(1)
    events.first.current_game_id.should eq("730")
    events.first.game_label.should eq("Counter-Strike 2")
    PlaySession.all.count.should eq(0)

    # Switches to Elden Ring -> finalizes CS2 session with :switched and emits new StatusChanged
    steam.add_summary(Steam::PlayerSummary.new(
      steam_id: "76561198000000000",
      name: "AliceSteam",
      state: Steam::PersonaState::Online,
      playing_game_id: "1245620",
      playing_game_name: "ELDEN RING",
    ))

    t2 = t1 + 25.minutes
    events = poller.poll_once(t2)
    events.size.should eq(1)
    events.first.current_game_id.should eq("1245620")

    sessions = PlaySession.all.to_a
    sessions.size.should eq(1)
    sessions.first.app_id.should eq("730")
    sessions.first.duration_seconds.should eq(1500)
    sessions.first.session_end_reason.should eq(PlaySession::EndReason::Switched)

    # Stops playing -> finalizes Elden Ring session with :stopped, no StatusChanged
    steam.add_summary(Steam::PlayerSummary.new(
      steam_id: "76561198000000000",
      name: "AliceSteam",
      state: Steam::PersonaState::Online,
    ))

    t3 = t2 + 15.minutes
    poller.poll_once(t3).should be_empty

    sessions = PlaySession.all.order(:id).to_a
    sessions.size.should eq(2)
    sessions.last.app_id.should eq("1245620")
    sessions.last.duration_seconds.should eq(900)
    sessions.last.session_end_reason.should eq(PlaySession::EndReason::Stopped)
  end
end
