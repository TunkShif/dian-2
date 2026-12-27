module Archive
  # Renders persisted `ArchiveThread` record(s) into outbound NapCat payloads:
  # - Single plain/media message (no expanded forward sub-thread) -> inline mixed segments
  # - Multi-message thread, expanded forward, or multi-thread batch -> native QQ forward card
  class Presenter
    MAX_RENDER_DEPTH        = 4
    FALLBACK_NODE_UIN       = "10000"
    FALLBACK_USER_NAME      = "群友"
    DEFAULT_MAX_IMAGE_BYTES = 10_i64 * 1024 * 1024

    struct InlinePayload
      getter segments : Array(NapCat::Segment)

      def initialize(@segments : Array(NapCat::Segment))
      end
    end

    struct ForwardPayload
      getter nodes : Array(NapCat::Segment::Node)

      def initialize(@nodes : Array(NapCat::Segment::Node))
      end
    end

    alias Payload = InlinePayload | ForwardPayload

    private class ImageBudget
      def initialize(@remaining : Int64)
      end

      def consume?(bytes : Int64) : Bool
        return false if bytes > @remaining

        @remaining -= bytes
        true
      end
    end

    def initialize(
      @s3 : S3::Client? = nil,
      @max_image_bytes : Int64 = DEFAULT_MAX_IMAGE_BYTES,
    )
    end

    def render(thread : ArchiveThread) : Payload
      budget = ImageBudget.new(@max_image_bytes)
      messages = thread.messages.order(:position).to_a

      if use_forward_card?(messages)
        ForwardPayload.new(build_forward_nodes(thread, messages, budget))
      elsif msg = messages.first?
        InlinePayload.new(build_inline_segments(thread, msg, budget))
      else
        InlinePayload.new([NapCat::Segment::Text.new(header_line(thread, nil))] of NapCat::Segment)
      end
    end

    def render_batch(threads : Array(ArchiveThread)) : ForwardPayload
      budget = ImageBudget.new(@max_image_bytes)
      nodes = [] of NapCat::Segment::Node
      nodes << NapCat::Segment::Node.new(
        user_id: FALLBACK_NODE_UIN,
        nickname: "🎲 随机入典",
        content: [NapCat::Segment::Text.new("🎲 随机抽取 #{threads.size} 条入典记录")] of NapCat::Segment,
      )

      threads.each do |thread|
        nodes << build_batch_thread_node(thread, budget)
      end

      ForwardPayload.new(nodes)
    end

    def deliver(thread : ArchiveThread, group_id : String, napcat : NapCat::Client) : Int64
      case payload = render(thread)
      when InlinePayload
        napcat.send_group_msg(group_id, payload.segments)
      when ForwardPayload
        napcat.send_group_forward_msg(group_id, payload.nodes)
      else
        raise Error.new("Unexpected presenter payload")
      end
    end

    def deliver_batch(threads : Array(ArchiveThread), group_id : String, napcat : NapCat::Client) : Int64
      return deliver(threads.first, group_id, napcat) if threads.size == 1

      payload = render_batch(threads)
      napcat.send_group_forward_msg(group_id, payload.nodes)
    end

    private def use_forward_card?(messages : Array(ArchiveMessage)) : Bool
      return true if messages.size > 1
      return false if messages.empty?

      messages.first.segments!.items.any? do |seg|
        seg.is_a?(StoredSegment::Forward) && !seg.thread_id.nil?
      end
    end

    private def build_inline_segments(
      thread : ArchiveThread,
      msg : ArchiveMessage,
      budget : ImageBudget,
    ) : Array(NapCat::Segment)
      out = [] of NapCat::Segment
      out << NapCat::Segment::Text.new("#{header_line(thread, msg)}\n")
      out.concat(render_message_segments(msg, depth: 0, allow_nested_nodes: false, budget: budget))
      out
    end

    private def build_forward_nodes(
      thread : ArchiveThread,
      messages : Array(ArchiveMessage),
      budget : ImageBudget,
    ) : Array(NapCat::Segment::Node)
      nodes = [] of NapCat::Segment::Node
      nodes << NapCat::Segment::Node.new(
        user_id: FALLBACK_NODE_UIN,
        nickname: "典 ##{thread.id!}",
        content: [NapCat::Segment::Text.new(forward_header(thread, messages.size))] of NapCat::Segment,
      )

      messages.each do |msg|
        nodes << build_message_node(msg, depth: 0, budget: budget)
      end

      nodes
    end

    private def build_batch_thread_node(
      thread : ArchiveThread,
      budget : ImageBudget,
    ) : NapCat::Segment::Node
      messages = thread.messages.order(:position).to_a

      if !use_forward_card?(messages) && (msg = messages.first?)
        uid = msg.sender_id.try(&.presence) || FALLBACK_NODE_UIN
        content = [NapCat::Segment::Text.new("📜 ##{thread.id!} · #{format_date(thread.archived_at)}\n")] of NapCat::Segment
        content.concat(render_message_segments(msg, depth: 0, allow_nested_nodes: true, budget: budget))
        return NapCat::Segment::Node.new(user_id: uid, nickname: display_sender(msg), content: content)
      end

      child_nodes = messages.map { |m| build_message_node(m, depth: 1, budget: budget).as(NapCat::Segment) }
      if child_nodes.empty?
        child_nodes << NapCat::Segment::Text.new("[空消息]")
      end

      NapCat::Segment::Node.new(
        user_id: FALLBACK_NODE_UIN,
        nickname: "典 ##{thread.id!} (#{format_date(thread.archived_at)})",
        content: child_nodes,
      )
    end

    private def build_message_node(
      msg : ArchiveMessage,
      depth : Int32,
      budget : ImageBudget,
    ) : NapCat::Segment::Node
      uid = msg.sender_id.try(&.presence) || FALLBACK_NODE_UIN
      nickname = display_sender(msg)
      content = render_message_segments(msg, depth: depth, allow_nested_nodes: true, budget: budget)
      if content.empty?
        content << NapCat::Segment::Text.new("[空消息]")
      end

      NapCat::Segment::Node.new(user_id: uid, nickname: nickname, content: content)
    end

    private def render_message_segments(
      msg : ArchiveMessage,
      *,
      depth : Int32,
      allow_nested_nodes : Bool,
      budget : ImageBudget,
    ) : Array(NapCat::Segment)
      out = [] of NapCat::Segment

      msg.segments!.items.each do |seg|
        case seg
        when StoredSegment::Text
          out << NapCat::Segment::Text.new(seg.text)
        when StoredSegment::At
          label = seg.name.try(&.presence) || seg.qq
          out << NapCat::Segment::Text.new("@#{label}")
        when StoredSegment::Face
          out << NapCat::Segment::Face.new(seg.id)
        when StoredSegment::Image
          out << render_image(seg, budget)
        when StoredSegment::Audio
          out << NapCat::Segment::Text.new("[语音]")
        when StoredSegment::Reply
          if quote_text = render_reply_prefix(seg)
            out << NapCat::Segment::Text.new(quote_text)
          end
        when StoredSegment::Forward
          out.concat(render_forward(seg, depth: depth, allow_nested_nodes: allow_nested_nodes, budget: budget))
        when StoredSegment::Unsupported
          out << NapCat::Segment::Text.new(seg.summary.try(&.presence) || "[#{seg.raw_type}]")
        end
      end

      out
    end

    private def render_image(seg : StoredSegment::Image, budget : ImageBudget) : NapCat::Segment
      s3 = resolved_s3_client
      return image_fallback(seg) unless s3

      asset = MediaAsset.get(sha256: seg.asset_id)
      return image_fallback(seg) unless asset

      s3_key = asset.s3_key
      return image_fallback(seg) unless s3_key

      if (known_size = asset.byte_size) && !budget.consume?(known_size.to_i64)
        return image_fallback(seg)
      end

      obj = s3.get_object(s3_key)
      return image_fallback(seg) unless obj

      if asset.byte_size.nil? && !budget.consume?(obj.bytes.size.to_i64)
        return image_fallback(seg)
      end

      NapCat::Segment::Image.from_base64(obj.bytes)
    rescue ex
      Log.warn(exception: ex) { "failed to fetch archived image from S3 (asset_id=#{seg.asset_id}, error=#{ex.message})" }
      image_fallback(seg)
    end

    private def image_fallback(seg : StoredSegment::Image) : NapCat::Segment
      NapCat::Segment::Text.new(seg.summary.try(&.presence) || "[图片]")
    end

    private def render_reply_prefix(seg : StoredSegment::Reply) : String?
      msg_id = seg.message_id
      return nil unless msg_id

      quoted = ArchiveMessage.get(id: msg_id)
      return nil unless quoted

      sender = display_sender(quoted)
      preview = summarize_message(quoted)
      "↩️ 引用 #{sender}：#{preview}\n"
    end

    private def render_forward(
      seg : StoredSegment::Forward,
      *,
      depth : Int32,
      allow_nested_nodes : Bool,
      budget : ImageBudget,
    ) : Array(NapCat::Segment)
      thread_id = seg.thread_id
      if !allow_nested_nodes || thread_id.nil? || depth >= MAX_RENDER_DEPTH
        return [NapCat::Segment::Text.new("[聊天记录]")] of NapCat::Segment
      end

      sub_thread = ArchiveThread.get(id: thread_id)
      return [NapCat::Segment::Text.new("[聊天记录]")] of NapCat::Segment unless sub_thread

      children = sub_thread.messages.order(:position).to_a
      return [NapCat::Segment::Text.new("[聊天记录]")] of NapCat::Segment if children.empty?

      children.map { |child| build_message_node(child, depth: depth + 1, budget: budget).as(NapCat::Segment) }
    end

    private def summarize_message(msg : ArchiveMessage) : String
      if text = msg.plain_text.try(&.strip.presence)
        return text.size > 60 ? "#{text[0, 60]}..." : text
      end

      first = msg.segments!.items.first?
      case first
      when StoredSegment::Forward     then "[转发消息]"
      when StoredSegment::Image       then first.summary.try(&.presence) || "[图片]"
      when StoredSegment::Audio       then "[语音]"
      when StoredSegment::Unsupported then first.summary.try(&.presence) || "[#{first.raw_type}]"
      else                                 "[消息]"
      end
    end

    private def header_line(thread : ArchiveThread, msg : ArchiveMessage?) : String
      date = format_date(thread.archived_at)
      sender = msg ? display_sender(msg) : nil
      if sender
        "📜 ##{thread.id!} · #{date} · #{sender}"
      else
        "📜 ##{thread.id!} · #{date}"
      end
    end

    private def forward_header(thread : ArchiveThread, count : Int32) : String
      date = format_date(thread.archived_at)
      "📜 典 ##{thread.id!} · #{date} · 共 #{count} 条消息"
    end

    private def format_date(time : Time?) : String
      return "未知日期" unless time
      time.to_utc.to_s("%Y-%m-%d")
    end

    private def display_sender(msg : ArchiveMessage) : String
      msg.sender_name.try(&.presence) || msg.sender_id.try(&.presence) || FALLBACK_USER_NAME
    end

    private def resolved_s3_client : S3::Client?
      if client = @s3
        return client
      end

      settings = Marten.settings.dian
      return nil if settings.s3_endpoint.strip.empty? || settings.s3_bucket.strip.empty?

      Dian.s3_client
    end
  end
end
