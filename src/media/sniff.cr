module Media
  # Pure magic-byte MIME and image dimension sniffer (PNG, JPEG, GIF, WebP, MP3, OGG, AMR, WAV, SILK).
  module Sniff
    def self.detect_mime(bytes : Bytes, fallback : String? = nil) : String
      return "image/png" if png?(bytes)
      return "image/jpeg" if jpeg?(bytes)
      return "image/gif" if gif?(bytes)
      return "image/webp" if webp?(bytes)
      return "audio/mpeg" if mp3?(bytes)
      return "audio/ogg" if ogg?(bytes)
      return "audio/amr" if amr?(bytes)
      return "audio/wav" if wav?(bytes)
      return "audio/silk" if silk?(bytes)

      normalize_mime(fallback) || "application/octet-stream"
    end

    def self.detect_dimensions(bytes : Bytes) : Tuple(Int32, Int32)?
      return png_dimensions(bytes) if png?(bytes)
      return gif_dimensions(bytes) if gif?(bytes)
      return webp_dimensions(bytes) if webp?(bytes)
      return jpeg_dimensions(bytes) if jpeg?(bytes)

      nil
    end

    def self.extension_for(content_type : String) : String
      case content_type.downcase
      when "image/png"  then ".png"
      when "image/jpeg" then ".jpg"
      when "image/gif"  then ".gif"
      when "image/webp" then ".webp"
      when "audio/ogg"  then ".ogg"
      when "audio/mpeg" then ".mp3"
      when "audio/amr"  then ".amr"
      when "audio/wav"  then ".wav"
      when "audio/silk" then ".silk"
      else                   ""
      end
    end

    private def self.normalize_mime(raw : String?) : String?
      return nil unless raw

      cleaned = raw.split(';').first.strip.downcase
      cleaned.empty? ? nil : cleaned
    end

    private def self.png?(b : Bytes) : Bool
      b.size >= 8 &&
        b[0] == 0x89_u8 && b[1] == 0x50_u8 && b[2] == 0x4E_u8 && b[3] == 0x47_u8 &&
        b[4] == 0x0D_u8 && b[5] == 0x0A_u8 && b[6] == 0x1A_u8 && b[7] == 0x0A_u8
    end

    private def self.jpeg?(b : Bytes) : Bool
      b.size >= 3 && b[0] == 0xFF_u8 && b[1] == 0xD8_u8 && b[2] == 0xFF_u8
    end

    private def self.gif?(b : Bytes) : Bool
      b.size >= 6 &&
        b[0] == 'G'.ord && b[1] == 'I'.ord && b[2] == 'F'.ord &&
        b[3] == '8'.ord && (b[4] == '7'.ord || b[4] == '9'.ord) && b[5] == 'a'.ord
    end

    private def self.webp?(b : Bytes) : Bool
      b.size >= 12 &&
        b[0] == 'R'.ord && b[1] == 'I'.ord && b[2] == 'F'.ord && b[3] == 'F'.ord &&
        b[8] == 'W'.ord && b[9] == 'E'.ord && b[10] == 'B'.ord && b[11] == 'P'.ord
    end

    private def self.mp3?(b : Bytes) : Bool
      return true if b.size >= 3 && b[0] == 'I'.ord && b[1] == 'D'.ord && b[2] == '3'.ord
      b.size >= 2 && b[0] == 0xFF_u8 && b[1].in?({0xFB_u8, 0xF3_u8, 0xF2_u8})
    end

    private def self.ogg?(b : Bytes) : Bool
      b.size >= 4 && b[0] == 'O'.ord && b[1] == 'g'.ord && b[2] == 'g'.ord && b[3] == 'S'.ord
    end

    private def self.amr?(b : Bytes) : Bool
      b.size >= 5 &&
        b[0] == '#'.ord && b[1] == '!'.ord && b[2] == 'A'.ord && b[3] == 'M'.ord && b[4] == 'R'.ord
    end

    private def self.wav?(b : Bytes) : Bool
      b.size >= 12 &&
        b[0] == 'R'.ord && b[1] == 'I'.ord && b[2] == 'F'.ord && b[3] == 'F'.ord &&
        b[8] == 'W'.ord && b[9] == 'A'.ord && b[10] == 'V'.ord && b[11] == 'E'.ord
    end

    private def self.silk?(b : Bytes) : Bool
      return true if b.size >= 10 && b[0] == 0x02_u8 && String.new(b[1, 9]) == "#!SILK_V3"
      b.size >= 9 && String.new(b[0, 9]) == "#!SILK_V3"
    end

    private def self.png_dimensions(b : Bytes) : Tuple(Int32, Int32)?
      return nil if b.size < 24

      width = read_be32(b, 16)
      height = read_be32(b, 20)
      (width > 0 && height > 0) ? {width, height} : nil
    end

    private def self.gif_dimensions(b : Bytes) : Tuple(Int32, Int32)?
      return nil if b.size < 10

      width = read_le16(b, 6)
      height = read_le16(b, 8)
      (width > 0 && height > 0) ? {width, height} : nil
    end

    private def self.webp_dimensions(b : Bytes) : Tuple(Int32, Int32)?
      return nil if b.size < 30

      chunk = String.new(b[12, 4])
      case chunk
      when "VP8 "
        return nil if b.size < 30
        width = read_le16(b, 26) & 0x3FFF
        height = read_le16(b, 28) & 0x3FFF
        (width > 0 && height > 0) ? {width, height} : nil
      when "VP8L"
        return nil if b.size < 25
        bits = read_le32(b, 21)
        width = (bits & 0x3FFF) + 1
        height = ((bits >> 14) & 0x3FFF) + 1
        (width > 0 && height > 0) ? {width, height} : nil
      when "VP8X"
        return nil if b.size < 30
        width = read_le24(b, 24) + 1
        height = read_le24(b, 27) + 1
        (width > 0 && height > 0) ? {width, height} : nil
      else
        nil
      end
    end

    private def self.jpeg_dimensions(b : Bytes) : Tuple(Int32, Int32)?
      idx = 2
      while idx + 4 < b.size
        idx = skip_to_jpeg_marker(b, idx)
        break if idx >= b.size

        marker = b[idx]
        idx += 1
        break if marker == 0xD9_u8 || marker == 0xDA_u8
        next if standalone_jpeg_marker?(marker)
        break if idx + 1 >= b.size

        seg_len = read_be16(b, idx)
        break if seg_len < 2 || idx + seg_len > b.size

        if sof_marker?(marker)
          return parse_jpeg_sof(b, idx, seg_len)
        end
        idx += seg_len
      end

      nil
    end

    private def self.skip_to_jpeg_marker(b : Bytes, idx : Int32) : Int32
      while idx < b.size && b[idx] != 0xFF_u8
        idx += 1
      end
      while idx < b.size && b[idx] == 0xFF_u8
        idx += 1
      end
      idx
    end

    private def self.standalone_jpeg_marker?(marker : UInt8) : Bool
      marker == 0x01_u8 || (marker >= 0xD0_u8 && marker <= 0xD7_u8)
    end

    private def self.parse_jpeg_sof(b : Bytes, idx : Int32, seg_len : Int32) : Tuple(Int32, Int32)?
      return nil if seg_len < 7

      height = read_be16(b, idx + 3)
      width = read_be16(b, idx + 5)
      (width > 0 && height > 0) ? {width, height} : nil
    end

    private def self.sof_marker?(marker : UInt8) : Bool
      marker.in?({0xC0_u8, 0xC1_u8, 0xC2_u8, 0xC3_u8, 0xC5_u8, 0xC6_u8, 0xC7_u8, 0xC9_u8, 0xCA_u8, 0xCB_u8})
    end

    private def self.read_be16(b : Bytes, offset : Int32) : Int32
      (b[offset].to_i32 << 8) | b[offset + 1].to_i32
    end

    private def self.read_be32(b : Bytes, offset : Int32) : Int32
      (b[offset].to_i32 << 24) |
        (b[offset + 1].to_i32 << 16) |
        (b[offset + 2].to_i32 << 8) |
        b[offset + 3].to_i32
    end

    private def self.read_le16(b : Bytes, offset : Int32) : Int32
      b[offset].to_i32 | (b[offset + 1].to_i32 << 8)
    end

    private def self.read_le24(b : Bytes, offset : Int32) : Int32
      b[offset].to_i32 | (b[offset + 1].to_i32 << 8) | (b[offset + 2].to_i32 << 16)
    end

    private def self.read_le32(b : Bytes, offset : Int32) : Int32
      b[offset].to_i32 |
        (b[offset + 1].to_i32 << 8) |
        (b[offset + 2].to_i32 << 16) |
        (b[offset + 3].to_i32 << 24)
    end
  end
end
