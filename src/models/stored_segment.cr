require "json"

# Normalized, storage-independent message segment union persisted in `messages.segments`.
abstract struct StoredSegment
  include JSON::Serializable

  use_json_discriminator "type", {
    text:        Text,
    at:          At,
    face:        Face,
    image:       Image,
    audio:       Audio,
    reply:       Reply,
    forward:     Forward,
    unsupported: Unsupported,
  }

  abstract def type : String

  def self.extract_plain_text(segments : Enumerable(StoredSegment)) : String?
    parts = segments.compact_map do |seg|
      if seg.is_a?(Text)
        stripped = seg.text.strip
        stripped.empty? ? nil : stripped
      end
    end

    parts.empty? ? nil : parts.join(" ")
  end

  struct Text < StoredSegment
    getter type : String = "text"
    getter text : String

    def initialize(@text : String)
    end
  end

  struct At < StoredSegment
    getter type : String = "at"
    getter qq : String
    getter name : String?

    def initialize(@qq : String, @name : String? = nil)
    end
  end

  struct Face < StoredSegment
    getter type : String = "face"
    getter id : String

    def initialize(@id : String)
    end
  end

  struct Image < StoredSegment
    getter type : String = "image"
    getter asset_id : String
    getter summary : String?

    def initialize(@asset_id : String, @summary : String? = nil)
    end
  end

  struct Audio < StoredSegment
    getter type : String = "audio"
    getter asset_id : String
    getter duration_ms : Int32?

    def initialize(@asset_id : String, @duration_ms : Int32? = nil)
    end
  end

  struct Reply < StoredSegment
    getter type : String = "reply"
    getter raw_id : String
    getter message_id : Int64?

    def initialize(@raw_id : String, @message_id : Int64? = nil)
    end
  end

  struct Forward < StoredSegment
    getter type : String = "forward"
    getter raw_id : String
    getter thread_id : Int64?

    def initialize(@raw_id : String, @thread_id : Int64? = nil)
    end
  end

  struct Unsupported < StoredSegment
    getter type : String = "unsupported"
    getter raw_type : String
    getter summary : String?

    def initialize(@raw_type : String, @summary : String? = nil)
    end
  end
end

struct StoredSegmentList
  include JSON::Serializable
  include Enumerable(StoredSegment)

  getter items : Array(StoredSegment)

  def initialize(@items : Array(StoredSegment) = [] of StoredSegment)
  end

  def each(&)
    @items.each { |item| yield item }
  end

  def size : Int32
    @items.size
  end

  def empty? : Bool
    @items.empty?
  end

  def plain_text : String?
    StoredSegment.extract_plain_text(@items)
  end
end
