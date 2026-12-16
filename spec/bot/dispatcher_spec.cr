require "../spec_helper"

private class StubBannerRenderer
  include Media::SvgRenderer

  def render(
    svg : String,
    *,
    scale : Float64 = 1.0,
    fonts : Array(String) = [] of String,
  ) : Media::RenderedImage
    Media::RenderedImage.new(bytes: Bytes[0x89, 0x50, 0x4E, 0x47], width: 920, height: 240)
  end
end

private class StubBannerImageFetcher
  include Media::ImageFetcher

  def fetch_data_uri(url : String?) : String
    Media::TRANSPARENT_DATA_URI
  end
end

private class CrashingCommand < Bot::Command
  command "boom"

  def call(ctx : Bot::Context) : Nil
    raise "unexpected crash"
  end
end

private def bot_group_event(
  segments : Array(NapCat::Segment),
  *,
  group_id : Int64 = 200_i64,
  user_id : Int64 = 12345_i64,
) : NapCat::Event::GroupMessage
  NapCat::Event::GroupMessage.new(
    time: Time.utc,
    self_id: 999999_i64,
    group_id: group_id,
    user_id: user_id,
    message_id: 777_i64,
    raw_message: "",
    segments: segments,
  )
end

describe Bot::Dispatcher do
  it "dispatches /help and /h with registered commands and aliases" do
    napcat = FakeNapCatClient.new
    steam = FakeSteamClient.new
    router = Bot::Router.new([
      Bot::Commands::Help.new,
      Bot::Commands::SteamStatus.new(steam: steam),
    ] of Bot::Command)
    dispatcher = Bot::Dispatcher.new(router: router, napcat: napcat)

    I18n.with_locale(:zh) do
      dispatcher.dispatch(bot_group_event([NapCat::Segment::Text.new("/h")] of NapCat::Segment)).should be_true
    end

    napcat.sent_messages.size.should eq(1)
    text = napcat.sent_messages.first.segments.first.as(NapCat::Segment::Text).text
    text.should contain("📋 可用命令")
    text.should contain("• /help（别名：/h）")
    text.should contain("查看可用命令列表")
    text.should contain("• @机器人 /steam:status @用户（别名：/zgsm）")
    text.should contain("查询群友当前的 Steam 状态")
  end

  it "enforces mention_required and throttle on /steam:status and replies with banner when playing" do
    SteamPlayer.create!(steam_id: "76561198000000001", qq_id: "67890", display_name: "Alice")

    steam = FakeSteamClient.new
    steam.add_summary(Steam::PlayerSummary.new(
      steam_id: "76561198000000001",
      name: "Alice",
      state: Steam::PersonaState::Online,
      playing_game_id: "1245620",
      playing_game_name: "ELDEN RING",
    ))

    napcat = FakeNapCatClient.new
    router = Bot::Router.new([
      Bot::Commands::SteamStatus.new(
        steam: steam,
        renderer: StubBannerRenderer.new,
        image_fetcher: StubBannerImageFetcher.new,
      ),
    ] of Bot::Command)
    dispatcher = Bot::Dispatcher.new(router: router, napcat: napcat)

    # Without @bot mention -> ignored
    dispatcher.dispatch(bot_group_event([
      NapCat::Segment::Text.new("/zgsm "),
      NapCat::Segment::At.new("67890"),
    ] of NapCat::Segment)).should be_false
    napcat.sent_messages.should be_empty

    # With @bot mention -> replies with @user, text, and banner image
    I18n.with_locale(:zh) do
      dispatcher.dispatch(bot_group_event([
        NapCat::Segment::At.new("999999"),
        NapCat::Segment::Text.new(" /zgsm "),
        NapCat::Segment::At.new("67890"),
      ] of NapCat::Segment)).should be_true
    end

    napcat.sent_messages.size.should eq(1)
    segs = napcat.sent_messages.first.segments
    segs.size.should eq(3)
    segs[0].as(NapCat::Segment::At).qq.should eq("67890")
    segs[1].as(NapCat::Segment::Text).text.should contain("ELDEN RING")
    segs[2].as(NapCat::Segment::Image).file.should start_with("base64://")

    # Repeated invocation within throttle window -> silently throttled
    dispatcher.dispatch(bot_group_event([
      NapCat::Segment::At.new("999999"),
      NapCat::Segment::Text.new(" /zgsm "),
      NapCat::Segment::At.new("67890"),
    ] of NapCat::Segment)).should be_true
    napcat.sent_messages.size.should eq(1)
  end

  it "handles unbound players and non-playing states in /steam:status" do
    SteamPlayer.create!(steam_id: "76561198000000002", qq_id: "11111", display_name: "Bob")

    steam = FakeSteamClient.new
    steam.add_summary(Steam::PlayerSummary.new(
      steam_id: "76561198000000002",
      name: "Bob",
      state: Steam::PersonaState::Away,
    ))

    napcat = FakeNapCatClient.new
    router = Bot::Router.new([Bot::Commands::SteamStatus.new(steam: steam)] of Bot::Command)
    dispatcher = Bot::Dispatcher.new(router: router, napcat: napcat)

    I18n.with_locale(:zh) do
      dispatcher.dispatch(bot_group_event([
        NapCat::Segment::At.new("999999"),
        NapCat::Segment::Text.new(" /steam:status "),
        NapCat::Segment::At.new("99999"),
      ] of NapCat::Segment, user_id: 1_i64)).should be_true

      dispatcher.dispatch(bot_group_event([
        NapCat::Segment::At.new("999999"),
        NapCat::Segment::Text.new(" /steam:status "),
        NapCat::Segment::At.new("11111"),
      ] of NapCat::Segment, user_id: 2_i64)).should be_true
    end

    napcat.sent_messages.size.should eq(2)
    napcat.sent_messages[0].segments.first.as(NapCat::Segment::Text).text.should contain("未绑定")
    napcat.sent_messages[1].segments[1].as(NapCat::Segment::Text).text.should contain("离开")
  end

  it "catches command exceptions and sends a safe localized error reply" do
    napcat = FakeNapCatClient.new
    router = Bot::Router.new([CrashingCommand.new] of Bot::Command)
    dispatcher = Bot::Dispatcher.new(router: router, napcat: napcat)

    I18n.with_locale(:en) do
      dispatcher.dispatch(bot_group_event([NapCat::Segment::Text.new("/boom")] of NapCat::Segment)).should be_true
    end

    napcat.sent_messages.size.should eq(1)
    napcat.sent_messages.first.segments.first.as(NapCat::Segment::Text).text.should contain("command failed")
  end
end
