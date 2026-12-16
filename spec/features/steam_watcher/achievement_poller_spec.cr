require "../../spec_helper"

describe SteamWatcher::AchievementPoller do
  it "baselines snapshot, diffs new unlocks with schema metadata, and finalizes on session end" do
    SteamPlayer.create!(steam_id: "76561198000000000", qq_id: "12345", display_name: "Alice")

    steam = FakeSteamClient.new
      .load_summaries_fixture("steam/player_summaries.json")
      .load_schema_fixture("730", "steam/game_schema.json")

    steam.set_achievements("76561198000000000", "730", [
      Steam::PlayerAchievement.new("ACH01", achieved: false),
      Steam::PlayerAchievement.new("ACH02", achieved: false),
    ])

    poller = SteamWatcher::AchievementPoller.new(steam: steam, locale: :zh)

    # 1. Baseline poll: saves snapshot, emits nothing
    t0 = Time.utc(2026, 12, 16, 10, 0, 0)
    poller.poll_once(t0).should be_empty
    AchievementSnapshot.all.count.should eq(1)

    # 2. ACH01 unlocked: emits enriched event and updates snapshot
    steam.set_achievements("76561198000000000", "730", [
      Steam::PlayerAchievement.new("ACH01", achieved: true, unlocked_at: t0 + 2.minutes),
      Steam::PlayerAchievement.new("ACH02", achieved: false),
    ])

    events = poller.poll_once(t0 + 5.minutes)
    events.size.should eq(1)
    item = events.first.achievements.first
    item.api_name.should eq("ACH01")
    item.display_name.should eq("艾尔登之王")
    item.hidden?.should be_true

    # 3. Player stops playing after unlocking ACH02: final check emits ACH02 and deletes snapshot
    steam.add_summary(Steam::PlayerSummary.new(
      steam_id: "76561198000000000",
      name: "test player",
      state: Steam::PersonaState::Online,
    ))
    steam.set_achievements("76561198000000000", "730", [
      Steam::PlayerAchievement.new("ACH01", achieved: true, unlocked_at: t0 + 2.minutes),
      Steam::PlayerAchievement.new("ACH02", achieved: true, unlocked_at: t0 + 8.minutes, display_name: "Second"),
    ])

    final_events = poller.poll_once(t0 + 10.minutes)
    final_events.size.should eq(1)
    final_events.first.achievements.map(&.api_name).should eq(["ACH02"])
    AchievementSnapshot.all.count.should eq(0)
  end

  it "marks snapshot NoStats on Steam::NoStatsError" do
    SteamPlayer.create!(steam_id: "76561198000000000", qq_id: "12345")

    steam = FakeSteamClient.new
      .load_summaries_fixture("steam/player_summaries.json")
      .load_achievements_fixture("76561198000000000", "730", "steam/player_achievements_no_stats.json")

    poller = SteamWatcher::AchievementPoller.new(steam: steam, locale: :zh)
    poller.poll_once.should be_empty

    snapshot = AchievementSnapshot.get!(steam_id: "76561198000000000", app_id: "730")
    snapshot.completion_state.should eq(AchievementSnapshot::CompletionState::NoStats)
  end
end
