require "./request"

module Bot
  module Parser
    # Recognized message shape:
    #   [optional Reply] [optional @bot (skipping NapCat auto-@replied-user)] [Text starting with "/"] [extra segments...]
    def self.parse(
      event : NapCat::Event::GroupMessage,
      super_admins : Set(String) = Set(String).new,
    ) : Request?
      segments = event.segments
      return nil if segments.empty?

      idx = 0
      reply_to_id : String? = nil

      if (first = segments[idx]?) && first.is_a?(NapCat::Segment::Reply)
        reply_to_id = first.id
        idx += 1
      end

      mentions_bot = false
      bot_id = event.self_id.to_s

      while (seg = segments[idx]?) && seg.is_a?(NapCat::Segment::At)
        if seg.qq == bot_id
          mentions_bot = true
          idx += 1
          break
        elsif reply_to_id
          # NapCat auto-inserts an @-mention of the replied-to user; skip it.
          idx += 1
        else
          return nil
        end
      end

      cmd_seg = segments[idx]?
      return nil unless cmd_seg.is_a?(NapCat::Segment::Text)

      trimmed = cmd_seg.text.lstrip
      return nil unless trimmed.starts_with?("/")

      body = trimmed[1..].lstrip
      return nil if body.empty?

      parts = body.split(/\s+/, 2)
      name = parts[0]
      raw_args = parts[1]?.try(&.strip) || ""
      extra_segments = (idx + 1) < segments.size ? segments[(idx + 1)..] : [] of NapCat::Segment
      sender_id = event.user_id.to_s

      Request.new(
        group_id: event.group_id.to_s,
        sender_id: sender_id,
        sender_role: Role.from_napcat(event.sender.try(&.role), sender_id, super_admins),
        message_id: event.message_id.to_s,
        timestamp: event.time,
        name: name,
        raw_args: raw_args,
        extra_segments: extra_segments,
        mentions_bot: mentions_bot,
        reply_to_id: reply_to_id,
        event: event,
      )
    end
  end
end
