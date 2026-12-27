require "../spec_helper"

private class FakeAssetDownloader
  include Media::AssetDownloader

  getter calls = [] of String
  getter responses = {} of String => Tuple(Bytes, String?)

  def register(url : String, bytes : Bytes, content_type : String? = nil) : self
    @responses[url] = {bytes, content_type}
    self
  end

  def download(url : String) : Tuple(Bytes, String?)
    @calls << url
    @responses.fetch(url) { raise Media::DownloadError.new("Not found: #{url}") }
  end
end

# Minimal valid 2x3 PNG header + IHDR
private SAMPLE_PNG = Bytes[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x02, 0x00, 0x00, 0x00, 0x03,
]

# Minimal valid 10x20 GIF89a header
private SAMPLE_GIF = Bytes[
  0x47, 0x49, 0x46, 0x38, 0x39, 0x61,
  0x0A, 0x00, 0x14, 0x00,
]

describe Media::Sniff do
  it "detects MIME type and dimensions from PNG and GIF magic bytes" do
    Media::Sniff.detect_mime(SAMPLE_PNG).should eq("image/png")
    Media::Sniff.detect_dimensions(SAMPLE_PNG).should eq({2, 3})

    Media::Sniff.detect_mime(SAMPLE_GIF).should eq("image/gif")
    Media::Sniff.detect_dimensions(SAMPLE_GIF).should eq({10, 20})
  end

  it "falls back to normalized header MIME when magic bytes are unknown" do
    Media::Sniff.detect_mime("plain".to_slice, fallback: "image/jpeg; charset=binary").should eq("image/jpeg")
    Media::Sniff.detect_dimensions("plain".to_slice).should be_nil
  end
end

describe Media::AssetStore do
  it "downloads, sniffs, uploads to S3, and persists MediaAsset on first store" do
    s3 = FakeS3Client.new
    downloader = FakeAssetDownloader.new
    downloader.register("https://example.invalid/pic.image", SAMPLE_PNG, "application/octet-stream")

    store = Media::AssetStore.new(s3: s3, downloader: downloader)
    asset = store.store_image(
      "https://example.invalid/pic.image",
      filename: "pic.image",
      file_size: "24",
    )

    asset.persisted?.should be_true
    asset.content_type.should eq("image/png")
    asset.width.should eq(2)
    asset.height.should eq(3)
    asset.byte_size.should eq(SAMPLE_PNG.size.to_i64)
    asset.s3_key.should eq("images/#{asset.sha256}.png")
    s3.put_calls.should eq([asset.s3_key])
    downloader.calls.size.should eq(1)

    # Fast-path hit by source_fingerprint skips both download and S3 upload
    cached = store.store_image(
      "https://example.invalid/different-rkey.image",
      filename: "pic.image",
      file_size: "24",
    )
    cached.id.should eq(asset.id)
    downloader.calls.size.should eq(1)
    s3.put_calls.size.should eq(1)
  end

  it "deduplicates identical bytes across different filenames/sources by SHA-256" do
    s3 = FakeS3Client.new
    downloader = FakeAssetDownloader.new
    downloader.register("https://example.invalid/one.png", SAMPLE_PNG)
    downloader.register("https://example.invalid/two.png", SAMPLE_PNG)

    store = Media::AssetStore.new(s3: s3, downloader: downloader)
    first = store.store_image("https://example.invalid/one.png", filename: "one.png", file_size: "24")
    second = store.store_image("https://example.invalid/two.png", filename: "two.png", file_size: "24")

    second.id.should eq(first.id)
    downloader.calls.size.should eq(2)
    s3.put_calls.size.should eq(1)
  end
end
