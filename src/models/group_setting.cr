class GroupSetting < Marten::Model
  db_table :group_settings

  field :id, :big_int, primary_key: true, auto: true
  field :group_id, :string, max_size: 32, unique: true
  field :enabled, :bool, default: false
  field :steam_status_enabled, :bool, default: false
  field :steam_achievements_enabled, :bool, default: false
  field :daily_steam_summary_enabled, :bool, default: false
  field :daily_on_this_day_enabled, :bool, default: false
  field :last_on_this_day_sent_date, :string, max_size: 10, blank: true, null: true
  with_timestamp_fields

  def self.steam_status_target_ids : Array(String)
    filter(enabled: true, steam_status_enabled: true)
      .pluck(:group_id)
      .map(&.first.as(String))
  end

  def self.steam_achievements_target_ids : Array(String)
    filter(enabled: true, steam_achievements_enabled: true)
      .pluck(:group_id)
      .map(&.first.as(String))
  end

  def self.daily_on_this_day_targets : Array(GroupSetting)
    filter(enabled: true, daily_on_this_day_enabled: true).to_a
  end
end
