class ArchiveThread < Marten::Model
  enum Kind
    Archive
    Forwarded
    Quoted
  end

  db_table :threads

  field :id, :big_int, primary_key: true, auto: true
  field :group_id, :string, max_size: 32, index: true
  field :creator_id, :string, max_size: 32, blank: true, null: true
  field :kind, :enum, values: Kind, default: Kind::Archive, index: true
  field :archived_at, :date_time, index: true
  with_timestamp_fields
end
