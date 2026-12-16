require "json"
require "./segments"

module NapCat
  # :nodoc:
  module OptionalEpochConverter
    def self.from_json(pull : JSON::PullParser) : Time?
      case pull.kind
      when .null?
        pull.read_null
        nil
      when .int?
        seconds = pull.read_int
        seconds > 0 ? Time.unix(seconds) : nil
      else
        pull.skip
        nil
      end
    end

    def self.to_json(value : Time?, json : JSON::Builder) : Nil
      value ? json.number(value.to_unix) : json.null
    end
  end

  enum Role
    Owner
    Admin
    Member
  end

  # :nodoc:
  module RoleConverter
    def self.from_json(pull : JSON::PullParser) : Role
      case pull.kind
      when .string?
        Role.parse?(pull.read_string) || Role::Member
      when .null?
        pull.read_null
        Role::Member
      else
        pull.skip
        Role::Member
      end
    end

    def self.to_json(value : Role, json : JSON::Builder) : Nil
      json.string(value.to_s.downcase)
    end
  end

  struct Group
    include JSON::Serializable

    getter group_id : Int64
    getter group_name : String = ""
    getter group_remark : String?
    getter member_count : Int32 = 0
    getter max_member_count : Int32?

    def initialize(
      @group_id : Int64,
      @group_name : String = "",
      @group_remark : String? = nil,
      @member_count : Int32 = 0,
      @max_member_count : Int32? = nil,
    )
    end
  end

  struct GroupMember
    include JSON::Serializable

    getter group_id : Int64
    getter user_id : Int64
    getter nickname : String = ""
    getter card : String?
    getter title : String?

    @[JSON::Field(converter: NapCat::RoleConverter)]
    getter role : Role = Role::Member

    @[JSON::Field(key: "is_robot")]
    getter? robot : Bool = false

    @[JSON::Field(converter: NapCat::OptionalEpochConverter)]
    getter join_time : Time?

    @[JSON::Field(converter: NapCat::OptionalEpochConverter)]
    getter last_sent_time : Time?

    def initialize(
      @group_id : Int64,
      @user_id : Int64,
      @nickname : String = "",
      @card : String? = nil,
      @title : String? = nil,
      @role : Role = Role::Member,
      @robot : Bool = false,
      @join_time : Time? = nil,
      @last_sent_time : Time? = nil,
    )
    end

    def admin? : Bool
      @role.owner? || @role.admin?
    end

    def display_name : String
      @card.try(&.strip.presence) || @nickname.strip.presence || @user_id.to_s
    end
  end

  struct Sender
    include JSON::Serializable

    getter user_id : Int64
    getter nickname : String = ""
    getter card : String?
    getter sex : String?
    getter age : Int32?
    getter level : String?

    @[JSON::Field(converter: NapCat::RoleConverter)]
    getter role : Role = Role::Member

    def initialize(
      @user_id : Int64,
      @nickname : String = "",
      @card : String? = nil,
      @sex : String? = nil,
      @age : Int32? = nil,
      @level : String? = nil,
      @role : Role = Role::Member,
    )
    end

    def display_name : String
      @card.try(&.strip.presence) || @nickname.strip.presence || @user_id.to_s
    end
  end

  struct Message
    include JSON::Serializable

    getter message_id : Int64
    getter self_id : Int64?
    getter user_id : Int64?
    getter group_id : Int64?
    getter message_type : String?
    getter sub_type : String?
    getter raw_message : String = ""

    @[JSON::Field(key: "message")]
    getter segments : Array(Segment) = [] of Segment

    getter sender : Sender?

    @[JSON::Field(converter: NapCat::OptionalEpochConverter)]
    getter time : Time?

    def initialize(
      @message_id : Int64,
      @self_id : Int64? = nil,
      @user_id : Int64? = nil,
      @group_id : Int64? = nil,
      @message_type : String? = nil,
      @sub_type : String? = nil,
      @raw_message : String = "",
      @segments : Array(Segment) = [] of Segment,
      @sender : Sender? = nil,
      @time : Time? = nil,
    )
    end
  end
end
