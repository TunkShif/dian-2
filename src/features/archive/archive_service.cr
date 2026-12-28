require "log"

module Archive
  Log = ::Log.for("dian.archive")

  class Error < Exception
  end

  class DuplicateError < Error
  end

  class FetchError < Error
  end

  struct OnThisDayResult
    getter threads : Array(ArchiveThread)
    getter month : Int32
    getter day : Int32
    getter window_days : Int32
    getter reference_year : Int32

    def initialize(
      @threads : Array(ArchiveThread),
      @month : Int32,
      @day : Int32,
      @window_days : Int32,
      @reference_year : Int32,
    )
    end

    def empty? : Bool
      @threads.empty?
    end

    def exact? : Bool
      @window_days == 0
    end
  end

  struct SearchResult
    getter threads : Array(ArchiveThread)
    getter total_count : Int32
    getter query : String

    def initialize(
      @threads : Array(ArchiveThread),
      @total_count : Int32,
      @query : String,
    )
    end

    def empty? : Bool
      @threads.empty?
    end
  end

  struct QuizChoice
    getter sender_id : String
    getter sender_name : String

    def initialize(@sender_id : String, @sender_name : String)
    end
  end

  struct QuizQuestion
    getter thread : ArchiveThread
    getter quote_text : String
    getter choices : Array(QuizChoice)
    getter answer_index : Int32

    def initialize(
      @thread : ArchiveThread,
      @quote_text : String,
      @choices : Array(QuizChoice),
      @answer_index : Int32,
    )
    end

    def answer : QuizChoice
      @choices[@answer_index]
    end
  end

  struct GroupStats
    getter group_id : String
    getter thread_count : Int64
    getter earliest_at : String?
    getter latest_at : String?

    def initialize(@group_id : String, @thread_count : Int64, @earliest_at : String?, @latest_at : String?)
    end
  end

  # Persists and queries QQ messages in `threads` / `messages` / `media_assets`.
  class Service
    # QQ NT privacy-masked placeholder UINs observed in cross-group forwards.
    ANONYMOUS_FORWARD_USER_IDS = Set{"0", "1094950020"}

    MAX_FORWARD_DEPTH   = 4
    MAX_REPLY_DEPTH     = 2
    DEFAULT_DEDUPE_TTL  = 5.seconds
    ASIA_SHANGHAI       = Time::Location.fixed("UTC+8", 8 * 3600)
    ON_THIS_DAY_WINDOWS = [0, 3, 7]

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

    def random_thread(
      group_id : String,
      *,
      sender_id : String? = nil,
      only_with_images : Bool = false,
      segment_type : String? = nil,
    ) : ArchiveThread?
      random_threads(
        group_id,
        1,
        sender_id: sender_id,
        only_with_images: only_with_images,
        segment_type: segment_type,
      ).first?
    end

    def random_threads(
      group_id : String,
      count : Int32,
      *,
      sender_id : String? = nil,
      only_with_images : Bool = false,
      segment_type : String? = nil,
    ) : Array(ArchiveThread)
      return [] of ArchiveThread if count <= 0

      target_type = segment_type || (only_with_images ? "image" : nil)
      candidate_ids = if target_type
                        segment_type_thread_ids(group_id, sender_id, target_type)
                      else
                        qs = group_archive_queryset(group_id, sender_id)
                        return [] of ArchiveThread unless qs
                        qs.pluck(:id).compact_map(&.first.as?(Int64 | Int32)).map(&.to_i64)
                      end
      return [] of ArchiveThread if candidate_ids.empty?

      picked_ids = candidate_ids.sample(Math.min(count, candidate_ids.size))
      load_threads_in_order(picked_ids)
    end

    def search_threads(
      group_id : String,
      query : String,
      *,
      sender_id : String? = nil,
      limit : Int32 = 5,
    ) : SearchResult
      cleaned = query.strip
      terms = cleaned.split(/\s+/).reject(&.empty?)
      return SearchResult.new([] of ArchiveThread, 0, cleaned) if terms.empty? || limit <= 0

      where_sql, params = build_search_where(group_id, terms, sender_id)

      total_count = 0
      matched_ids = [] of Int64

      Marten::DB::Connection.default.open do |db|
        count_sql = "SELECT COUNT(DISTINCT t.id) FROM threads t INNER JOIN messages m ON m.thread_id = t.id WHERE #{where_sql}"
        total_count = db.scalar(count_sql, args: params).as(Int64 | Int32).to_i

        if total_count > 0
          list_sql = "SELECT DISTINCT t.id FROM threads t INNER JOIN messages m ON m.thread_id = t.id " \
                     "WHERE #{where_sql} ORDER BY t.archived_at DESC, t.id DESC LIMIT ?"
          list_params = params.dup
          list_params << limit.to_i64
          db.query_each(list_sql, args: list_params) do |rs|
            matched_ids << rs.read(Int64)
          end
        end
      end

      SearchResult.new(load_threads_in_order(matched_ids), total_count, cleaned)
    end

    def random_quiz_question(
      group_id : String,
      *,
      choice_count : Int32 = 4,
      min_length : Int32 = 6,
      max_length : Int32 = 220,
    ) : QuizQuestion?
      speakers = group_speakers(group_id)
      return nil if speakers.size < 2

      candidates = quiz_candidate_rows(group_id, min_length, max_length)
      return nil if candidates.empty?

      thread_id, sender_id, sender_name, quote_text = candidates.sample
      thread = ArchiveThread.get(id: thread_id)
      return nil unless thread

      correct = QuizChoice.new(sender_id, sender_name)
      distractors = speakers.reject { |s| s.sender_id == sender_id }
      return nil if distractors.empty?

      picked_distractors = distractors.sample(Math.min(choice_count - 1, distractors.size))
      choices = ([correct] + picked_distractors).shuffle
      answer_index = choices.index { |c| c.sender_id == sender_id } || 0

      QuizQuestion.new(
        thread: thread,
        quote_text: quote_text,
        choices: choices,
        answer_index: answer_index,
      )
    end

    def on_this_day(
      group_id : String,
      *,
      sender_id : String? = nil,
      month : Int32? = nil,
      day : Int32? = nil,
      limit : Int32 = 5,
      now : Time = Time.utc,
      location : Time::Location = ASIA_SHANGHAI,
      windows : Array(Int32) = ON_THIS_DAY_WINDOWS,
    ) : OnThisDayResult
      local_now = now.in(location)
      target_month = month || local_now.month
      target_day = day || local_now.day
      current_year = local_now.year

      base_qs = group_archive_queryset(group_id, sender_id)
      unless base_qs
        return OnThisDayResult.new([] of ArchiveThread, target_month, target_day, 0, current_year)
      end

      earliest = base_qs.order(:archived_at).first
      earliest_time = earliest.try(&.archived_at)
      if earliest_time.nil? || earliest_time.in(location).year >= current_year
        return OnThisDayResult.new([] of ArchiveThread, target_month, target_day, 0, current_year)
      end

      earliest_year = earliest_time.in(location).year
      years = (earliest_year..(current_year - 1)).to_a.reverse!

      windows.each do |window|
        by_year = collect_on_this_day_by_year(base_qs, years, target_month, target_day, window, location)
        next if by_year.empty?

        picked = pick_across_years(by_year, limit)
        return OnThisDayResult.new(picked, target_month, target_day, window, current_year)
      end

      OnThisDayResult.new([] of ArchiveThread, target_month, target_day, 0, current_year)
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

    def self.group_stats(group_ids : Array(String)) : Hash(String, GroupStats)
      result = {} of String => GroupStats
      return result if group_ids.empty?

      placeholders = Array.new(group_ids.size, "?").join(", ")
      params = [] of ::DB::Any
      group_ids.each { |gid| params << gid }
      params << "Archive"

      sql = "SELECT group_id, COUNT(*), MIN(archived_at), MAX(archived_at) " \
            "FROM threads WHERE group_id IN (#{placeholders}) AND kind = ? GROUP BY group_id"

      Marten::DB::Connection.default.open do |db|
        db.query_each(sql, args: params) do |rs|
          gid = rs.read(String)
          cnt = rs.read(Int64)
          earliest = rs.read(String?)
          latest = rs.read(String?)
          result[gid] = GroupStats.new(gid, cnt, earliest.try(&.[0, 10]?), latest.try(&.[0, 10]?))
        end
      end

      result
    end

    private def scope_group_ids(group_id : String) : Array(String)
      GroupClusterMember.scope_group_ids(group_id)
    end

    private def group_in_clause(group_id : String) : Tuple(String, Array(::DB::Any))
      ids = scope_group_ids(group_id)
      placeholders = Array.new(ids.size, "?").join(", ")
      params = [] of ::DB::Any
      ids.each { |gid| params << gid }
      {"t.group_id IN (#{placeholders})", params}
    end

    private def group_archive_queryset(group_id : String, sender_id : String?)
      qs = ArchiveThread.filter(group_id__in: scope_group_ids(group_id), kind: ArchiveThread::Kind::Archive)
      return qs unless sender_id

      matching_ids = ArchiveMessage
        .filter(sender_id: sender_id)
        .pluck(:thread_id)
        .compact_map(&.first.as?(Int64 | Int32))
        .uniq!
      return nil if matching_ids.empty?

      qs.filter(id__in: matching_ids)
    end

    private def load_threads_in_order(ids : Array(Int64)) : Array(ArchiveThread)
      return [] of ArchiveThread if ids.empty?

      by_id = ArchiveThread.filter(id__in: ids).to_a.index_by(&.id!.to_i64)
      ids.compact_map { |id| by_id[id]? }
    end

    private def segment_type_thread_ids(
      group_id : String,
      sender_id : String?,
      segment_type : String,
    ) : Array(Int64)
      group_clause, params = group_in_clause(group_id)
      clauses = [
        group_clause,
        "t.kind = ?",
        "EXISTS (SELECT 1 FROM json_each(m.segments, '$.items') WHERE json_extract(value, '$.type') = ?)",
      ]
      params << "Archive"
      params << segment_type

      if sender_id
        clauses << "m.sender_id = ?"
        params << sender_id
      end

      ids = [] of Int64
      sql = "SELECT DISTINCT t.id FROM threads t INNER JOIN messages m ON m.thread_id = t.id WHERE #{clauses.join(" AND ")}"
      Marten::DB::Connection.default.open do |db|
        db.query_each(sql, args: params) do |rs|
          ids << rs.read(Int64)
        end
      end
      ids
    end

    private def build_search_where(
      group_id : String,
      terms : Array(String),
      sender_id : String?,
    ) : Tuple(String, Array(::DB::Any))
      group_clause, params = group_in_clause(group_id)
      clauses = [group_clause, "t.kind = ?"]
      params << "Archive"

      if sender_id
        clauses << "m.sender_id = ?"
        params << sender_id
      end

      terms.each do |term|
        if term.size >= 3
          clauses << "m.id IN (SELECT rowid FROM messages_fts WHERE messages_fts MATCH ?)"
          params << fts_trigram_phrase(term)
        else
          clauses << "m.plain_text LIKE ? ESCAPE '\\'"
          params << "%#{escape_like(term)}%"
        end
      end

      {clauses.join(" AND "), params}
    end

    private def fts_trigram_phrase(term : String) : String
      "\"#{term.gsub('"', "\"\"")}\""
    end

    private def escape_like(term : String) : String
      term.gsub('\\', "\\\\").gsub('%', "\\%").gsub('_', "\\_")
    end

    private def group_speakers(group_id : String) : Array(QuizChoice)
      group_clause, params = group_in_clause(group_id)
      params << "Archive"
      sql = <<-SQL
        SELECT m.sender_id, m.sender_name
        FROM messages m
        INNER JOIN threads t ON t.id = m.thread_id
        WHERE #{group_clause}
          AND t.kind = ?
          AND m.sender_id IS NOT NULL
          AND m.sender_id != ''
          AND m.sender_name IS NOT NULL
          AND m.sender_name != ''
        ORDER BY t.archived_at DESC, m.id DESC
        SQL

      seen = Set(String).new
      speakers = [] of QuizChoice

      Marten::DB::Connection.default.open do |db|
        db.query_each(sql, args: params) do |rs|
          sid = rs.read(String)
          sname = rs.read(String)
          next if seen.includes?(sid)

          seen << sid
          speakers << QuizChoice.new(sid, sname)
        end
      end

      speakers
    end

    private def quiz_candidate_rows(
      group_id : String,
      min_length : Int32,
      max_length : Int32,
    ) : Array(Tuple(Int64, String, String, String))
      group_clause, params = group_in_clause(group_id)
      params << "Archive"
      params << min_length
      params << max_length
      sql = <<-SQL
        SELECT t.id, m.sender_id, m.sender_name, m.plain_text
        FROM threads t
        INNER JOIN messages m ON m.thread_id = t.id
        WHERE #{group_clause}
          AND t.kind = ?
          AND m.position = 0
          AND m.sender_id IS NOT NULL
          AND m.sender_id != ''
          AND m.sender_name IS NOT NULL
          AND m.sender_name != ''
          AND m.plain_text IS NOT NULL
          AND LENGTH(TRIM(m.plain_text)) BETWEEN ? AND ?
          AND NOT EXISTS (
            SELECT 1 FROM messages m2 WHERE m2.thread_id = t.id AND m2.position > 0
          )
        SQL

      rows = [] of Tuple(Int64, String, String, String)
      Marten::DB::Connection.default.open do |db|
        db.query_each(sql, args: params) do |rs|
          tid = rs.read(Int64)
          sid = rs.read(String)
          sname = rs.read(String)
          text = rs.read(String).strip
          next if text.starts_with?("http://") || text.starts_with?("https://")
          next if sname.size >= 2 && text.includes?(sname)

          rows << {tid, sid, sname, text}
        end
      end
      rows
    end

    private def collect_on_this_day_by_year(
      base_qs,
      years : Array(Int32),
      month : Int32,
      day : Int32,
      window : Int32,
      location : Time::Location,
    ) : Hash(Int32, Array(ArchiveThread))
      by_year = {} of Int32 => Array(ArchiveThread)

      years.each do |year|
        start_utc, end_utc = local_date_window_utc(year, month, day, window, location)
        matched = base_qs.filter(archived_at__gte: start_utc, archived_at__lt: end_utc).to_a
        by_year[year] = matched unless matched.empty?
      end

      by_year
    end

    private def local_date_window_utc(
      year : Int32,
      month : Int32,
      day : Int32,
      window : Int32,
      location : Time::Location,
    ) : Tuple(Time, Time)
      if month == 2 && day == 29 && !Time.leap_year?(year)
        anchor = Time.local(year, 2, 28, location: location)
        start_local = anchor - window.days
        end_local = anchor + (window + 2).days
      else
        anchor = Time.local(year, month, day, location: location)
        start_local = anchor - window.days
        end_local = anchor + (window + 1).days
      end

      {start_local.to_utc, end_local.to_utc}
    end

    private def pick_across_years(
      by_year : Hash(Int32, Array(ArchiveThread)),
      limit : Int32,
    ) : Array(ArchiveThread)
      picked = [] of ArchiveThread
      leftovers = [] of ArchiveThread

      by_year.keys.sort!.reverse!.each do |year|
        pool = by_year[year].shuffle
        if picked.size < limit && (first = pool.shift?)
          picked << first
        end
        leftovers.concat(pool)
      end

      remaining = limit - picked.size
      if remaining > 0 && !leftovers.empty?
        picked.concat(leftovers.sample(Math.min(remaining, leftovers.size)))
      end

      picked.sort_by! { |t| -(t.archived_at.try(&.to_unix) || 0_i64) }
      picked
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
        store_record_segment(seg)
      else
        StoredSegment::Unsupported.new(seg.type, nil)
      end
    end

    private def store_record_segment(seg : NapCat::Segment::Record) : StoredSegment
      store = resolved_asset_store
      return StoredSegment::Unsupported.new("record", nil) unless store

      filename = seg.file.strip.presence
      file_size = seg.file_size.try(&.strip.presence)
      if existing = store.find_by_fingerprint(filename, file_size)
        return StoredSegment::Audio.new(existing.sha256!, existing.duration_ms.try(&.to_i32))
      end

      fingerprint = (filename && file_size) ? Media::AssetStore.source_fingerprint(filename, file_size) : nil
      url = seg.url.try(&.strip.presence)

      if filename
        if bytes = fetch_record_mp3(filename)
          asset = store.store_audio_bytes(
            bytes,
            content_type_hint: "audio/mpeg",
            source_fingerprint: fingerprint,
            original_url: url,
          )
          return StoredSegment::Audio.new(asset.sha256!, asset.duration_ms.try(&.to_i32))
        end
      end

      if url
        asset = store.store_audio(url, filename: filename, file_size: file_size)
        return StoredSegment::Audio.new(asset.sha256!, asset.duration_ms.try(&.to_i32))
      end

      StoredSegment::Unsupported.new("record", nil)
    rescue ex
      Log.warn(exception: ex) { "failed to store record segment (file=#{seg.file}, error=#{ex.message})" }
      StoredSegment::Unsupported.new("record", nil)
    end

    private def fetch_record_mp3(filename : String) : Bytes?
      @napcat.get_record(filename, out_format: "mp3")
    rescue ex
      Log.debug { "get_record(mp3) failed for #{filename}, will fall back to URL: #{ex.message}" }
      nil
    end

    private def store_image_segment(seg : NapCat::Segment::Image) : StoredSegment
      url = seg.url.try(&.strip.presence)
      unless url
        return StoredSegment::Unsupported.new("image", seg.summary.try(&.presence))
      end

      store = resolved_asset_store
      unless store
        return StoredSegment::Unsupported.new("image", seg.summary.try(&.presence))
      end

      asset = store.store_image(
        url,
        filename: seg.file.presence,
        file_size: seg.file_size,
      )
      StoredSegment::Image.new(asset.sha256!, seg.summary.try(&.presence))
    rescue ex
      Log.warn(exception: ex) { "failed to store image segment (file=#{seg.file}, error=#{ex.message})" }
      StoredSegment::Unsupported.new("image", seg.summary.try(&.presence))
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
