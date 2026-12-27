require "./request"
require "./role"
require "./throttle"

module Bot
  abstract class Command
    macro command(name, aliases = nil)
      def name : String
        {{ name }}
      end

      {% if aliases %}
        def aliases : Array(String)
          {{ aliases }} of String
        end
      {% end %}
    end

    macro category(name)
      def category : String
        {{ name }}
      end
    end

    macro require_role(role)
      def required_role : Bot::Role
        {% if role.is_a?(SymbolLiteral) %}
          Bot::Role.parse({{ role.id.stringify }})
        {% else %}
          {{ role }}
        {% end %}
      end
    end

    macro usage(value)
      def usage : String
        {{ value }}
      end
    end

    macro description(value)
      def description : String?
        {{ value }}
      end
    end

    macro details(value)
      def details : String?
        {{ value }}
      end
    end

    macro examples(value)
      def examples : Array(String)
        val = {{ value }}
        val.is_a?(String) ? val.lines.map(&.strip).reject(&.empty?) : val
      end
    end

    macro mention_required(flag = true)
      def mention_required? : Bool
        {{ flag }}
      end
    end

    macro reply_required(flag = true)
      def reply_required? : Bool
        {{ flag }}
      end
    end

    macro confirmable(flag = true)
      def confirmable? : Bool
        {{ flag }}
      end
    end

    macro hidden_in_help(flag = true)
      def hidden_in_help? : Bool
        {{ flag }}
      end
    end

    macro throttle(window, reply = nil)
      def throttle_policy : Bot::Throttle::Policy?
        Bot::Throttle::Policy.new({{ window }}, {{ reply }})
      end
    end

    abstract def name : String
    abstract def call(ctx : Context) : Nil

    def category : String
      "general"
    end

    def required_role : Role
      Role::Member
    end

    def aliases : Array(String)
      [] of String
    end

    def usage : String
      "/#{name}"
    end

    def description : String?
      nil
    end

    def details : String?
      nil
    end

    def examples : Array(String)
      [] of String
    end

    def mention_required? : Bool
      false
    end

    def reply_required? : Bool
      false
    end

    def confirmable? : Bool
      false
    end

    def paired_commands : Array(String)
      [] of String
    end

    def hidden_in_help? : Bool
      false
    end

    def throttle_policy : Throttle::Policy?
      nil
    end

    def throttle_key(request : Request) : String
      "#{request.group_id}:#{request.sender_id}:#{name}:#{request.raw_args}"
    end
  end
end
