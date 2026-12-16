require "./role"

module Bot
  Log = ::Log.for("dian.bot")

  struct Request
    getter group_id : String
    getter sender_id : String
    getter sender_role : Role
    getter message_id : String
    getter timestamp : Time
    getter name : String
    getter raw_args : String
    getter extra_segments : Array(NapCat::Segment)
    getter? mentions_bot : Bool
    getter reply_to_id : String?
    getter event : NapCat::Event::GroupMessage

    def initialize(
      @group_id : String,
      @sender_id : String,
      @message_id : String,
      @timestamp : Time,
      @name : String,
      @raw_args : String,
      @extra_segments : Array(NapCat::Segment),
      @mentions_bot : Bool,
      @reply_to_id : String?,
      @event : NapCat::Event::GroupMessage,
      @sender_role : Role = Role::Member,
    )
    end
  end
end
