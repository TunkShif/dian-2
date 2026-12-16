module Bot
  enum Role
    Member     = 0
    Admin      = 1
    Owner      = 2
    SuperAdmin = 3

    def self.from_napcat(
      role : NapCat::Role?,
      sender_id : String,
      super_admins : Set(String) = Set(String).new,
    ) : Role
      return SuperAdmin if super_admins.includes?(sender_id)

      case role
      when .try(&.owner?) then Owner
      when .try(&.admin?) then Admin
      else                     Member
      end
    end

    def label : String
      key = case self
            when Member     then "member"
            when Admin      then "admin"
            when Owner      then "owner"
            when SuperAdmin then "super_admin"
            else                 "member"
            end
      I18n.t("bot.roles.#{key}")
    end

    def badge : String?
      return nil if member?

      key = case self
            when Admin      then "admin"
            when Owner      then "owner"
            when SuperAdmin then "super_admin"
            else                 return nil
            end
      I18n.t("bot.role_badges.#{key}")
    end
  end
end
