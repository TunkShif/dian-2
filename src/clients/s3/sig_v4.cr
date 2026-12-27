require "digest/sha256"
require "http/headers"
require "openssl/hmac"

module S3
  # Pure, IO-free AWS Signature Version 4 signer for S3-compatible services
  # (GarageHQ, MinIO, Cloudflare R2, AWS S3).
  module SigV4
    ALGORITHM = "AWS4-HMAC-SHA256"
    SERVICE   = "s3"

    def self.sign(
      method : String,
      path : String,
      headers : HTTP::Headers,
      payload : Bytes,
      access_key_id : String,
      secret_access_key : String,
      region : String,
      *,
      query : String = "",
      timestamp : Time = Time.utc,
    ) : HTTP::Headers
      utc = timestamp.to_utc
      amz_date = utc.to_s("%Y%m%dT%H%M%SZ")
      date_stamp = utc.to_s("%Y%m%d")
      payload_hash = Digest::SHA256.hexdigest(payload)

      signed = HTTP::Headers.new
      headers.each do |name, values|
        values.each { |v| signed.add(name, v) }
      end
      signed["x-amz-date"] = amz_date
      signed["x-amz-content-sha256"] = payload_hash

      canonical_headers, signed_headers = build_canonical_headers(signed)
      canonical_uri = encode_path(path)
      canonical_query = build_canonical_query(query)

      canonical_request = String.build do |io|
        io << method.upcase << '\n'
        io << canonical_uri << '\n'
        io << canonical_query << '\n'
        io << canonical_headers << '\n'
        io << signed_headers << '\n'
        io << payload_hash
      end

      credential_scope = "#{date_stamp}/#{region}/#{SERVICE}/aws4_request"
      string_to_sign = String.build do |io|
        io << ALGORITHM << '\n'
        io << amz_date << '\n'
        io << credential_scope << '\n'
        io << Digest::SHA256.hexdigest(canonical_request)
      end

      signing_key = derive_signing_key(secret_access_key, date_stamp, region)
      signature = OpenSSL::HMAC.hexdigest(:sha256, signing_key, string_to_sign)

      signed["Authorization"] = "#{ALGORITHM} Credential=#{access_key_id}/#{credential_scope}, " \
                                "SignedHeaders=#{signed_headers}, Signature=#{signature}"
      signed
    end

    # RFC 3986 percent-encoding for S3 URI paths (preserves '/' separators).
    def self.encode_path(path : String) : String
      return "/" if path.empty?

      normalized = path.starts_with?('/') ? path : "/#{path}"
      normalized.split('/').map { |segment| encode_component(segment) }.join('/')
    end

    def self.encode_component(str : String) : String
      String.build(str.bytesize) do |io|
        str.each_byte do |byte|
          if unreserved_byte?(byte)
            io.write_byte(byte)
          else
            io << '%'
            io << HEX_UPPER[byte >> 4]
            io << HEX_UPPER[byte & 0x0f]
          end
        end
      end
    end

    private HEX_UPPER = "0123456789ABCDEF"

    private def self.unreserved_byte?(byte : UInt8) : Bool
      (byte >= 'A'.ord && byte <= 'Z'.ord) ||
        (byte >= 'a'.ord && byte <= 'z'.ord) ||
        (byte >= '0'.ord && byte <= '9'.ord) ||
        byte == '-'.ord || byte == '_'.ord || byte == '.'.ord || byte == '~'.ord
    end

    private def self.build_canonical_headers(headers : HTTP::Headers) : Tuple(String, String)
      normalized = Hash(String, Array(String)).new { |h, k| h[k] = [] of String }

      headers.each do |name, values|
        key = name.downcase
        values.each do |val|
          normalized[key] << val.strip.gsub(/\s+/, " ")
        end
      end

      sorted_keys = normalized.keys.sort!
      canonical = String.build do |io|
        sorted_keys.each do |key|
          io << key << ':' << normalized[key].join(',') << '\n'
        end
      end

      {canonical, sorted_keys.join(';')}
    end

    private def self.build_canonical_query(query : String) : String
      return "" if query.empty?

      pairs = query.split('&').reject(&.empty?).map do |part|
        if idx = part.index('=')
          {encode_component(part[0...idx]), encode_component(part[(idx + 1)..])}
        else
          {encode_component(part), ""}
        end
      end

      pairs.sort!
      pairs.map { |k, v| "#{k}=#{v}" }.join('&')
    end

    private def self.derive_signing_key(
      secret_access_key : String,
      date_stamp : String,
      region : String,
    ) : Bytes
      k_date = OpenSSL::HMAC.digest(:sha256, "AWS4#{secret_access_key}", date_stamp)
      k_region = OpenSSL::HMAC.digest(:sha256, k_date, region)
      k_service = OpenSSL::HMAC.digest(:sha256, k_region, SERVICE)
      OpenSSL::HMAC.digest(:sha256, k_service, "aws4_request")
    end
  end
end
