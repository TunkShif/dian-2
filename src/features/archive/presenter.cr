require "./messages"

module Archive
  # Renders persisted `ArchiveThread` record(s) into outbound NapCat payloads
  # using I18n + ECR templates so all user-facing copy stays locale-aware.
  class Presenter
    MAX_RENDER_DEPTH        = 4
    FALLBACK_NODE_UIN       = "10000"
    DEFAULT_MAX_IMAGE_BYTES = 10_i64 * 1024 * 1024

    struct InlinePayload
      getter segments : Array(NapCat::Segment)
      getter followup_records : Array(NapCat::Segment::Record)

      def initialize(
        @segments : Array(NapCat::Segment),
        @followup_records : Array(NapCat::Segment::Record) = [] of NapCat::Segment::Record,
      )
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
      @location : Time::Location = Service::ASIA_SHANGHAI,
    )
    end

    def render(thread : ArchiveThread) : Payload
      budget = ImageBudget.new(@max_image_bytes)
      messages = thread.messages.order(:position).to_a

      if use_forward_card?(messages)
        ForwardPayload.new(build_forward_nodes(thread, messages, budget))
      elsif msg = messages.first?
        build_inline_payload(thread, msg, budget)
      else
        InlinePayload.new([NapCat::Segment::Text.new(header_line(thread, nil))] of NapCat::Segment)
      end
    end

    def render_batch(threads : Array(ArchiveThread), *, kind : Symbol = :random) : ForwardPayload
      budget = ImageBudget.new(@max_image_bytes)
      nickname_key = kind == :pic ? "archive.headers.pic_batch_nickname" : "archive.headers.random_batch_nickname"
      summary_key = kind == :pic ? "archive.headers.pic_batch_summary" : "archive.headers.random_batch_summary"

      nodes = [] of NapCat::Segment::Node
      nodes << NapCat::Segment::Node.new(
        user_id: FALLBACK_NODE_UIN,
        nickname: I18n.t(nickname_key),
        content: [
          NapCat::Segment::Text.new(I18n.t(summary_key, count: threads.size)),
        ] of NapCat::Segment,
      )

      threads.each do |thread|
        nodes << build_batch_thread_node(thread, budget, nickname_suffix: nil)
      end

      ForwardPayload.new(nodes)
    end

    def render_search(result : SearchResult) : Payload
      if result.total_count == 1 && result.threads.size == 1
        return render(result.threads.first)
      end

      budget = ImageBudget.new(@max_image_bytes)
      summary = if result.total_count > result.threads.size
                  I18n.t(
                    "archive.search.summary_truncated",
                    query: result.query,
                    total: result.total_count,
                    shown: result.threads.size,
                  )
                else
                  I18n.t(
                    "archive.search.summary",
                    query: result.query,
                    count: result.total_count,
                  )
                end

      nodes = [] of NapCat::Segment::Node
      nodes << NapCat::Segment::Node.new(
        user_id: FALLBACK_NODE_UIN,
        nickname: I18n.t("archive.search.nickname"),
        content: [NapCat::Segment::Text.new(summary)] of NapCat::Segment,
      )

      result.threads.each do |item|
        nodes << build_batch_thread_node(item, budget, nickname_suffix: nil)
      end

      ForwardPayload.new(nodes)
    end

    def render_on_this_day(result : OnThisDayResult) : Payload
      budget = ImageBudget.new(@max_image_bytes)
      target_label = format_month_day(result.month, result.day)

      if result.threads.size == 1
        thread = result.threads.first
        messages = thread.messages.order(:position).to_a
        if !use_forward_card?(messages) && (msg = messages.first?)
          banner = OnThisDayBannerMessage.new(
            target_label: target_label,
            window_days: result.window_days,
            count: 1,
            single_years_ago: years_ago(thread, result.reference_year),
            single_date: format_date(thread.archived_at),
            single_sender: display_sender(msg),
          ).to_s.strip

          records = [] of NapCat::Segment::Record
          body = render_message_segments(msg, depth: 0, allow_nested_nodes: false, budget: budget, records: records)
          lead = body.empty? ? banner : "#{banner}\n"
          segments = [NapCat::Segment::Text.new(lead)] of NapCat::Segment
          segments.concat(body)
          return InlinePayload.new(segments, records)
        end
      end

      banner = OnThisDayBannerMessage.new(
        target_label: target_label,
        window_days: result.window_days,
        count: result.threads.size,
      ).to_s.strip

      nodes = [] of NapCat::Segment::Node
      nodes << NapCat::Segment::Node.new(
        user_id: FALLBACK_NODE_UIN,
        nickname: I18n.t("archive.on_this_day.nickname"),
        content: [NapCat::Segment::Text.new(banner)] of NapCat::Segment,
      )

      result.threads.each do |item|
        suffix = I18n.t(
          "archive.on_this_day.years_ago_suffix",
          years: years_ago(item, result.reference_year),
        )
        nodes << build_batch_thread_node(item, budget, nickname_suffix: suffix)
      end

      ForwardPayload.new(nodes)
    end

    def deliver(thread : ArchiveThread, group_id : String, napcat : NapCat::Client) : Int64
      send_payload(render(thread), group_id, napcat)
    end

    def deliver_batch(
      threads : Array(ArchiveThread),
      group_id : String,
      napcat : NapCat::Client,
      *,
      kind : Symbol = :random,
    ) : Int64
      return deliver(threads.first, group_id, napcat) if threads.size == 1

      send_payload(render_batch(threads, kind: kind), group_id, napcat)
    end

    def deliver_search(result : SearchResult, group_id : String, napcat : NapCat::Client) : Int64
      send_payload(render_search(result), group_id, napcat)
    end

    def deliver_on_this_day(result : OnThisDayResult, group_id : String, napcat : NapCat::Client) : Int64
      send_payload(render_on_this_day(result), group_id, napcat)
    end

    private def send_payload(payload : Payload, group_id : String, napcat : NapCat::Client) : Int64
      case payload
      when InlinePayload
        last_id = napcat.send_group_msg(group_id, payload.segments)
        payload.followup_records.each do |record|
          last_id = napcat.send_group_msg(group_id, [record] of NapCat::Segment)
        end
        last_id
      when ForwardPayload
        napcat.send_group_forward_msg(group_id, payload.nodes)
      else
        raise Error.new("Unexpected presenter payload")
      end
    end

    private def use_forward_card?(messages : Array(ArchiveMessage)) : Bool
      return true if messages.size > 1
      return false if messages.empty?

      messages.first.segments!.items.any? do |seg|
        seg.is_a?(StoredSegment::Forward) && !seg.thread_id.nil?
      end
    end

    private def build_inline_payload(
      thread : ArchiveThread,
      msg : ArchiveMessage,
      budget : ImageBudget,
    ) : InlinePayload
      records = [] of NapCat::Segment::Record
      body = render_message_segments(msg, depth: 0, allow_nested_nodes: false, budget: budget, records: records)
      lead = body.empty? ? header_line(thread, msg) : "#{header_line(thread, msg)}\n"
      segments = [NapCat::Segment::Text.new(lead)] of NapCat::Segment
      segments.concat(body)
      InlinePayload.new(segments, records)
    end

    private def build_forward_nodes(
      thread : ArchiveThread,
      messages : Array(ArchiveMessage),
      budget : ImageBudget,
    ) : Array(NapCat::Segment::Node)
      nodes = [] of NapCat::Segment::Node
      nodes << NapCat::Segment::Node.new(
        user_id: FALLBACK_NODE_UIN,
        nickname: I18n.t("archive.headers.thread_nickname", id: thread.id!),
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
      *,
      nickname_suffix : String?,
    ) : NapCat::Segment::Node
      messages = thread.messages.order(:position).to_a

      if !use_forward_card?(messages) && (msg = messages.first?)
        uid = msg.sender_id.try(&.presence) || FALLBACK_NODE_UIN
        content = render_message_segments(msg, depth: 0, allow_nested_nodes: true, budget: budget)
        if content.empty?
          content << NapCat::Segment::Text.new(I18n.t("archive.placeholders.empty_message"))
        end
        sender = display_sender(msg)
        nickname = nickname_suffix ? "#{sender}#{nickname_suffix}" : sender
        return NapCat::Segment::Node.new(user_id: uid, nickname: nickname, content: content)
      end

      child_nodes = messages.map { |m| build_message_node(m, depth: 1, budget: budget).as(NapCat::Segment) }
      if child_nodes.empty?
        child_nodes << NapCat::Segment::Text.new(I18n.t("archive.placeholders.empty_message"))
      end

      base_nickname = I18n.t("archive.headers.thread_nickname", id: thread.id!)
      nickname = nickname_suffix ? "#{base_nickname}#{nickname_suffix}" : base_nickname
      NapCat::Segment::Node.new(
        user_id: FALLBACK_NODE_UIN,
        nickname: nickname,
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
        content << NapCat::Segment::Text.new(I18n.t("archive.placeholders.empty_message"))
      end

      NapCat::Segment::Node.new(user_id: uid, nickname: nickname, content: content)
    end

    private def render_message_segments(
      msg : ArchiveMessage,
      *,
      depth : Int32,
      allow_nested_nodes : Bool,
      budget : ImageBudget,
      records : Array(NapCat::Segment::Record)? = nil,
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
          if records && (record_seg = render_audio(seg, budget))
            records << record_seg
          else
            out << NapCat::Segment::Text.new(I18n.t("archive.placeholders.audio"))
          end
        when StoredSegment::Reply
          if quote_text = render_reply_prefix(seg)
            out << NapCat::Segment::Text.new(quote_text)
          end
        when StoredSegment::Forward
          out.concat(render_forward(seg, depth: depth, allow_nested_nodes: allow_nested_nodes, budget: budget))
        when StoredSegment::Unsupported
          out << NapCat::Segment::Text.new(unsupported_label(seg))
        end
      end

      out
    end

    private def render_audio(seg : StoredSegment::Audio, budget : ImageBudget) : NapCat::Segment::Record?
      s3 = resolved_s3_client
      return nil unless s3

      asset = MediaAsset.get(sha256: seg.asset_id)
      return nil unless asset

      s3_key = asset.s3_key
      return nil unless s3_key

      if (known_size = asset.byte_size) && !budget.consume?(known_size.to_i64)
        return nil
      end

      obj = s3.get_object(s3_key)
      return nil unless obj

      if asset.byte_size.nil? && !budget.consume?(obj.bytes.size.to_i64)
        return nil
      end

      NapCat::Segment::Record.from_base64(obj.bytes)
    rescue ex
      Log.warn(exception: ex) { "failed to fetch archived audio from S3 (asset_id=#{seg.asset_id}, error=#{ex.message})" }
      nil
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
      NapCat::Segment::Text.new(seg.summary.try(&.presence) || I18n.t("archive.placeholders.image"))
    end

    private def unsupported_label(seg : StoredSegment::Unsupported) : String
      if summary = seg.summary.try(&.presence)
        return summary
      end

      case seg.raw_type
      when "image"  then I18n.t("archive.placeholders.image")
      when "record" then I18n.t("archive.placeholders.audio")
      when "video"  then I18n.t("archive.placeholders.video")
      else               "[#{seg.raw_type}]"
      end
    end

    private def render_reply_prefix(seg : StoredSegment::Reply) : String?
      msg_id = seg.message_id
      return nil unless msg_id

      quoted = ArchiveMessage.get(id: msg_id)
      return nil unless quoted

      sender = display_sender(quoted)
      preview = summarize_message(quoted)
      "#{I18n.t("archive.headers.quote_prefix", sender: sender, preview: preview)}\n"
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
        return [NapCat::Segment::Text.new(I18n.t("archive.placeholders.forward"))] of NapCat::Segment
      end

      sub_thread = ArchiveThread.get(id: thread_id)
      return [NapCat::Segment::Text.new(I18n.t("archive.placeholders.forward"))] of NapCat::Segment unless sub_thread

      children = sub_thread.messages.order(:position).to_a
      return [NapCat::Segment::Text.new(I18n.t("archive.placeholders.forward"))] of NapCat::Segment if children.empty?

      children.map { |child| build_message_node(child, depth: depth + 1, budget: budget).as(NapCat::Segment) }
    end

    private def summarize_message(msg : ArchiveMessage) : String
      if text = msg.plain_text.try(&.strip.presence)
        return text.size > 60 ? "#{text[0, 60]}..." : text
      end

      first = msg.segments!.items.first?
      case first
      when StoredSegment::Forward     then I18n.t("archive.placeholders.forwarded_message")
      when StoredSegment::Image       then first.summary.try(&.presence) || I18n.t("archive.placeholders.image")
      when StoredSegment::Audio       then I18n.t("archive.placeholders.audio")
      when StoredSegment::Unsupported then unsupported_label(first)
      else                                 I18n.t("archive.placeholders.message")
      end
    end

    private def header_line(thread : ArchiveThread, msg : ArchiveMessage?) : String
      date = format_date(thread.archived_at)
      if msg
        InlineHeaderMessage.new(thread.id!.to_i64, date, display_sender(msg)).to_s.strip
      else
        I18n.t("archive.headers.inline_compact", id: thread.id!, date: date)
      end
    end

    private def forward_header(thread : ArchiveThread, count : Int32) : String
      I18n.t(
        "archive.headers.forward_summary",
        id: thread.id!,
        date: format_date(thread.archived_at),
        count: count,
      )
    end

    private def format_date(time : Time?) : String
      return I18n.t("archive.placeholders.unknown_date") unless time
      time.in(@location).to_s("%Y-%m-%d")
    end

    private def format_month_day(month : Int32, day : Int32) : String
      sprintf("%02d-%02d", month, day)
    end

    private def years_ago(thread : ArchiveThread, reference_year : Int32) : Int32
      archived = thread.archived_at
      return 1 unless archived

      Math.max(1, reference_year - archived.in(@location).year)
    end

    private def display_sender(msg : ArchiveMessage) : String
      msg.sender_name.try(&.presence) || msg.sender_id.try(&.presence) || I18n.t("archive.placeholders.default_sender")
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
