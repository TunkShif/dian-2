require "../../spec_helper"

private PRESENTER_PNG = Bytes[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x02, 0x00, 0x00, 0x00, 0x02,
]

describe Archive::Presenter do
  it "renders a single-message thread as inline mixed segments with base64 S3 image and safe @text" do
    s3 = FakeS3Client.new
    sha = Digest::SHA256.hexdigest(PRESENTER_PNG)
    s3_key = "images/#{sha}.png"
    s3.put_object(s3_key, PRESENTER_PNG, "image/png")

    MediaAsset.create!(
      sha256: sha,
      kind: MediaAsset::Kind::Image,
      s3_key: s3_key,
      content_type: "image/png",
      byte_size: PRESENTER_PNG.size.to_i64,
      width: 2,
      height: 2,
    )

    quoted_thread = ArchiveThread.create!(
      group_id: "100",
      kind: ArchiveThread::Kind::Quoted,
      archived_at: Time.utc(2026, 5, 1),
    )
    quoted_msg = ArchiveMessage.create!(
      thread: quoted_thread,
      position: 0,
      sender_id: "200",
      sender_name: "Bob",
      segments: StoredSegmentList.new([StoredSegment::Text.new("原话内容")] of StoredSegment),
      plain_text: "原话内容",
    )

    thread = ArchiveThread.create!(
      group_id: "100",
      creator_id: "999",
      kind: ArchiveThread::Kind::Archive,
      archived_at: Time.utc(2026, 5, 1),
    )
    ArchiveMessage.create!(
      thread: thread,
      position: 0,
      sender_id: "101",
      sender_name: "Alice",
      segments: StoredSegmentList.new([
        StoredSegment::Reply.new("orig-1", quoted_msg.id!.to_i64),
        StoredSegment::At.new("200", "Bob"),
        StoredSegment::Text.new(" 哈哈哈哈"),
        StoredSegment::Face.new("36"),
        StoredSegment::Image.new(sha, "[图片]"),
      ] of StoredSegment),
      plain_text: "哈哈哈哈",
    )

    presenter = Archive::Presenter.new(s3: s3)
    napcat = FakeNapCatClient.new
    presenter.deliver(thread, "100", napcat)

    napcat.sent_messages.size.should eq(1)
    sent = napcat.sent_messages.first
    sent.message_type.should eq(:group)

    segs = sent.segments
    segs[0].as(NapCat::Segment::Text).text.should contain("2026-05-01 · Alice")
    segs[1].as(NapCat::Segment::Text).text.should contain("↩️ 引用 Bob：原话内容")
    # At is rendered as plain text @Bob so random quotes do not ping members
    segs[2].as(NapCat::Segment::Text).text.should eq("@Bob")
    segs[3].as(NapCat::Segment::Text).text.should eq(" 哈哈哈哈")
    segs[4].as(NapCat::Segment::Face).id.should eq("36")
    segs[5].as(NapCat::Segment::Image).file.should start_with("base64://")
  end

  it "renders multi-message threads as a native QQ forward card" do
    thread = ArchiveThread.create!(
      group_id: "100",
      creator_id: "999",
      kind: ArchiveThread::Kind::Archive,
      archived_at: Time.utc(2026, 6, 1),
    )
    ArchiveMessage.create!(
      thread: thread,
      position: 0,
      sender_id: "101",
      sender_name: "Alice",
      segments: StoredSegmentList.new([StoredSegment::Text.new("第一句")] of StoredSegment),
      plain_text: "第一句",
    )
    ArchiveMessage.create!(
      thread: thread,
      position: 1,
      sender_id: nil,
      sender_name: "路人甲",
      segments: StoredSegmentList.new([StoredSegment::Text.new("第二句")] of StoredSegment),
      plain_text: "第二句",
    )

    presenter = Archive::Presenter.new(s3: FakeS3Client.new)
    napcat = FakeNapCatClient.new
    presenter.deliver(thread, "100", napcat)

    napcat.sent_messages.size.should eq(1)
    sent = napcat.sent_messages.first
    sent.message_type.should eq(:group_forward)

    nodes = sent.segments.map(&.as(NapCat::Segment::Node))
    nodes.size.should eq(3)
    nodes[0].content.first.as(NapCat::Segment::Text).text.should contain("共 2 条消息")
    nodes[1].user_id.should eq("101")
    nodes[1].nickname.should eq("Alice")
    nodes[2].user_id.should eq(Archive::Presenter::FALLBACK_NODE_UIN)
    nodes[2].nickname.should eq("路人甲")
  end

  it "renders single messages containing an expanded forward sub-thread as nested forward nodes" do
    sub = ArchiveThread.create!(
      group_id: "100",
      kind: ArchiveThread::Kind::Forwarded,
      archived_at: Time.utc(2026, 6, 2),
    )
    ArchiveMessage.create!(
      thread: sub,
      position: 0,
      sender_id: "300",
      sender_name: "Charlie",
      segments: StoredSegmentList.new([StoredSegment::Text.new("转发里的内容")] of StoredSegment),
      plain_text: "转发里的内容",
    )

    root = ArchiveThread.create!(
      group_id: "100",
      creator_id: "999",
      kind: ArchiveThread::Kind::Archive,
      archived_at: Time.utc(2026, 6, 2),
    )
    ArchiveMessage.create!(
      thread: root,
      position: 0,
      sender_id: "101",
      sender_name: "Alice",
      segments: StoredSegmentList.new([StoredSegment::Forward.new("raw-fwd", sub.id!.to_i64)] of StoredSegment),
    )

    presenter = Archive::Presenter.new(s3: FakeS3Client.new)
    payload = presenter.render(root)
    payload.should be_a(Archive::Presenter::ForwardPayload)
    nodes = payload.as(Archive::Presenter::ForwardPayload).nodes
    nested = nodes[1].content.first.as(NapCat::Segment::Node)
    nested.nickname.should eq("Charlie")
    nested.content.first.as(NapCat::Segment::Text).text.should eq("转发里的内容")
  end

  it "batches multiple threads into one forward card and enforces image byte budget" do
    s3 = FakeS3Client.new
    sha = Digest::SHA256.hexdigest(PRESENTER_PNG)
    s3_key = "images/#{sha}.png"
    s3.put_object(s3_key, PRESENTER_PNG, "image/png")

    MediaAsset.create!(
      sha256: sha,
      kind: MediaAsset::Kind::Image,
      s3_key: s3_key,
      content_type: "image/png",
      byte_size: PRESENTER_PNG.size.to_i64,
      width: 2,
      height: 2,
    )

    t1 = ArchiveThread.create!(group_id: "100", creator_id: "999", archived_at: Time.utc(2026, 7, 1))
    ArchiveMessage.create!(
      thread: t1,
      position: 0,
      sender_id: "101",
      sender_name: "Alice",
      segments: StoredSegmentList.new([StoredSegment::Image.new(sha, "[图1]")] of StoredSegment),
    )

    t2 = ArchiveThread.create!(group_id: "100", creator_id: "999", archived_at: Time.utc(2026, 7, 2))
    ArchiveMessage.create!(
      thread: t2,
      position: 0,
      sender_id: "102",
      sender_name: "Bob",
      segments: StoredSegmentList.new([StoredSegment::Text.new("第一句")] of StoredSegment),
      plain_text: "第一句",
    )
    ArchiveMessage.create!(
      thread: t2,
      position: 1,
      sender_id: "102",
      sender_name: "Bob",
      segments: StoredSegmentList.new([StoredSegment::Image.new(sha, "[图2]")] of StoredSegment),
    )

    # Budget allows only 1 image (24 bytes), so the second image degrades to fallback text
    presenter = Archive::Presenter.new(s3: s3, max_image_bytes: PRESENTER_PNG.size.to_i64)
    napcat = FakeNapCatClient.new
    presenter.deliver_batch([t1, t2], "100", napcat)

    napcat.sent_messages.size.should eq(1)
    sent = napcat.sent_messages.first
    sent.message_type.should eq(:group_forward)

    nodes = sent.segments.map(&.as(NapCat::Segment::Node))
    nodes.size.should eq(3)
    nodes[0].content.first.as(NapCat::Segment::Text).text.should contain("随机抽取 2 条")
    # Thread 1: single message node with base64 image and no id/date prefix inside bubble
    nodes[1].nickname.should eq("Alice")
    nodes[1].content.size.should eq(1)
    nodes[1].content[0].as(NapCat::Segment::Image).file.should start_with("base64://")
    # Thread 2: multi-message nested node where second image exceeded byte budget
    nested_children = nodes[2].content.map(&.as(NapCat::Segment::Node))
    nested_children.size.should eq(2)
    nested_children[1].content.first.as(NapCat::Segment::Text).text.should eq("[图2]")
  end

  it "places years-ago suffix in nickname and omits id/date prefix in multi-thread on_this_day cards" do
    t1 = ArchiveThread.create!(group_id: "100", creator_id: "1", archived_at: Time.utc(2024, 12, 27, 4, 0, 0))
    ArchiveMessage.create!(
      thread: t1,
      position: 0,
      sender_id: "101",
      sender_name: "Alice",
      segments: StoredSegmentList.new([StoredSegment::Text.new("两年前的话")] of StoredSegment),
      plain_text: "两年前的话",
    )
    t2 = ArchiveThread.create!(group_id: "100", creator_id: "1", archived_at: Time.utc(2025, 12, 27, 4, 0, 0))
    ArchiveMessage.create!(
      thread: t2,
      position: 0,
      sender_id: "102",
      sender_name: "Bob",
      segments: StoredSegmentList.new([StoredSegment::Text.new("一年前的话")] of StoredSegment),
      plain_text: "一年前的话",
    )

    presenter = Archive::Presenter.new(s3: FakeS3Client.new)
    result = Archive::OnThisDayResult.new([t1, t2], 12, 27, 0, 2026)

    payload = presenter.render_on_this_day(result).as(Archive::Presenter::ForwardPayload)
    payload.nodes.size.should eq(3)
    payload.nodes[1].nickname.should eq("Alice · 2 年前")
    payload.nodes[1].content.size.should eq(1)
    payload.nodes[1].content[0].as(NapCat::Segment::Text).text.should eq("两年前的话")
    payload.nodes[2].nickname.should eq("Bob · 1 年前")
    payload.nodes[2].content[0].as(NapCat::Segment::Text).text.should eq("一年前的话")
  end

  it "renders localized English output and on_this_day banners without hardcoded Chinese" do
    t = ArchiveThread.create!(group_id: "100", creator_id: "1", archived_at: Time.utc(2024, 12, 27, 4, 0, 0))
    ArchiveMessage.create!(
      thread: t,
      position: 0,
      sender_id: nil,
      sender_name: nil,
      segments: StoredSegmentList.new([StoredSegment::Unsupported.new("record", nil)] of StoredSegment),
    )

    presenter = Archive::Presenter.new(s3: FakeS3Client.new)
    result = Archive::OnThisDayResult.new([t], 12, 27, 3, 2026)

    I18n.with_locale(:en) do
      payload = presenter.render_on_this_day(result).as(Archive::Presenter::InlinePayload)
      text = payload.segments.map(&.as(NapCat::Segment::Text).text).join
      text.should contain("On This Day")
      text.should contain("±3d")
      text.should contain("2y ago")
      text.should contain("Member")
      text.should contain("[Audio]")
    end
  end

  it "delivers single-thread audio as header text followed by a standalone record bubble, and degrades inside forward cards" do
    s3 = FakeS3Client.new
    mp3 = Bytes['I'.ord.to_u8, 'D'.ord.to_u8, '3'.ord.to_u8, 0x04_u8, 0x00_u8, 0x01_u8]
    sha = Digest::SHA256.hexdigest(mp3)
    s3_key = "audio/#{sha}.mp3"
    s3.put_object(s3_key, mp3, "audio/mpeg")

    MediaAsset.create!(
      sha256: sha,
      kind: MediaAsset::Kind::Audio,
      s3_key: s3_key,
      content_type: "audio/mpeg",
      byte_size: mp3.size.to_i64,
    )

    t1 = ArchiveThread.create!(group_id: "100", creator_id: "1", archived_at: Time.utc(2026, 12, 27, 4, 0, 0))
    ArchiveMessage.create!(
      thread: t1,
      position: 0,
      sender_id: "101",
      sender_name: "Alice",
      segments: StoredSegmentList.new([StoredSegment::Audio.new(sha, nil)] of StoredSegment),
    )

    t2 = ArchiveThread.create!(group_id: "100", creator_id: "1", archived_at: Time.utc(2026, 12, 27, 5, 0, 0))
    ArchiveMessage.create!(
      thread: t2,
      position: 0,
      sender_id: "102",
      sender_name: "Bob",
      segments: StoredSegmentList.new([StoredSegment::Text.new("文字消息")] of StoredSegment),
      plain_text: "文字消息",
    )

    presenter = Archive::Presenter.new(s3: s3)
    napcat = FakeNapCatClient.new

    # Single thread -> 2 sequential group messages: header text + standalone record
    presenter.deliver(t1, "100", napcat)
    napcat.sent_messages.size.should eq(2)
    napcat.sent_messages[0].segments.first.as(NapCat::Segment::Text).text.should contain("2026-12-27 · Alice")
    napcat.sent_messages[1].segments.size.should eq(1)
    napcat.sent_messages[1].segments.first.as(NapCat::Segment::Record).file.should start_with("base64://")

    # Batched forward card -> audio degrades to placeholder text
    I18n.with_locale(:zh) do
      payload = presenter.render_batch([t1, t2])
      payload.nodes[1].content.first.as(NapCat::Segment::Text).text.should eq("[语音]")
    end
  end
end
