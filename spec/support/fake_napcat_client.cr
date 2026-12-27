require "json"

class FakeNapCatClient
  include NapCat::Client

  record SentMessage,
    message_type : Symbol,
    target_id : String,
    segments : Array(NapCat::Segment),
    message_id : Int64

  getter sent_messages = [] of SentMessage
  getter groups = {} of String => NapCat::Group
  getter members = {} of {String, String} => NapCat::GroupMember
  getter messages = {} of String => NapCat::Message
  getter forward_messages = {} of String => Array(NapCat::Message)
  getter records = {} of String => Bytes

  @next_message_id : Int64 = 1000_i64

  def add_group(group : NapCat::Group) : self
    @groups[group.group_id.to_s] = group
    self
  end

  def load_groups_fixture(relative_path : String) : self
    raw = JSON.parse(SpecFixtures.read(relative_path))
    raw["data"].as_a.each do |node|
      add_group(NapCat::Group.from_json(node.to_json))
    end
    self
  end

  def add_member(member : NapCat::GroupMember) : self
    @members[{member.group_id.to_s, member.user_id.to_s}] = member
    self
  end

  def load_member_fixture(relative_path : String) : self
    raw = JSON.parse(SpecFixtures.read(relative_path))
    add_member(NapCat::GroupMember.from_json(raw["data"].to_json))
  end

  def add_message(message : NapCat::Message) : self
    @messages[message.message_id.to_s] = message
    self
  end

  def add_forward_messages(forward_id : String, messages : Array(NapCat::Message)) : self
    @forward_messages[forward_id] = messages
    self
  end

  def add_record(file : String, bytes : Bytes) : self
    @records[file] = bytes
    self
  end

  def send_group_msg(group_id : Int64 | String, message : Array(NapCat::Segment)) : Int64
    record_sent(:group, group_id.to_s, message)
  end

  def send_group_forward_msg(group_id : Int64 | String, messages : Array(NapCat::Segment::Node)) : Int64
    segments = messages.map(&.as(NapCat::Segment))
    record_sent(:group_forward, group_id.to_s, segments)
  end

  def send_private_msg(user_id : Int64 | String, message : Array(NapCat::Segment)) : Int64
    record_sent(:private, user_id.to_s, message)
  end

  def group_info(group_id : Int64 | String) : NapCat::Group
    @groups.fetch(group_id.to_s) do
      raise NapCat::APIError.new("get_group_info", 1200, "Group #{group_id} not found")
    end
  end

  def group_list : Array(NapCat::Group)
    @groups.values
  end

  def group_member_info(
    group_id : Int64 | String,
    user_id : Int64 | String,
    *,
    no_cache : Bool = false,
  ) : NapCat::GroupMember?
    @members[{group_id.to_s, user_id.to_s}]?
  end

  def group_member_list(group_id : Int64 | String, *, no_cache : Bool = false) : Array(NapCat::GroupMember)
    gid = group_id.to_s
    @members.compact_map { |(g, _), member| member if g == gid }
  end

  def get_msg(message_id : Int64 | String) : NapCat::Message
    @messages.fetch(message_id.to_s) do
      raise NapCat::APIError.new("get_msg", 1200, "Message #{message_id} not found")
    end
  end

  def get_forward_msg(message_id : String) : Array(NapCat::Message)
    @forward_messages.fetch(message_id) do
      raise NapCat::APIError.new("get_forward_msg", 200, "Forward #{message_id} not found")
    end
  end

  def get_record(file : String, out_format : String = "mp3") : Bytes?
    @records[file]?
  end

  private def record_sent(type : Symbol, target_id : String, segments : Array(NapCat::Segment)) : Int64
    @next_message_id += 1
    @sent_messages << SentMessage.new(type, target_id, segments, @next_message_id)
    @next_message_id
  end
end
