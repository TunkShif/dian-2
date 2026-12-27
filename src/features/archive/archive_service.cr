require "log"

module Archive
  Log = ::Log.for("dian.archive")

  class Error < Exception
  end

  class DuplicateError < Error
  end

  class FetchError < Error
  end

  # Persists QQ messages into `threads` / `messages` / `media_assets`.
  #
  # Handles:
  # - Image downloading & dual-dedup storage via `Media::AssetStore`
  # - Recursive `forward` expansion (inline `content` first, `get_forward_msg` fallback)
  # - Privacy-masked forwarded senders (e.g. `1094950020`, `0`) stored with `sender_id = nil`
  # - `reply` target fetching (including replies to forwarded threads) with graceful degradation
  # - Short-window concurrent deduplication for single-message saves
  class Service
    # QQ NT privacy-masked placeholder UINs observed in cross-group forwards.
    ANONYMOUS_FORWARD_USER_IDS = Set{"0", "1094950020"}

    MAX_FORWARD_DEPTH  = 4
    MAX_REPLY_DEPTH    = 2
    DEFAULT_DEDUPE_TTL = 5.seconds

    def initialize(
      @napcat : NapCat::Client = Dian.napcat_client,
      @asset_store : Media::AssetStore? = nil,
      @dedupe_ttl : Time::Span = DEFAULT_DEDUPE_TTL,
    )
      @dedupe = {} of Tuple(String, String) => Time::Instant
      @dedupe_mutex = Mutex.new
    end

    def fetch_message(raw_message_id : String) : NapCat::Message
      @napcat.get_msg(raw_message_id)
    rescue ex
      Log.warn(exception: ex) { "failed to fetch message (message_id=#{raw_message_id}, error=#{ex.message})" }
      raise FetchError.new("Failed to fetch message #{raw_message_id}", cause: ex)
    end

    def random_thread(group_id : String, *, sender_id : String? = nil) : ArchiveThread?
      random_threads(group_id, 1, sender_id: sender_id).first?
    end

    def random_threads(
      group_id : String,
      count : Int32,
      *,
      sender_id : String? = nil,
    ) : Array(ArchiveThread)
      return [] of ArchiveThread if count <= 0

      qs = ArchiveThread.filter(group_id: group_id, kind: ArchiveThread::Kind::Archive)

      if sender_id
        matching_ids = ArchiveMessage
          .filter(sender_id: sender_id)
          .pluck(:thread_id)
          .compact_map(&.first.as?(Int64 | Int32))
          .uniq!
        return [] of ArchiveThread if matching_ids.empty?

        qs = qs.filter(id__in: matching_ids)
      end

      candidate_ids = qs.pluck(:id).compact_map(&.first.as?(Int64 | Int32))
      return [] of ArchiveThread if candidate_ids.empty?

      picked_ids = candidate_ids.sample(Math.min(count, candidate_ids.size))
      by_id = ArchiveThread.filter(id__in: picked_ids).to_a.index_by(&.id!)
      picked_ids.compact_map { |id| by_id[id]? }
    end

    def save_single(
      group_id : String,
      creator_id : String,
      raw_message_id : String,
    ) : ArchiveThread
      key = {group_id, raw_message_id}
      acquire_dedupe!(key)

      begin
        message = fetch_message(raw_message_id)
        save_batch(group_id, creator_id, [message])
      rescue ex
        release_dedupe(key)
        raise ex
      end
    end

    def save_batch(
      group_id : String,
      creator_id : String,
      messages : Array(NapCat::Message),
      *,
      archived_at : Time = Time.utc,
    ) : ArchiveThread
      thread : ArchiveThread? = nil

      Marten::DB::Connection.default.transaction do
        created = ArchiveThread.create!(
          group_id: group_id,
          creator_id: creator_id,
          kind: ArchiveThread::Kind::Archive,
          archived_at: archived_at,
        )

        messages.each_with_index do |msg, idx|
          persist_message(
            thread: created,
            position: idx,
            msg: msg,
            group_id: group_id,
            in_forward: false,
            forward_depth: 0,
            reply_depth: 0,
            archived_at: archived_at,
          )
        end

        thread = created
      end

      thread || raise Error.new("Archive transaction did not create thread")
    end

    private def persist_message(
      thread : ArchiveThread,
      position : Int32,
      msg : NapCat::Message,
      group_id : String,
      in_forward : Bool,
      forward_depth : Int32,
      reply_depth : Int32,
      archived_at : Time,
    ) : ArchiveMessage
      stored = process_segments(
        msg.segments,
        group_id: group_id,
        forward_depth: forward_depth,
        reply_depth: reply_depth,
        archived_at: archived_at,
      )

      sender_id, sender_name = extract_sender(msg, in_forward: in_forward)
      seg_list = StoredSegmentList.new(stored)

      ArchiveMessage.create!(
        thread: thread,
        position: position,
        raw_message_id: msg.message_id > 0 ? msg.message_id.to_s : nil,
        sender_id: sender_id,
        sender_name: sender_name,
        sent_at: msg.time,
        segments: seg_list,
        plain_text: seg_list.plain_text,
      )
    end

    private def process_segments(
      segments : Array(NapCat::Segment),
      group_id : String,
      forward_depth : Int32,
      reply_depth : Int32,
      archived_at : Time,
    ) : Array(StoredSegment)
      result = [] of StoredSegment

      segments.each do |seg|
        result << convert_segment(
          seg,
          group_id: group_id,
          forward_depth: forward_depth,
          reply_depth: reply_depth,
          archived_at: archived_at,
        )
      end

      result
    end

    private def convert_segment(
      seg : NapCat::Segment,
      group_id : String,
      forward_depth : Int32,
      reply_depth : Int32,
      archived_at : Time,
    ) : StoredSegment
      case seg
      when NapCat::Segment::Text
        StoredSegment::Text.new(seg.text)
      when NapCat::Segment::At
        StoredSegment::At.new(seg.qq, resolve_member_name(group_id, seg.qq))
      when NapCat::Segment::Face
        StoredSegment::Face.new(seg.id)
      when NapCat::Segment::Image
        store_image_segment(seg)
      when NapCat::Segment::Forward
        expand_forward_segment(seg, group_id, forward_depth, reply_depth, archived_at)
      when NapCat::Segment::Reply
        expand_reply_segment(seg, group_id, forward_depth, reply_depth, archived_at)
      when NapCat::Segment::Record
        StoredSegment::Unsupported.new("record", "[语音]")
      else
        StoredSegment::Unsupported.new(seg.type, "[#{seg.type}]")
      end
    end

    private def store_image_segment(seg : NapCat::Segment::Image) : StoredSegment
      url = seg.url.try(&.strip.presence)
      unless url
        return StoredSegment::Unsupported.new("image", seg.summary.try(&.presence) || "[图片]")
      end

      store = resolved_asset_store
      unless store
        return StoredSegment::Unsupported.new("image", seg.summary.try(&.presence) || "[图片]")
      end

      asset = store.store_image(
        url,
        filename: seg.file.presence,
        file_size: seg.file_size,
      )
      StoredSegment::Image.new(asset.sha256!, seg.summary.try(&.presence))
    rescue ex
      Log.warn(exception: ex) { "failed to store image segment (file=#{seg.file}, error=#{ex.message})" }
      StoredSegment::Unsupported.new("image", seg.summary.try(&.presence) || "[图片]")
    end

    private def expand_forward_segment(
      seg : NapCat::Segment::Forward,
      group_id : String,
      forward_depth : Int32,
      reply_depth : Int32,
      archived_at : Time,
    ) : StoredSegment
      if forward_depth >= MAX_FORWARD_DEPTH
        return StoredSegment::Forward.new(seg.id, nil)
      end

      children = extract_forward_children(seg)
      if children.empty?
        return StoredSegment::Forward.new(seg.id, nil)
      end

      sub_thread = ArchiveThread.create!(
        group_id: group_id,
        creator_id: nil,
        kind: ArchiveThread::Kind::Forwarded,
        archived_at: archived_at,
      )

      children.each_with_index do |child, idx|
        persist_message(
          thread: sub_thread,
          position: idx,
          msg: child,
          group_id: group_id,
          in_forward: true,
          forward_depth: forward_depth + 1,
          reply_depth: reply_depth,
          archived_at: archived_at,
        )
      end

      StoredSegment::Forward.new(seg.id, sub_thread.id!.to_i64)
    rescue ex
      Log.warn(exception: ex) { "failed to expand forward segment (id=#{seg.id}, error=#{ex.message})" }
      StoredSegment::Forward.new(seg.id, nil)
    end

    private def extract_forward_children(seg : NapCat::Segment::Forward) : Array(NapCat::Message)
      if inline = seg.content
        parsed = inline.compact_map do |node|
          NapCat::Message.from_json(node.to_json)
        rescue ex
          Log.debug { "skipping unparseable inline forward node: #{ex.message}" }
          nil
        end
        return parsed unless parsed.empty?
      end

      return [] of NapCat::Message if seg.id.empty?
      @napcat.get_forward_msg(seg.id)
    rescue ex
      Log.warn(exception: ex) { "get_forward_msg fallback failed (id=#{seg.id}, error=#{ex.message})" }
      [] of NapCat::Message
    end

    private def expand_reply_segment(
      seg : NapCat::Segment::Reply,
      group_id : String,
      forward_depth : Int32,
      reply_depth : Int32,
      archived_at : Time,
    ) : StoredSegment
      if reply_depth >= MAX_REPLY_DEPTH || seg.id.empty?
        return StoredSegment::Reply.new(seg.id, nil)
      end

      target = @napcat.get_msg(seg.id)
      quoted_thread = ArchiveThread.create!(
        group_id: group_id,
        creator_id: nil,
        kind: ArchiveThread::Kind::Quoted,
        archived_at: archived_at,
      )

      quoted_msg = persist_message(
        thread: quoted_thread,
        position: 0,
        msg: target,
        group_id: group_id,
        in_forward: false,
        forward_depth: forward_depth,
        reply_depth: reply_depth + 1,
        archived_at: archived_at,
      )

      StoredSegment::Reply.new(seg.id, quoted_msg.id!.to_i64)
    rescue ex
      Log.debug { "could not fetch quoted reply target (id=#{seg.id}, error=#{ex.message})" }
      StoredSegment::Reply.new(seg.id, nil)
    end

    private def extract_sender(msg : NapCat::Message, *, in_forward : Bool) : Tuple(String?, String?)
      sender = msg.sender
      raw_uid = sender.try(&.user_id) || msg.user_id
      uid_str = raw_uid.try(&.to_s)
      name = sender.try(&.display_name)

      if in_forward && uid_str && ANONYMOUS_FORWARD_USER_IDS.includes?(uid_str)
        {nil, name}
      else
        {uid_str, name}
      end
    end

    private def resolve_member_name(group_id : String, qq : String) : String?
      return nil if qq.empty? || qq == "all"

      @napcat.group_member_info(group_id, qq).try(&.display_name)
    rescue
      nil
    end

    private def resolved_asset_store : Media::AssetStore?
      if store = @asset_store
        return store
      end

      settings = Marten.settings.dian
      return nil if settings.s3_endpoint.strip.empty? || settings.s3_bucket.strip.empty?

      Media::AssetStore.new(s3: Dian.s3_client, downloader: Dian.asset_downloader)
    end

    private def acquire_dedupe!(key : Tuple(String, String)) : Nil
      now = Time.instant
      @dedupe_mutex.synchronize do
        @dedupe.reject! { |_, expires_at| expires_at <= now }
        if @dedupe.has_key?(key)
          raise DuplicateError.new("Message #{key[1]} is already being archived")
        end
        @dedupe[key] = now + @dedupe_ttl
      end
    end

    private def release_dedupe(key : Tuple(String, String)) : Nil
      @dedupe_mutex.synchronize do
        @dedupe.delete(key)
      end
    end
  end
end
