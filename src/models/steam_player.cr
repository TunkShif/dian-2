class SteamPlayer < Marten::Model
  STEAM_ID_FORMAT = /\A7656\d{13}\z/
  QQ_ID_FORMAT    = /\A\d{5,13}\z/

  db_table :steam_players

  field :id, :big_int, primary_key: true, auto: true
  field :steam_id, :string, max_size: 17, unique: true
  field :qq_id, :string, max_size: 13, unique: true
  field :display_name, :string, max_size: 100, blank: true, null: true
  with_timestamp_fields

  validate :validate_steam_id_format
  validate :validate_qq_id_format

  private def validate_steam_id_format
    if (id = steam_id) && !id.matches?(STEAM_ID_FORMAT)
      errors.add(:steam_id, "must be a valid 17-digit Steam64 ID")
    end
  end

  private def validate_qq_id_format
    if (id = qq_id) && !id.matches?(QQ_ID_FORMAT)
      errors.add(:qq_id, "must be a valid 5-13 digit QQ ID")
    end
  end
end
