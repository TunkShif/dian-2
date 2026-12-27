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
end
