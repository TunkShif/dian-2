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

  it "commits and cancels /ssj staged messages via shared /y and /n commands" do
    napcat = FakeNapCatClient.new
    napcat.add_message(
      NapCat::Message.new(
        message_id: 301_i64,
        group_id: 100_i64,
        user_id: 20_i64,
        sender: NapCat::Sender.new(user_id: 20_i64, nickname: "Bob"),
        segments: [NapCat::Segment::Text.new("用 /y 提交")] of NapCat::Segment,
      )
    )
    napcat.add_message(
      NapCat::Message.new(
        message_id: 302_i64,
        group_id: 100_i64,
        user_id: 20_i64,
        sender: NapCat::Sender.new(user_id: 20_i64, nickname: "Bob"),
        segments: [NapCat::Segment::Text.new("用 /n 取消")] of NapCat::Segment,
      )
    )

    service = Archive::Service.new(napcat: napcat)
    tx = Bot::Commands::ThreadAppend.new(service: service, timeout: 5.seconds)
    pending = [tx] of Bot::PendingTransaction
    cmds = [
      Bot::Commands::Confirm.new(transactions: pending),
      Bot::Commands::Cancel.new(transactions: pending),
    ] of Bot::Command
    cmds.concat(tx.commands)

    router = Bot::Router.new(cmds)
    dispatcher = Bot::Dispatcher.new(router: router, napcat: napcat)

    begin
      I18n.with_locale(:zh) do
        dispatcher.dispatch(reply_cmd("/ssj", "301")).should be_true
        dispatcher.dispatch(reply_cmd("/y", nil)).should be_true
        napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text.should eq("✅ 已入典（共 1 条消息）")
        ArchiveThread.all.count.should eq(1)

        dispatcher.dispatch(reply_cmd("/ssj", "302")).should be_true
        dispatcher.dispatch(reply_cmd("/n", nil)).should be_true
        napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text.should contain("已取消")
        ArchiveThread.all.count.should eq(1)
      end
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

  it "handles /thread:pic (/pic) and /thread:search (/s)" do
    napcat = FakeNapCatClient.new
    service = Archive::Service.new(napcat: napcat)
    presenter = Archive::Presenter.new(s3: FakeS3Client.new)
    router = Bot::Router.new([
      Bot::Commands::ThreadPic.new(service: service, presenter: presenter),
      Bot::Commands::ThreadSearch.new(service: service, presenter: presenter),
    ] of Bot::Command)
    dispatcher = Bot::Dispatcher.new(router: router, napcat: napcat)

    t1 = ArchiveThread.create!(group_id: "100", creator_id: "10", archived_at: Time.utc(2026, 8, 1))
    ArchiveMessage.create!(
      thread: t1,
      position: 0,
      sender_id: "20",
      sender_name: "Bob",
      segments: StoredSegmentList.new([
        StoredSegment::Text.new("这是一张经典表情包"),
        StoredSegment::Image.new("abc123", "[图]"),
      ] of StoredSegment),
      plain_text: "这是一张经典表情包",
    )

    t2 = ArchiveThread.create!(group_id: "100", creator_id: "10", archived_at: Time.utc(2026, 8, 2))
    ArchiveMessage.create!(
      thread: t2,
      position: 0,
      sender_id: "21",
      sender_name: "Alice",
      segments: StoredSegmentList.new([StoredSegment::Text.new("经典表情包第二弹")] of StoredSegment),
      plain_text: "经典表情包第二弹",
    )

    I18n.with_locale(:zh) do
      dispatcher.dispatch(reply_cmd("/pic", nil, group_id: 100_i64, user_id: 50_i64)).should be_true
    end
    combined_pic = napcat.sent_messages.last.segments.map(&.as(NapCat::Segment::Text).text).join
    combined_pic.should contain("这是一张经典表情包")

    I18n.with_locale(:zh) do
      dispatcher.dispatch(reply_cmd("/s 经典表情包", nil, group_id: 100_i64, user_id: 51_i64)).should be_true
    end
    sent_search = napcat.sent_messages.last
    sent_search.message_type.should eq(:group_forward)
    nodes = sent_search.segments.map(&.as(NapCat::Segment::Node))
    nodes.size.should eq(3)
    nodes[0].content.first.as(NapCat::Segment::Text).text.should contain("共找到 2 条")
  end

  it "runs an interactive /thread:quiz round via Dispatcher message interceptor" do
    napcat = FakeNapCatClient.new
    service = Archive::Service.new(napcat: napcat)
    quiz = Bot::Commands::ThreadQuiz.new(service: service, timeout: 5.seconds)
    router = Bot::Router.new([quiz] of Bot::Command)
    dispatcher = Bot::Dispatcher.new(
      router: router,
      napcat: napcat,
      interceptors: [quiz] of Bot::MessageInterceptor,
    )

    t1 = ArchiveThread.create!(group_id: "100", creator_id: "10", archived_at: Time.utc(2026, 8, 1))
    ArchiveMessage.create!(
      thread: t1,
      position: 0,
      sender_id: "20",
      sender_name: "Bob",
      segments: StoredSegmentList.new([StoredSegment::Text.new("我鹿着鹿着都能甩枪定个位")] of StoredSegment),
      plain_text: "我鹿着鹿着都能甩枪定个位",
    )
    t2 = ArchiveThread.create!(group_id: "100", creator_id: "10", archived_at: Time.utc(2026, 8, 2))
    ArchiveMessage.create!(
      thread: t2,
      position: 0,
      sender_id: "21",
      sender_name: "Alice",
      segments: StoredSegmentList.new([StoredSegment::Text.new("哈哈")] of StoredSegment),
      plain_text: "哈哈",
    )

    begin
      I18n.with_locale(:zh) do
        dispatcher.dispatch(reply_cmd("/quiz", nil, group_id: 100_i64, user_id: 60_i64)).should be_true
        prompt_text = napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text
        prompt_text.should contain("猜猜这是谁说的")
        prompt_text.should contain("我鹿着鹿着都能甩枪定个位")

        # Determine which letter corresponds to Bob
        bob_letter = prompt_text.includes?("A. Bob") ? "A" : "B"
        wrong_letter = bob_letter == "A" ? "B" : "A"

        # Normal chat is not intercepted
        dispatcher.dispatch(reply_cmd("哈哈哈这是啥", nil, group_id: 100_i64, user_id: 61_i64)).should be_false

        # Wrong guess from user 61
        dispatcher.dispatch(reply_cmd(wrong_letter.downcase, nil, group_id: 100_i64, user_id: 61_i64)).should be_true
        napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text.should contain("猜错了")

        # Same user 61 cannot brute-force the other letter
        prev_count = napcat.sent_messages.size
        dispatcher.dispatch(reply_cmd(bob_letter, nil, group_id: 100_i64, user_id: 61_i64)).should be_true
        napcat.sent_messages.size.should eq(prev_count)

        # Another user 62 guesses right and ends the round
        dispatcher.dispatch(reply_cmd(bob_letter, nil, group_id: 100_i64, user_id: 62_i64)).should be_true
        napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text.should contain("猜对了")
        quiz.active?("100").should be_false
      end
    ensure
      quiz.stop
    end
  end

  it "supports /quiz difficulty options (3..5 or easy/normal/hard) and enforces one round per group" do
    napcat = FakeNapCatClient.new
    service = Archive::Service.new(napcat: napcat)
    quiz = Bot::Commands::ThreadQuiz.new(service: service, timeout: 5.seconds)
    router = Bot::Router.new([quiz] of Bot::Command)
    dispatcher = Bot::Dispatcher.new(
      router: router,
      napcat: napcat,
      interceptors: [quiz] of Bot::MessageInterceptor,
    )

    5.times do |i|
      t = ArchiveThread.create!(group_id: "100", creator_id: "10", archived_at: Time.utc(2026, 8, 1 + i))
      ArchiveMessage.create!(
        thread: t,
        position: 0,
        sender_id: "#{20 + i}",
        sender_name: "User#{i}",
        segments: StoredSegmentList.new([StoredSegment::Text.new("经典语录测试内容 #{i}")] of StoredSegment),
        plain_text: "经典语录测试内容 #{i}",
      )
    end

    begin
      I18n.with_locale(:zh) do
        dispatcher.dispatch(reply_cmd("/quiz 2", nil, group_id: 100_i64, user_id: 70_i64)).should be_true
        napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text.should contain("3~5")

        dispatcher.dispatch(reply_cmd("/quiz hard", nil, group_id: 100_i64, user_id: 71_i64)).should be_true
        prompt_text = napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text
        prompt_text.should contain("E. ")
        quiz.active?("100").should be_true
      end
    ensure
      quiz.stop
    end
  end

  it "handles /thread:voice (/voice, /audio) for audio-only random playback" do
    s3 = FakeS3Client.new
    mp3 = Bytes['I'.ord.to_u8, 'D'.ord.to_u8, '3'.ord.to_u8, 0x04_u8, 0x00_u8, 0x01_u8]
    sha = Digest::SHA256.hexdigest(mp3)
    s3.put_object("audio/#{sha}.mp3", mp3, "audio/mpeg")
    MediaAsset.create!(
      sha256: sha,
      kind: MediaAsset::Kind::Audio,
      s3_key: "audio/#{sha}.mp3",
      content_type: "audio/mpeg",
      byte_size: mp3.size.to_i64,
    )

    napcat = FakeNapCatClient.new
    service = Archive::Service.new(napcat: napcat)
    presenter = Archive::Presenter.new(s3: s3)
    router = Bot::Router.new([Bot::Commands::ThreadVoice.new(service: service, presenter: presenter)] of Bot::Command)
    dispatcher = Bot::Dispatcher.new(router: router, napcat: napcat)

    # Empty state
    I18n.with_locale(:zh) do
      dispatcher.dispatch(reply_cmd("/voice", nil, group_id: 100_i64, user_id: 80_i64)).should be_true
    end
    napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text.should eq("本群还没有语音入典记录")

    # Seed one text thread and one audio thread
    t_text = ArchiveThread.create!(group_id: "100", creator_id: "10", archived_at: Time.utc(2026, 8, 1))
    ArchiveMessage.create!(
      thread: t_text,
      position: 0,
      sender_id: "20",
      sender_name: "Bob",
      segments: StoredSegmentList.new([StoredSegment::Text.new("纯文字")] of StoredSegment),
      plain_text: "纯文字",
    )

    t_voice = ArchiveThread.create!(group_id: "100", creator_id: "10", archived_at: Time.utc(2026, 8, 2))
    ArchiveMessage.create!(
      thread: t_voice,
      position: 0,
      sender_id: "21",
      sender_name: "Alice",
      segments: StoredSegmentList.new([StoredSegment::Audio.new(sha, nil)] of StoredSegment),
    )

    prev = napcat.sent_messages.size
    I18n.with_locale(:zh) do
      dispatcher.dispatch(reply_cmd("/audio", nil, group_id: 100_i64, user_id: 81_i64)).should be_true
    end
    # Delivers header text + standalone voice record bubble
    (napcat.sent_messages.size - prev).should eq(2)
    napcat.sent_messages[-2].segments.first.as(NapCat::Segment::Text).text.should contain("Alice")
    napcat.sent_messages[-1].segments.first.as(NapCat::Segment::Record).file.should start_with("base64://")
  end
end
