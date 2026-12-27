require "../spec_helper"

private def reply_cmd(
  text : String,
  reply_id : String?,
  group_id : Int64 = 100_i64,
  user_id : Int64 = 10_i64,
) : NapCat::Event::GroupMessage
  segs = [] of NapCat::Segment
  segs << NapCat::Segment::Reply.new(reply_id) if reply_id
  segs << NapCat::Segment::Text.new(text)
  NapCat::Event::GroupMessage.new(
    time: Time.utc,
    self_id: 999999_i64,
    group_id: group_id,
    user_id: user_id,
    message_id: 1_i64,
    raw_message: text,
    segments: segs,
  )
end

describe "Archive bot commands" do
  it "handles /thread:save (/sj) for single-message archiving" do
    napcat = FakeNapCatClient.new
    napcat.add_message(
      NapCat::Message.new(
        message_id: 42_i64,
        group_id: 100_i64,
        user_id: 20_i64,
        sender: NapCat::Sender.new(user_id: 20_i64, nickname: "Bob"),
        segments: [NapCat::Segment::Text.new("经典发言")] of NapCat::Segment,
      )
    )

    service = Archive::Service.new(napcat: napcat)
    router = Bot::Router.new([Bot::Commands::ThreadSave.new(service)] of Bot::Command)
    dispatcher = Bot::Dispatcher.new(router: router, napcat: napcat)

    I18n.with_locale(:zh) do
      dispatcher.dispatch(reply_cmd("/sj", "42")).should be_true
    end

    napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text.should eq("✅ 已入典")
    ArchiveThread.filter(group_id: "100", kind: ArchiveThread::Kind::Archive).count.should eq(1)
    ArchiveMessage.all.first!.plain_text.should eq("经典发言")
  end

  it "stages multiple messages via /thread:append (/ssj) and commits via /thread:done (/done)" do
    napcat = FakeNapCatClient.new
    napcat.add_message(
      NapCat::Message.new(
        message_id: 101_i64,
        group_id: 100_i64,
        user_id: 20_i64,
        sender: NapCat::Sender.new(user_id: 20_i64, nickname: "Bob"),
        segments: [NapCat::Segment::Text.new("第一句")] of NapCat::Segment,
      )
    )
    napcat.add_message(
      NapCat::Message.new(
        message_id: 102_i64,
        group_id: 100_i64,
        user_id: 21_i64,
        sender: NapCat::Sender.new(user_id: 21_i64, nickname: "Alice"),
        segments: [NapCat::Segment::Text.new("第二句")] of NapCat::Segment,
      )
    )

    service = Archive::Service.new(napcat: napcat)
    tx = Bot::Commands::ThreadAppend.new(service: service, timeout: 5.seconds)
    router = Bot::Router.new(tx.commands)
    dispatcher = Bot::Dispatcher.new(router: router, napcat: napcat)

    begin
      I18n.with_locale(:zh) do
        dispatcher.dispatch(reply_cmd("/ssj", "101")).should be_true
        dispatcher.dispatch(reply_cmd("/thread:append", "102")).should be_true
        ArchiveThread.all.count.should eq(0)

        dispatcher.dispatch(reply_cmd("/done", nil)).should be_true
      end

      napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text.should eq("✅ 已入典（共 2 条消息）")
      thread = ArchiveThread.all.first!
      msgs = thread.messages.order(:position).to_a
      msgs.map(&.plain_text).should eq(["第一句", "第二句"])
      msgs.map(&.position).should eq([0, 1])
    ensure
      tx.stop
    end
  end

  it "discards staged messages on /thread:cancel (/tc)" do
    napcat = FakeNapCatClient.new
    napcat.add_message(
      NapCat::Message.new(
        message_id: 201_i64,
        group_id: 100_i64,
        user_id: 20_i64,
        sender: NapCat::Sender.new(user_id: 20_i64, nickname: "Bob"),
        segments: [NapCat::Segment::Text.new("算了不存了")] of NapCat::Segment,
      )
    )

    service = Archive::Service.new(napcat: napcat)
    tx = Bot::Commands::ThreadAppend.new(service: service, timeout: 5.seconds)
    router = Bot::Router.new(tx.commands)
    dispatcher = Bot::Dispatcher.new(router: router, napcat: napcat)

    begin
      I18n.with_locale(:zh) do
        dispatcher.dispatch(reply_cmd("/ssj", "201")).should be_true
        dispatcher.dispatch(reply_cmd("/tc", nil)).should be_true
      end

      ArchiveThread.all.count.should eq(0)
      napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text.should contain("已取消")
    ensure
      tx.stop
    end
  end

  it "returns a random thread for the current group and supports @user filtering via /dian and /lucky" do
    napcat = FakeNapCatClient.new
    service = Archive::Service.new(napcat: napcat)
    presenter = Archive::Presenter.new(s3: FakeS3Client.new)
    router = Bot::Router.new([Bot::Commands::ThreadRandom.new(service: service, presenter: presenter)] of Bot::Command)
    dispatcher = Bot::Dispatcher.new(router: router, napcat: napcat)

    # Empty state
    I18n.with_locale(:zh) do
      dispatcher.dispatch(reply_cmd("/dian", nil)).should be_true
    end
    napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text.should eq("本群还没有入典记录")

    # Seed one thread in group 100 from user 20, and one in another group 200
    t100 = ArchiveThread.create!(group_id: "100", creator_id: "10", archived_at: Time.utc(2026, 7, 1))
    ArchiveMessage.create!(
      thread: t100,
      position: 0,
      sender_id: "20",
      sender_name: "Bob",
      segments: StoredSegmentList.new([StoredSegment::Text.new("本群黑历史")] of StoredSegment),
      plain_text: "本群黑历史",
    )
    t200 = ArchiveThread.create!(group_id: "200", creator_id: "10", archived_at: Time.utc(2026, 7, 1))
    ArchiveMessage.create!(
      thread: t200,
      position: 0,
      sender_id: "20",
      sender_name: "Bob",
      segments: StoredSegmentList.new([StoredSegment::Text.new("别群黑历史")] of StoredSegment),
      plain_text: "别群黑历史",
    )

    # Different user_id (11) to avoid 5s per-user throttle from previous /dian call
    I18n.with_locale(:zh) do
      dispatcher.dispatch(reply_cmd("/lucky", nil, group_id: 100_i64, user_id: 11_i64)).should be_true
    end
    combined = napcat.sent_messages.last.segments.map(&.as(NapCat::Segment::Text).text).join
    combined.should contain("本群黑历史")
    combined.should_not contain("别群黑历史")

    # Filter by @user who has no archived messages
    mention_event = NapCat::Event::GroupMessage.new(
      time: Time.utc,
      self_id: 999999_i64,
      group_id: 100_i64,
      user_id: 12_i64,
      message_id: 2_i64,
      raw_message: "/dian @99",
      segments: [NapCat::Segment::Text.new("/dian "), NapCat::Segment::At.new("99")] of NapCat::Segment,
    )
    I18n.with_locale(:zh) do
      dispatcher.dispatch(mention_event).should be_true
    end
    napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text.should eq("本群还没有该群友的入典记录")
  end

  it "supports /lucky <count> (1..5) as a forward card, validates bounds, and throttles across arg variants" do
    napcat = FakeNapCatClient.new
    service = Archive::Service.new(napcat: napcat)
    presenter = Archive::Presenter.new(s3: FakeS3Client.new)
    router = Bot::Router.new([Bot::Commands::ThreadRandom.new(service: service, presenter: presenter)] of Bot::Command)
    dispatcher = Bot::Dispatcher.new(router: router, napcat: napcat)

    3.times do |i|
      t = ArchiveThread.create!(group_id: "100", creator_id: "10", archived_at: Time.utc(2026, 7, 1 + i))
      ArchiveMessage.create!(
        thread: t,
        position: 0,
        sender_id: "20",
        sender_name: "Bob",
        segments: StoredSegmentList.new([StoredSegment::Text.new("黑历史 #{i}")] of StoredSegment),
        plain_text: "黑历史 #{i}",
      )
    end

    # Requesting 3 returns a single forward card containing 1 header + 3 distinct threads
    I18n.with_locale(:zh) do
      dispatcher.dispatch(reply_cmd("/lucky 3", nil, group_id: 100_i64, user_id: 30_i64)).should be_true
    end
    sent = napcat.sent_messages.last
    sent.message_type.should eq(:group_forward)
    nodes = sent.segments.map(&.as(NapCat::Segment::Node))
    nodes.size.should eq(4)
    texts = nodes[1..].map { |n| n.content.map(&.as(NapCat::Segment::Text).text).join }
    texts.uniq.size.should eq(3)

    # Same user alternating args (/lucky 2) within 5s is throttled (no new message sent)
    prev_count = napcat.sent_messages.size
    dispatcher.dispatch(reply_cmd("/lucky 2", nil, group_id: 100_i64, user_id: 30_i64)).should be_true
    napcat.sent_messages.size.should eq(prev_count)

    # Out-of-range count (> 5) replies with usage error
    I18n.with_locale(:zh) do
      dispatcher.dispatch(reply_cmd("/lucky 6", nil, group_id: 100_i64, user_id: 31_i64)).should be_true
    end
    napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text.should contain("1~5")

    # Non-numeric count replies with usage error
    I18n.with_locale(:zh) do
      dispatcher.dispatch(reply_cmd("/lucky abc", nil, group_id: 100_i64, user_id: 32_i64)).should be_true
    end
    napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text.should contain("1~5")
  end

  it "handles /thread:today (/today, /otd) with optional MM-DD date and validation" do
    napcat = FakeNapCatClient.new
    service = Archive::Service.new(napcat: napcat)
    presenter = Archive::Presenter.new(s3: FakeS3Client.new)
    router = Bot::Router.new([Bot::Commands::ThreadToday.new(service: service, presenter: presenter)] of Bot::Command)
    dispatcher = Bot::Dispatcher.new(router: router, napcat: napcat)

    t = ArchiveThread.create!(group_id: "100", creator_id: "10", archived_at: Time.utc(2024, 10, 1, 4, 0, 0))
    ArchiveMessage.create!(
      thread: t,
      position: 0,
      sender_id: "20",
      sender_name: "Bob",
      segments: StoredSegmentList.new([StoredSegment::Text.new("国庆黑历史")] of StoredSegment),
      plain_text: "国庆黑历史",
    )

    I18n.with_locale(:zh) do
      dispatcher.dispatch(reply_cmd("/otd 10-01", nil, group_id: 100_i64, user_id: 40_i64)).should be_true
    end
    combined = napcat.sent_messages.last.segments.map(&.as(NapCat::Segment::Text).text).join
    combined.should contain("历史上的今天")
    combined.should contain("国庆黑历史")

    I18n.with_locale(:zh) do
      dispatcher.dispatch(reply_cmd("/today 13-99", nil, group_id: 100_i64, user_id: 41_i64)).should be_true
    end
    napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text.should contain("MM-DD")
  end
end
