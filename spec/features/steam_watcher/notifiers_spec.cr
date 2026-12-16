require "../../spec_helper"

describe SteamWatcher::StatusNotifier do
  it "renders localized plain-text emoji notifications only to enabled groups containing the member" do
    GroupSetting.create!(group_id: "100", enabled: true, steam_status_enabled: true)
    GroupSetting.create!(group_id: "200", enabled: true, steam_status_enabled: true)
    GroupSetting.create!(group_id: "300", enabled: false, steam_status_enabled: true)

    napcat = FakeNapCatClient.new
    napcat.add_member(NapCat::GroupMember.new(group_id: 200_i64, user_id: 12345_i64, nickname: "Alice", card: "群友A"))

    event = SteamWatcher::StatusChanged.new(
      steam_id: "76561198000000000",
      qq_id: "12345",
      player_name: "AliceSteam",
      current_game_id: "730",
      current_game_name: "Dungeons & Dragons",
    )

    notifier = SteamWatcher::StatusNotifier.new(napcat)

    I18n.with_locale(:zh) do
      notifier.notify(event).should eq(1)
    end

    napcat.sent_messages.size.should eq(1)
    sent = napcat.sent_messages.first
    sent.target_id.should eq("200")
    sent.segments.first.as(NapCat::Segment::Text).text.should eq("🎮 群友A 正在游玩 Dungeons & Dragons")

    I18n.with_locale(:en) do
      notifier.notify(event).should eq(1)
    end

    napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text
      .should eq("🎮 群友A is now playing Dungeons & Dragons")
  end
end

describe SteamWatcher::AchievementNotifier do
  it "sends individual messages for 1-2 achievements and a single batched message for 3+" do
    GroupSetting.create!(group_id: "200", enabled: true, steam_achievements_enabled: true)

    napcat = FakeNapCatClient.new
    napcat.add_member(NapCat::GroupMember.new(group_id: 200_i64, user_id: 12345_i64, nickname: "Alice", card: "群友A"))

    notifier = SteamWatcher::AchievementNotifier.new(napcat)

    single_event = SteamWatcher::AchievementUnlocked.new(
      steam_id: "76561198000000000",
      qq_id: "12345",
      player_name: "AliceSteam",
      app_id: "1245620",
      game_name: "ELDEN RING",
      achievements: [
        SteamWatcher::AchievementUnlocked::Item.new(
          api_name: "ACH01",
          display_name: "艾尔登之王",
          description: "达成结局。",
          hidden: true,
        ),
      ],
    )

    I18n.with_locale(:zh) do
      notifier.notify(single_event).should eq(1)
    end

    text = napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text
    text.should eq("🏆 群友A 在 ELDEN RING 中解锁了成就：🔒 艾尔登之王\n💬 达成结局。")

    batch_event = SteamWatcher::AchievementUnlocked.new(
      steam_id: "76561198000000000",
      qq_id: "12345",
      player_name: "AliceSteam",
      app_id: "1245620",
      game_name: "ELDEN RING",
      achievements: [
        SteamWatcher::AchievementUnlocked::Item.new("A1", display_name: "First"),
        SteamWatcher::AchievementUnlocked::Item.new("A2", display_name: "Second"),
        SteamWatcher::AchievementUnlocked::Item.new("A3", display_name: "Third"),
      ],
    )

    I18n.with_locale(:en) do
      notifier.notify(batch_event).should eq(1)
    end

    batch_text = napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text
    batch_text.should contain("🏆 群友A unlocked 3 achievements in ELDEN RING:")
    batch_text.should contain("• First")
    batch_text.should contain("• Second")
    batch_text.should contain("• Third")
  end
end
