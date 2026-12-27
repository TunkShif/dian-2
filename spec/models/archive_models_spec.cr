require "../spec_helper"

describe StoredSegment do
  it "round-trips all segment variants through JSON" do
    segments = [
      StoredSegment::Text.new("hello world"),
      StoredSegment::At.new("10001", "Alice"),
      StoredSegment::Face.new("36"),
      StoredSegment::Image.new("abc123", "[动画表情]"),
      StoredSegment::Audio.new("def456", 3200),
      StoredSegment::Reply.new("-1687502422", 42_i64),
      StoredSegment::Forward.new("fwd-token", 99_i64),
      StoredSegment::Unsupported.new("video", "[视频]"),
    ] of StoredSegment

    reloaded = Array(StoredSegment).from_json(segments.to_json)
    reloaded.size.should eq(8)

    reloaded[0].as(StoredSegment::Text).text.should eq("hello world")
    reloaded[1].as(StoredSegment::At).qq.should eq("10001")
    reloaded[1].as(StoredSegment::At).name.should eq("Alice")
    reloaded[2].as(StoredSegment::Face).id.should eq("36")
    reloaded[3].as(StoredSegment::Image).asset_id.should eq("abc123")
    reloaded[3].as(StoredSegment::Image).summary.should eq("[动画表情]")
    reloaded[4].as(StoredSegment::Audio).asset_id.should eq("def456")
    reloaded[4].as(StoredSegment::Audio).duration_ms.should eq(3200)
    reloaded[5].as(StoredSegment::Reply).raw_id.should eq("-1687502422")
    reloaded[5].as(StoredSegment::Reply).message_id.should eq(42_i64)
    reloaded[6].as(StoredSegment::Forward).raw_id.should eq("fwd-token")
    reloaded[6].as(StoredSegment::Forward).thread_id.should eq(99_i64)
    reloaded[7].as(StoredSegment::Unsupported).raw_type.should eq("video")
    reloaded[7].as(StoredSegment::Unsupported).summary.should eq("[视频]")
  end

  describe ".extract_plain_text" do
    it "joins non-empty text segments and returns nil when none exist" do
      segs = [
        StoredSegment::At.new("10001", "Alice"),
        StoredSegment::Text.new("  hello  "),
        StoredSegment::Image.new("img1"),
        StoredSegment::Text.new("world"),
      ] of StoredSegment

      StoredSegment.extract_plain_text(segs).should eq("hello world")
      StoredSegment.extract_plain_text([StoredSegment::Image.new("img1")] of StoredSegment).should be_nil
    end
  end
end

describe ArchiveThread do
  it "persists threads with ordered messages and cascades deletes" do
    now = Time.utc
    thread = ArchiveThread.create!(
      group_id: "998877",
      creator_id: "10001",
      kind: ArchiveThread::Kind::Archive,
      archived_at: now,
    )

    msg0 = ArchiveMessage.create!(
      thread: thread,
      position: 0,
      raw_message_id: "msg-1",
      sender_id: "10002",
      sender_name: "Bob",
      sent_at: now - 5.minutes,
      segments: StoredSegmentList.new([StoredSegment::Text.new("first"), StoredSegment::Image.new("hash-1")] of StoredSegment),
      plain_text: "first",
    )

    msg1 = ArchiveMessage.create!(
      thread: thread,
      position: 1,
      sender_id: nil,
      sender_name: "Anonymous",
      segments: StoredSegmentList.new([StoredSegment::Forward.new("raw-fwd-1")] of StoredSegment),
      plain_text: nil,
    )

    reloaded_msgs = thread.messages.order(:position).to_a
    reloaded_msgs.map(&.id).should eq([msg0.id, msg1.id])
    reloaded_msgs[0].segments!.size.should eq(2)
    reloaded_msgs[0].segments!.items[0].as(StoredSegment::Text).text.should eq("first")
    reloaded_msgs[0].segments!.items[1].as(StoredSegment::Image).asset_id.should eq("hash-1")
    reloaded_msgs[1].sender_id.should be_nil
    reloaded_msgs[1].segments!.items[0].as(StoredSegment::Forward).raw_id.should eq("raw-fwd-1")
    reloaded_msgs[1].segments!.items[0].as(StoredSegment::Forward).thread_id.should be_nil

    thread.delete
    ArchiveMessage.filter(thread_id: thread.id!).count.should eq(0)
  end

  it "rejects negative message positions" do
    thread = ArchiveThread.create!(
      group_id: "998877",
      creator_id: "10001",
      archived_at: Time.utc,
    )

    msg = ArchiveMessage.new(thread: thread, position: -1)
    msg.valid?.should be_false
    msg.errors[:position].should_not be_empty
  end
end

describe MediaAsset do
  it "persists image metadata with dual dedup keys and enforces unique sha256" do
    asset = MediaAsset.create!(
      sha256: "a" * 64,
      source_fingerprint: "b" * 64,
      kind: MediaAsset::Kind::Image,
      s3_key: "images/#{"a" * 64}.webp",
      content_type: "image/webp",
      byte_size: 12_345_i64,
      width: 640,
      height: 480,
      original_url: "https://example.invalid/pic.webp",
    )

    reloaded = MediaAsset.get!(sha256: "a" * 64)
    reloaded.id.should eq(asset.id)
    reloaded.source_fingerprint.should eq("b" * 64)
    reloaded.kind.should eq(MediaAsset::Kind::Image)
    reloaded.width.should eq(640)
    reloaded.height.should eq(480)
    reloaded.duration_ms.should be_nil

    dup = MediaAsset.new(
      sha256: "a" * 64,
      kind: MediaAsset::Kind::Image,
      s3_key: "images/other.webp",
      content_type: "image/webp",
      byte_size: 100_i64,
    )
    expect_raises(SQLite3::Exception) do
      dup.save!
    end
  end
end
