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
end
