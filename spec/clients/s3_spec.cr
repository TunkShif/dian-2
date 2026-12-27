require "../spec_helper"

describe S3::SigV4 do
  describe ".encode_path" do
    it "preserves slashes and RFC 3986 percent-encodes reserved and UTF-8 bytes" do
      S3::SigV4.encode_path("/dian/images/hello world+1:2.png").should eq("/dian/images/hello%20world%2B1%3A2.png")
      S3::SigV4.encode_path("images/中文.webp").should eq("/images/%E4%B8%AD%E6%96%87.webp")
    end
  end

  describe ".sign" do
    it "matches the official AWS S3 SigV4 GET object test vector" do
      # Reference: AWS S3 Signature Calculations for the Authorization Header (Example: GET Object)
      headers = HTTP::Headers{
        "Host"  => "examplebucket.s3.amazonaws.com",
        "Range" => "bytes=0-9",
      }
      timestamp = Time.utc(2013, 5, 24, 0, 0, 0)

      signed = S3::SigV4.sign(
        method: "GET",
        path: "/test.txt",
        headers: headers,
        payload: Bytes.empty,
        access_key_id: "AKIAIOSFODNN7EXAMPLE",
        secret_access_key: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
        region: "us-east-1",
        timestamp: timestamp,
      )

      signed["x-amz-date"].should eq("20130524T000000Z")
      signed["x-amz-content-sha256"].should eq("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
      signed["Authorization"].should eq(
        "AWS4-HMAC-SHA256 " \
        "Credential=AKIAIOSFODNN7EXAMPLE/20130524/us-east-1/s3/aws4_request, " \
        "SignedHeaders=host;range;x-amz-content-sha256;x-amz-date, " \
        "Signature=f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41"
      )
    end

    it "signs PUT requests with custom GarageHQ region and payload digest" do
      payload = "hello garage".to_slice
      headers = HTTP::Headers{
        "Host"         => "s3.internal:3900",
        "Content-Type" => "text/plain",
      }
      timestamp = Time.utc(2026, 12, 27, 8, 0, 0)

      signed = S3::SigV4.sign(
        method: "PUT",
        path: "/dian-media/images/abc.txt",
        headers: headers,
        payload: payload,
        access_key_id: "GK1234567890",
        secret_access_key: "super-secret-key",
        region: "garage",
        timestamp: timestamp,
      )

      signed["x-amz-date"].should eq("20261227T080000Z")
      signed["x-amz-content-sha256"].should eq(Digest::SHA256.hexdigest(payload))
      signed["Authorization"].should start_with(
        "AWS4-HMAC-SHA256 Credential=GK1234567890/20261227/garage/s3/aws4_request, " \
        "SignedHeaders=content-type;host;x-amz-content-sha256;x-amz-date, Signature="
      )
    end
  end
end

describe S3::HTTPClient do
  describe "#initialize" do
    it "raises ConfigError when required fields are empty" do
      expect_raises(S3::ConfigError, "endpoint") do
        S3::HTTPClient.new(
          S3::Config.new(
            endpoint: "",
            bucket: "dian",
            access_key_id: "key",
            secret_access_key: "secret",
          )
        )
      end

      expect_raises(S3::ConfigError, "bucket") do
        S3::HTTPClient.new(
          S3::Config.new(
            endpoint: "http://127.0.0.1:2778",
            bucket: "",
            access_key_id: "key",
            secret_access_key: "secret",
          )
        )
      end
    end
  end

  describe "#put_object, #get_object, #head_object, #delete_object" do
    it "performs path-style GarageHQ requests with SigV4 headers" do
      store = {} of String => {Bytes, String, String}
      captured_methods = [] of String
      captured_paths = [] of String
      captured_auths = [] of String

      handler = ->(ctx : HTTP::Server::Context) {
        captured_methods << ctx.request.method
        captured_paths << ctx.request.path
        if auth = ctx.request.headers["Authorization"]?
          captured_auths << auth
        end

        key = ctx.request.path
        case ctx.request.method
        when "PUT"
          body = ctx.request.body.try(&.getb_to_end) || Bytes.empty
          ctype = ctx.request.headers["Content-Type"]? || "application/octet-stream"
          etag = Digest::MD5.hexdigest(body)
          store[key] = {body, ctype, etag}
          ctx.response.status = HTTP::Status::OK
          ctx.response.headers["ETag"] = %("#{etag}")
        when "GET"
          if entry = store[key]?
            ctx.response.status = HTTP::Status::OK
            ctx.response.content_type = entry[1]
            ctx.response.headers["ETag"] = %("#{entry[2]}")
            ctx.response.write(entry[0])
          else
            ctx.response.status = HTTP::Status::NOT_FOUND
          end
        when "HEAD"
          if entry = store[key]?
            ctx.response.status = HTTP::Status::OK
            ctx.response.content_type = entry[1]
            ctx.response.headers["Content-Length"] = entry[0].size.to_s
            ctx.response.headers["ETag"] = %("#{entry[2]}")
          else
            ctx.response.status = HTTP::Status::NOT_FOUND
          end
        when "DELETE"
          if store.delete(key)
            ctx.response.status = HTTP::Status::NO_CONTENT
          else
            ctx.response.status = HTTP::Status::NOT_FOUND
          end
        else
          ctx.response.status = HTTP::Status::METHOD_NOT_ALLOWED
        end
      }

      TestServer.with_http(handler) do |base_url|
        client = S3::HTTPClient.new(
          S3::Config.new(
            endpoint: base_url,
            bucket: "dian-media",
            access_key_id: "GK_TEST",
            secret_access_key: "SECRET_TEST",
            region: "garage",
            path_style: true,
          )
        )

        payload = Bytes[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        key = "images/abc123.png"

        client.exists?(key).should be_false
        client.get_object(key).should be_nil

        etag = client.put_object(key, payload, "image/png")
        etag.should eq(Digest::MD5.hexdigest(payload))

        client.exists?(key).should be_true

        meta = client.head_object(key).not_nil!
        meta.content_type.should eq("image/png")
        meta.content_length.should eq(8_i64)
        meta.etag.should eq(etag)

        obj = client.get_object(key).not_nil!
        obj.bytes.should eq(payload)
        obj.content_type.should eq("image/png")
        obj.etag.should eq(etag)
        obj.content_length.should eq(8_i64)

        client.delete_object(key).should be_true
        client.delete_object(key).should be_false
        client.head_object(key).should be_nil

        captured_paths.all? { |p| p == "/dian-media/images/abc123.png" }.should be_true
        captured_auths.size.should eq(captured_methods.size)
        captured_auths.all? { |a| a.includes?("/garage/s3/aws4_request") }.should be_true
      end
    end

    it "raises HTTPError on non-404 error responses" do
      handler = ->(ctx : HTTP::Server::Context) {
        ctx.response.status = HTTP::Status::FORBIDDEN
        ctx.response.print "<Error><Code>AccessDenied</Code></Error>"
      }

      TestServer.with_http(handler) do |base_url|
        client = S3::HTTPClient.new(
          S3::Config.new(
            endpoint: base_url,
            bucket: "dian-media",
            access_key_id: "GK_TEST",
            secret_access_key: "BAD_SECRET",
          )
        )

        err = expect_raises(S3::HTTPError, "HTTP 403") do
          client.put_object("images/fail.png", Bytes[1, 2, 3], "image/png")
        end
        err.status_code.should eq(403)
        err.action.should eq("put_object")
        err.key.should eq("images/fail.png")
        err.body.should contain("AccessDenied")
      end
    end
  end
end
