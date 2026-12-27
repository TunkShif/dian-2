require "./archive_thread"
require "./stored_segment"

class ArchiveMessage < Marten::Model
  db_table :messages

  field :id, :big_int, primary_key: true, auto: true
  field :thread, :many_to_one, to: ArchiveThread, related: :messages, on_delete: :cascade
  field :position, :int
  field :raw_message_id, :string, max_size: 64, blank: true, null: true, index: true
  field :sender_id, :string, max_size: 32, blank: true, null: true, index: true
  field :sender_name, :string, max_size: 255, blank: true, null: true
  field :sent_at, :date_time, blank: true, null: true, index: true
  field :segments, :json, serializable: StoredSegmentList, default: StoredSegmentList.new
  field :plain_text, :text, blank: true, null: true
  with_timestamp_fields

  db_unique_constraint :unique_thread_message_position, [:thread, :position]

  validate :validate_position_non_negative

  private def validate_position_non_negative
    if (pos = position) && pos < 0
      errors.add(:position, "must be greater than or equal to 0")
    end
  end
end
