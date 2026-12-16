require "../../spec_helper"

private class StubImageFetcher
  include Media::ImageFetcher

  def initialize(@result : String = Media::TRANSPARENT_DATA_URI)
  end

  def fetch_data_uri(url : String?) : String
    @result
  end
end

private class CountingRenderer
  include Media::SvgRenderer

  getter call_count = 0

  def initialize(@fail : Bool = false)
  end

  def render(
    svg : String,
    *,
    scale : Float64 = 1.0,
    fonts : Array(String) = [] of String,
  ) : Media::RenderedImage
    @call_count += 1
    raise Media::RenderError.new("boom") if @fail
    Media::RenderedImage.new(bytes: Bytes[0x89, 0x50, 0x4E, 0x47], width: 920, height: 240)
  end
end

describe "SteamWatcher SVG cards" do
  png_signature = Bytes[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

  it "renders StatusCard SVG with escaping, i18n, and persona color to a 920x240 PNG" do
    event = SteamWatcher::StatusChanged.new(
      steam_id: "76561198000000000",
      qq_id: "123456",
      player_name: "Alice & <Bob>",
      current_game_id: "1245620",
      current_game_name: "ELDEN RING",
      persona_state: Steam::PersonaState::Away,
    )

    svg = I18n.with_locale(:zh) do
      SteamWatcher::StatusCard.from_event(event, StubImageFetcher.new).to_s
    end

    svg.should contain("Alice &amp; &lt;Bob&gt;")
    svg.should contain("正在游玩")
    svg.should contain("ELDEN RING")
    svg.should contain("#f0b84b")

    image = Media::ResvgRenderer.new(load_system_fonts: false).render(svg)
    image.width.should eq(920)
    image.height.should eq(240)
    image.bytes[0, 8].should eq(png_signature)
  end

  it "renders AchievementCard SVG with escaping and i18n to a 920x240 PNG" do
    item = SteamWatcher::AchievementUnlocked::Item.new(
      api_name: "ACH_1",
      display_name: "Elden Lord",
    )
    event = SteamWatcher::AchievementUnlocked.new(
      steam_id: "76561198000000000",
      qq_id: "123456",
      player_name: "TunkShif",
      app_id: "1245620",
      game_name: "ELDEN RING",
      achievements: [item],
    )

    svg = I18n.with_locale(:en) do
      SteamWatcher::AchievementCard.from_event(event, item, StubImageFetcher.new).to_s
    end

    svg.should contain("TunkShif")
    svg.should contain("unlocked an achievement in ELDEN RING")
    svg.should contain("Elden Lord")

    image = Media::ResvgRenderer.new(load_system_fonts: false).render(svg)
    image.width.should eq(920)
    image.height.should eq(240)
    image.bytes[0, 8].should eq(png_signature)
  end

  it "sends text + image banner once across multiple groups and falls back to text on render error" do
    GroupSetting.create!(group_id: "1001", enabled: true, steam_status_enabled: true)
    GroupSetting.create!(group_id: "1002", enabled: true, steam_status_enabled: true)

    napcat = FakeNapCatClient.new
    napcat.add_member(NapCat::GroupMember.new(group_id: 1001_i64, user_id: 123456_i64, nickname: "Nick", card: "群友A"))
    napcat.add_member(NapCat::GroupMember.new(group_id: 1002_i64, user_id: 123456_i64, nickname: "Nick", card: "群友A"))

    event = SteamWatcher::StatusChanged.new(
      steam_id: "76561198000000000",
      qq_id: "123456",
      player_name: "TunkShif",
      current_game_id: "1245620",
      current_game_name: "ELDEN RING",
    )

    renderer = CountingRenderer.new
    notifier = SteamWatcher::StatusNotifier.new(napcat, renderer: renderer, image_fetcher: StubImageFetcher.new)
    notifier.notify(event).should eq(2)

    renderer.call_count.should eq(1)
    napcat.sent_messages.size.should eq(2)
    segments = napcat.sent_messages.first.segments
    segments.size.should eq(2)
    segments[0].should be_a(NapCat::Segment::Text)
    segments[1].should be_a(NapCat::Segment::Image)
    segments[1].as(NapCat::Segment::Image).file.should start_with("base64://")

    # Fallback to text-only on render failure
    napcat.sent_messages.clear
    failing_notifier = SteamWatcher::StatusNotifier.new(
      napcat,
      renderer: CountingRenderer.new(fail: true),
      image_fetcher: StubImageFetcher.new,
    )
    failing_notifier.notify(event).should eq(2)
    napcat.sent_messages.first.segments.size.should eq(1)
    napcat.sent_messages.first.segments[0].should be_a(NapCat::Segment::Text)
  end
end
