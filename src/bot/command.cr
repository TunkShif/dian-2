require "./request"
require "./throttle"

module Bot
  abstract class Command
    macro command(name, aliases = nil)
      def name : String
        {{name}}
      end

      {% if aliases %}
        def aliases : Array(String)
          {{aliases}} of String
        end
      {% end %}
    end

    macro usage(text)
      def usage : String
        {{text}}
      end
    end

    macro usage_key(key)
      def usage : String
        I18n.t({{key}})
      end
    end

    macro description_key(key)
      def description : String?
        I18n.t({{key}})
      end
    end

    macro mention_required(flag = true)
      def mention_required? : Bool
        {{flag}}
      end
    end

    macro reply_required(flag = true)
      def reply_required? : Bool
        {{flag}}
      end
    end

    macro throttle(window, reply = nil)
      def throttle_policy : Bot::Throttle::Policy?
        Bot::Throttle::Policy.new({{window}}, {{reply}})
      end
    end

    abstract def name : String
    abstract def call(ctx : Context) : Nil

    def aliases : Array(String)
      [] of String
    end

    def usage : String
      "/#{name}"
    end

    def description : String?
      nil
    end

    def mention_required? : Bool
      false
    end

    def reply_required? : Bool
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
