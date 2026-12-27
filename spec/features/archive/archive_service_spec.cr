require "../../spec_helper"

private class ArchiveFakeDownloader
  include Media::AssetDownloader

  getter responses = {} of String => Tuple(Bytes, String?)

  def register(url : String, bytes : Bytes, content_type : String? = nil) : self
    @responses[url] = {bytes, content_type}
    self
  end

  def download(url : String) : Tuple(Bytes, String?)
    @responses.fetch(url) { raise Media::DownloadError.new("Missing #{url}") }
  end
end

private ARCHIVE_SAMPLE_PNG = Bytes[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00, 0x05,
]

describe Archive::Service do
  it "archives text, at, face, image (via S3), and degrades record/unknown" do
    napcat = FakeNapCatClient.new
    napcat.add_member(NapCat::GroupMember.new(group_id: 100_i64, user_id: 200_i64, nickname: "Bob", card: "群友B"))
    napcat.add_message(
      NapCat::Message.new(
        message_id: 500_i64,
        group_id: 100_i64,
        user_id: 101_i64,
        sender: NapCat::Sender.new(user_id: 101_i64, nickname: "Alice", card: "爱丽丝"),
        time: Time.unix(1798353000),
        segments: [
          NapCat::Segment::At.new("200"),
          NapCat::Segment::Text.new("看看这张图"),
          NapCat::Segment::Face.new("36"),
          NapCat::Segment::Image.new(file: "pic.png", url: "https://example.invalid/pic.png", summary: "[图片]", file_size: "24"),
          NapCat::Segment::Record.new(file: "voice.amr"),
        ] of NapCat::Segment,
      )
    )

    s3 = FakeS3Client.new
    downloader = ArchiveFakeDownloader.new.register("https://example.invalid/pic.png", ARCHIVE_SAMPLE_PNG)
    asset_store = Media::AssetStore.new(s3: s3, downloader: downloader)
    service = Archive::Service.new(napcat: napcat, asset_store: asset_store)

    thread = service.save_single("100", "999", "500")
    thread.kind.should eq(ArchiveThread::Kind::Archive)
    thread.creator_id.should eq("999")

    msgs = thread.messages.order(:position).to_a
    msgs.size.should eq(1)
    msg = msgs.first
    msg.sender_id.should eq("101")
    msg.sender_name.should eq("爱丽丝")
    msg.plain_text.should eq("看看这张图")

    items = msg.segments!.items
    items[0].as(StoredSegment::At).qq.should eq("200")
    items[0].as(StoredSegment::At).name.should eq("群友B")
    items[1].as(StoredSegment::Text).text.should eq("看看这张图")
    items[2].as(StoredSegment::Face).id.should eq("36")
    img_seg = items[3].as(StoredSegment::Image)
    MediaAsset.get(sha256: img_seg.asset_id).should_not be_nil
    items[4].as(StoredSegment::Unsupported).raw_type.should eq("record")

    # Immediate duplicate save raises DuplicateError
    expect_raises(Archive::DuplicateError) do
      service.save_single("100", "888", "500")
    end
  end

  it "expands nested inline forward trees and strips privacy-masked forward sender_id" do
    napcat = FakeNapCatClient.new
    nested_json = JSON.parse(%({
      "message_id": 1141038227,
      "user_id": 1395084414,
      "group_id": 100,
      "time": 1798353145,
      "sender": {"user_id": 1395084414, "nickname": "Alice", "card": ""},
      "message": [{
        "type": "forward",
        "data": {
          "id": "outer-fwd",
          "content": [
            {
              "message_id": 2001,
              "user_id": 1094950020,
              "time": 1798353000,
              "sender": {"user_id": 1094950020, "nickname": "苟海豹", "card": ""},
              "message": [{"type": "text", "data": {"text": "陌生人发言"}}]
            },
            {
              "message_id": 2002,
              "user_id": 1619162044,
              "time": 1798353010,
              "sender": {"user_id": 1619162044, "nickname": "780", "card": ""},
              "message": [{
                "type": "forward",
                "data": {
                  "id": "inner-fwd",
                  "content": [{
                    "message_id": 3001,
                    "user_id": 1619162044,
                    "time": 1798352900,
                    "sender": {"user_id": 1619162044, "nickname": "780", "card": ""},
                    "message": [{"type": "text", "data": {"text": "套娃内层"}}]
                  }]
                }
              }]
            }
          ]
        }
      }]
    }))

    napcat.add_message(NapCat::Message.from_json(nested_json.to_json))

    # Also add a reply quoting the forwarded message (screenshot 3 scenario)
    napcat.add_message(
      NapCat::Message.new(
        message_id: 1104531575_i64,
        group_id: 100_i64,
        user_id: 1395084414_i64,
        sender: NapCat::Sender.new(user_id: 1395084414_i64, nickname: "Alice"),
        time: Time.unix(1798353157),
        segments: [
          NapCat::Segment::Reply.new("1141038227"),
          NapCat::Segment::Text.new("gekki"),
        ] of NapCat::Segment,
      )
    )

    service = Archive::Service.new(napcat: napcat, asset_store: Media::AssetStore.new(s3: FakeS3Client.new, downloader: ArchiveFakeDownloader.new))
    root_thread = service.save_single("100", "999", "1104531575")

    root_msg = root_thread.messages.order(:position).first!
    root_msg.plain_text.should eq("gekki")

    reply_seg = root_msg.segments!.items[0].as(StoredSegment::Reply)
    reply_seg.raw_id.should eq("1141038227")
    quoted_msg = ArchiveMessage.get!(id: reply_seg.message_id.not_nil!)
    quoted_msg.thread!.kind.should eq(ArchiveThread::Kind::Quoted)

    outer_fwd_seg = quoted_msg.segments!.items[0].as(StoredSegment::Forward)
    outer_thread = ArchiveThread.get!(id: outer_fwd_seg.thread_id.not_nil!)
    outer_thread.kind.should eq(ArchiveThread::Kind::Forwarded)

    outer_msgs = outer_thread.messages.order(:position).to_a
    outer_msgs.size.should eq(2)
    # Privacy-masked 1094950020 becomes nil sender_id while preserving sender_name
    outer_msgs[0].sender_id.should be_nil
    outer_msgs[0].sender_name.should eq("苟海豹")
    outer_msgs[0].plain_text.should eq("陌生人发言")

    # Inner nested forward thread
    outer_msgs[1].sender_id.should eq("1619162044")
    inner_fwd_seg = outer_msgs[1].segments!.items[0].as(StoredSegment::Forward)
    inner_thread = ArchiveThread.get!(id: inner_fwd_seg.thread_id.not_nil!)
    inner_thread.kind.should eq(ArchiveThread::Kind::Forwarded)
    inner_thread.messages.order(:position).first!.plain_text.should eq("套娃内层")
  end

  it "degrades gracefully when a quoted reply target cannot be fetched" do
    napcat = FakeNapCatClient.new
    napcat.add_message(
      NapCat::Message.new(
        message_id: 700_i64,
        group_id: 100_i64,
        user_id: 101_i64,
        sender: NapCat::Sender.new(user_id: 101_i64, nickname: "Alice"),
        segments: [
          NapCat::Segment::Reply.new("9999999"),
          NapCat::Segment::Text.new("cross-group reply"),
        ] of NapCat::Segment,
      )
    )

    service = Archive::Service.new(napcat: napcat, asset_store: Media::AssetStore.new(s3: FakeS3Client.new, downloader: ArchiveFakeDownloader.new))
    thread = service.save_single("100", "999", "700")
    msg = thread.messages.first!
    reply_seg = msg.segments!.items[0].as(StoredSegment::Reply)
    reply_seg.raw_id.should eq("9999999")
    reply_seg.message_id.should be_nil
  end

  describe "#on_this_day" do
    it "matches past years in UTC+8, excludes current year, and prioritizes one per year" do
      # 2026-12-27 12:00+08:00 -> 2026-12-27T04:00:00Z
      now = Time.utc(2026, 12, 27, 4, 0, 0)

      # Current year (must be excluded)
      ArchiveThread.create!(group_id: "100", creator_id: "1", archived_at: Time.utc(2026, 12, 27, 1, 0, 0))

      # 2025-12-27 00:30+08:00 == 2025-12-26 16:30Z (tests UTC+8 boundary!)
      t2025 = ArchiveThread.create!(group_id: "100", creator_id: "1", archived_at: Time.utc(2025, 12, 26, 16, 30, 0))
      # Two entries in 2024 on 12-27
      ArchiveThread.create!(group_id: "100", creator_id: "1", archived_at: Time.utc(2024, 12, 27, 2, 0, 0))
      ArchiveThread.create!(group_id: "100", creator_id: "1", archived_at: Time.utc(2024, 12, 27, 5, 0, 0))
      # One entry in 2023 on 12-27
      t2023 = ArchiveThread.create!(group_id: "100", creator_id: "1", archived_at: Time.utc(2023, 12, 27, 3, 0, 0))

      service = Archive::Service.new(napcat: FakeNapCatClient.new)
      result = service.on_this_day("100", limit: 3, now: now)

      result.exact?.should be_true
      result.window_days.should eq(0)
      result.threads.size.should eq(3)
      # Each of 2025, 2024, 2023 gets 1 slot, ordered newest year first
      years = result.threads.map { |t| t.archived_at!.in(Archive::Service::ASIA_SHANGHAI).year }
      years.should eq([2025, 2024, 2023])
      result.threads.first.id.should eq(t2025.id)
      result.threads.last.id.should eq(t2023.id)
    end

    it "progressively expands window from +-3d to +-7d and handles leap day 02-29" do
      now = Time.utc(2026, 10, 1, 4, 0, 0)
      # 5 days away -> missed by exact (0) and +-3, caught by +-7
      t_near = ArchiveThread.create!(group_id: "100", creator_id: "1", archived_at: Time.utc(2025, 10, 6, 4, 0, 0))

      service = Archive::Service.new(napcat: FakeNapCatClient.new)
      res = service.on_this_day("100", now: now)
      res.window_days.should eq(7)
      res.threads.map(&.id).should eq([t_near.id])

      # Leap day 02-29 queried against non-leap past year 2025
      t_feb28 = ArchiveThread.create!(group_id: "100", creator_id: "1", archived_at: Time.utc(2025, 2, 28, 4, 0, 0))
      leap_res = service.on_this_day("100", month: 2, day: 29, now: now)
      leap_res.window_days.should eq(0)
      leap_res.threads.map(&.id).should eq([t_feb28.id])
    end
  end

  describe "#random_threads(only_with_images: true)" do
    it "returns only archive threads containing stored Image segments" do
      t_text = ArchiveThread.create!(group_id: "100", creator_id: "1", archived_at: Time.utc(2026, 7, 1))
      ArchiveMessage.create!(
        thread: t_text,
        position: 0,
        sender_id: "10",
        sender_name: "Alice",
        segments: StoredSegmentList.new([StoredSegment::Text.new("纯文字")] of StoredSegment),
        plain_text: "纯文字",
      )

      t_unsupported = ArchiveThread.create!(group_id: "100", creator_id: "1", archived_at: Time.utc(2026, 7, 2))
      ArchiveMessage.create!(
        thread: t_unsupported,
        position: 0,
        sender_id: "10",
        sender_name: "Alice",
        segments: StoredSegmentList.new([StoredSegment::Unsupported.new("image", "[图片]")] of StoredSegment),
      )

      t_img = ArchiveThread.create!(group_id: "100", creator_id: "1", archived_at: Time.utc(2026, 7, 3))
      ArchiveMessage.create!(
        thread: t_img,
        position: 0,
        sender_id: "10",
        sender_name: "Alice",
        segments: StoredSegmentList.new([StoredSegment::Image.new("deadbeef", "[图片]")] of StoredSegment),
      )

      # Also verify Python-style spaced JSON (`"type": "image"`) from legacy imports
      t_spaced = ArchiveThread.create!(group_id: "100", creator_id: "1", archived_at: Time.utc(2026, 7, 4))
      spaced_msg = ArchiveMessage.create!(
        thread: t_spaced,
        position: 0,
        sender_id: "10",
        sender_name: "Alice",
        segments: StoredSegmentList.new([StoredSegment::Text.new("placeholder")] of StoredSegment),
      )
      Marten::DB::Connection.default.open do |db|
        db.exec(
          "UPDATE messages SET segments = ? WHERE id = ?",
          %({"items": [{"type": "image", "asset_id": "cafebabe", "summary": "[图片]"}]}),
          spaced_msg.id!.to_i64,
        )
      end

      service = Archive::Service.new(napcat: FakeNapCatClient.new)
      picked = service.random_threads("100", 5, only_with_images: true)
      picked.map(&.id!.to_i64).sort.should eq([t_img.id!.to_i64, t_spaced.id!.to_i64].sort)
    end
  end

  describe "#search_threads" do
    it "matches CJK queries via FTS5 trigram (>=3 chars) and LIKE fallback (1-2 chars)" do
      t1 = ArchiveThread.create!(group_id: "100", creator_id: "1", archived_at: Time.utc(2026, 7, 1))
      ArchiveMessage.create!(
        thread: t1,
        position: 0,
        sender_id: "10",
        sender_name: "Alice",
        segments: StoredSegmentList.new([StoredSegment::Text.new("我鹿着鹿着都能甩枪定个位")] of StoredSegment),
        plain_text: "我鹿着鹿着都能甩枪定个位",
      )

      t2 = ArchiveThread.create!(group_id: "100", creator_id: "1", archived_at: Time.utc(2026, 7, 2))
      ArchiveMessage.create!(
        thread: t2,
        position: 0,
        sender_id: "20",
        sender_name: "Bob",
        segments: StoredSegmentList.new([StoredSegment::Text.new("今晚原神启动还是打瓦")] of StoredSegment),
        plain_text: "今晚原神启动还是打瓦",
      )

      service = Archive::Service.new(napcat: FakeNapCatClient.new)

      # >= 3 chars uses FTS5 trigram
      r_fts = service.search_threads("100", "甩枪定")
      r_fts.total_count.should eq(1)
      r_fts.threads.map(&.id).should eq([t1.id])

      # 2 chars uses LIKE fallback
      r_short = service.search_threads("100", "原神")
      r_short.total_count.should eq(1)
      r_short.threads.map(&.id).should eq([t2.id])

      # Multi-term AND query combining trigram + short term
      r_multi = service.search_threads("100", "原神启动 打瓦")
      r_multi.total_count.should eq(1)
      r_multi.threads.map(&.id).should eq([t2.id])

      # Sender filter isolates correctly
      service.search_threads("100", "原神", sender_id: "10").empty?.should be_true
    end
  end

  describe "#random_quiz_question" do
    it "builds a multiple-choice question with distinct speakers and filters unsuitable quotes" do
      service = Archive::Service.new(napcat: FakeNapCatClient.new)

      # Only 1 speaker -> cannot generate quiz
      t1 = ArchiveThread.create!(group_id: "100", creator_id: "1", archived_at: Time.utc(2026, 7, 1))
      ArchiveMessage.create!(
        thread: t1,
        position: 0,
        sender_id: "10",
        sender_name: "Alice",
        segments: StoredSegmentList.new([StoredSegment::Text.new("这是一条足够长的经典名言")] of StoredSegment),
        plain_text: "这是一条足够长的经典名言",
      )
      service.random_quiz_question("100").should be_nil

      # Add second speaker (short quote should be skipped as candidate, but speaker counts as distractor)
      t2 = ArchiveThread.create!(group_id: "100", creator_id: "1", archived_at: Time.utc(2026, 7, 2))
      ArchiveMessage.create!(
        thread: t2,
        position: 0,
        sender_id: "20",
        sender_name: "Bob",
        segments: StoredSegmentList.new([StoredSegment::Text.new("草")] of StoredSegment),
        plain_text: "草",
      )

      question = service.random_quiz_question("100")
      question.should_not be_nil
      q = question.not_nil!
      q.thread.id.should eq(t1.id)
      q.choices.size.should eq(2)
      q.answer.sender_id.should eq("10")
      q.answer.sender_name.should eq("Alice")
    end
  end

  describe "audio archiving" do
    it "archives voice records via get_record (MP3) into S3 and falls back to URL (AMR)" do
      mp3_bytes = Bytes['I'.ord.to_u8, 'D'.ord.to_u8, '3'.ord.to_u8, 0x04_u8, 0x00_u8, 0x01_u8]
      amr_bytes = "#!AMR\n\x0c\x52\xca".to_slice

      napcat = FakeNapCatClient.new
      napcat.add_record("voice1.amr", mp3_bytes)
      napcat.add_message(
        NapCat::Message.new(
          message_id: 901_i64,
          group_id: 100_i64,
          user_id: 101_i64,
          sender: NapCat::Sender.new(user_id: 101_i64, nickname: "Alice"),
          segments: [
            NapCat::Segment::Record.new(file: "voice1.amr", url: "https://example.invalid/v1.amr", file_size: "4051"),
          ] of NapCat::Segment,
        )
      )
      napcat.add_message(
        NapCat::Message.new(
          message_id: 902_i64,
          group_id: 100_i64,
          user_id: 102_i64,
          sender: NapCat::Sender.new(user_id: 102_i64, nickname: "Bob"),
          segments: [
            NapCat::Segment::Record.new(file: "voice2.amr", url: "https://example.invalid/v2.amr", file_size: "1630"),
          ] of NapCat::Segment,
        )
      )

      s3 = FakeS3Client.new
      downloader = ArchiveFakeDownloader.new.register("https://example.invalid/v2.amr", amr_bytes)
      store = Media::AssetStore.new(s3: s3, downloader: downloader)
      service = Archive::Service.new(napcat: napcat, asset_store: store)

      # Case 1: get_record(mp3) succeeds -> stored as audio/mpeg (.mp3)
      t1 = service.save_single("100", "999", "901")
      seg1 = t1.messages.first!.segments!.items.first.as(StoredSegment::Audio)
      asset1 = MediaAsset.get!(sha256: seg1.asset_id)
      asset1.kind.should eq(MediaAsset::Kind::Audio)
      asset1.content_type.should eq("audio/mpeg")
      asset1.s3_key!.should end_with(".mp3")

      # Case 2: get_record returns nil -> falls back to downloading URL (AMR)
      t2 = service.save_single("100", "999", "902")
      seg2 = t2.messages.first!.segments!.items.first.as(StoredSegment::Audio)
      asset2 = MediaAsset.get!(sha256: seg2.asset_id)
      asset2.kind.should eq(MediaAsset::Kind::Audio)
      asset2.content_type.should eq("audio/amr")
      asset2.s3_key!.should end_with(".amr")
    end
  end
end
