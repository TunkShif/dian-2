class PlaySession < Marten::Model
  enum EndReason
    Stopped
    Switched
    PollGap
  end

  db_table :steam_play_sessions

  field :id, :big_int, primary_key: true, auto: true
  field :steam_id, :string, max_size: 17, index: true
  field :qq_id, :string, max_size: 13, index: true
  field :app_id, :string, max_size: 32, index: true
  field :game_name, :string, max_size: 255, blank: true, null: true
  field :player_display_name, :string, max_size: 255, blank: true, null: true
  field :started_at, :date_time
  field :ended_at, :date_time
  field :duration_seconds, :int
  field :session_end_reason, :enum, values: EndReason
  with_timestamp_fields

  validate :validate_duration_non_negative

  private def validate_duration_non_negative
    if (duration = duration_seconds) && duration < 0
      errors.add(:duration_seconds, "must be greater than or equal to 0")
    end
  end
end
