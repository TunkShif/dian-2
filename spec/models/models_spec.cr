require "../spec_helper"

describe SteamPlayer do
  it "creates a valid player binding" do
    player = SteamPlayer.create!(
      steam_id: "76561198000000000",
      qq_id: "12345678",
      display_name: "Test Player",
    )

    player.persisted?.should be_true
    player.steam_id.should eq("76561198000000000")
    player.qq_id.should eq("12345678")
  end

  it "rejects invalid steam_id and qq_id formats" do
    player = SteamPlayer.new(steam_id: "12345", qq_id: "abc")
    player.valid?.should be_false
    player.errors[:steam_id].should_not be_empty
    player.errors[:qq_id].should_not be_empty
  end
end

describe PlaySession do
  it "persists finalized play sessions with EndReason enum" do
    now = Time.utc
    session = PlaySession.create!(
      steam_id: "76561198000000000",
      qq_id: "12345678",
      app_id: "730",
      game_name: "Counter-Strike 2",
      started_at: now - 30.minutes,
      ended_at: now,
      duration_seconds: 1800,
      session_end_reason: PlaySession::EndReason::Stopped,
    )

    reloaded = PlaySession.get!(id: session.id!)
    reloaded.session_end_reason.should eq(PlaySession::EndReason::Stopped)
    reloaded.duration_seconds.should eq(1800)
  end

  it "rejects negative duration_seconds" do
    now = Time.utc
    session = PlaySession.new(
      steam_id: "76561198000000000",
      qq_id: "12345678",
      app_id: "730",
      started_at: now,
      ended_at: now,
      duration_seconds: -1,
      session_end_reason: PlaySession::EndReason::Stopped,
    )

    session.valid?.should be_false
    session.errors[:duration_seconds].should_not be_empty
  end
end

describe AchievementSnapshot do
  it "round-trips typed unlocked_achievements JSON and completion_state enum" do
    unlocked_at = Time.unix(1718171077)
    unlocked = AchievementSnapshot::UnlockedMap.new({
      "PLAY_CS2" => AchievementSnapshot::UnlockedEntry.new(
        unlocked_at: unlocked_at,
        display_name: "全新的开始",
        description: "desc",
      ),
    })

    snapshot = AchievementSnapshot.create!(
      steam_id: "76561198000000000",
      qq_id: "12345678",
      app_id: "730",
      game_name: "Counter-Strike 2",
      unlocked_achievements: unlocked,
      completion_state: AchievementSnapshot::CompletionState::Active,
      last_checked_at: Time.utc,
    )

    reloaded = AchievementSnapshot.get!(id: snapshot.id!)
    reloaded.completion_state.should eq(AchievementSnapshot::CompletionState::Active)
    reloaded.unlocked_achievements!.has_key?("PLAY_CS2").should be_true
    reloaded.unlocked_achievements!["PLAY_CS2"].display_name.should eq("全新的开始")
    reloaded.unlocked_achievements!["PLAY_CS2"].unlocked_at.should eq(unlocked_at)
  end
end

describe GroupSetting do
  it "returns only enabled groups with the matching notification toggle" do
    GroupSetting.create!(group_id: "100", enabled: true, steam_status_enabled: true, steam_achievements_enabled: false)
    GroupSetting.create!(group_id: "200", enabled: false, steam_status_enabled: true, steam_achievements_enabled: true)
    GroupSetting.create!(group_id: "300", enabled: true, steam_status_enabled: false, steam_achievements_enabled: true)

    GroupSetting.steam_status_target_ids.should eq(["100"])
    GroupSetting.steam_achievements_target_ids.should eq(["300"])
  end
end
