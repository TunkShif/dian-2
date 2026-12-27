class MediaAsset < Marten::Model
  enum Kind
    Image
    Audio
  end

  db_table :media_assets

  field :id, :big_int, primary_key: true, auto: true
  field :sha256, :string, max_size: 64, unique: true
  field :source_fingerprint, :string, max_size: 64, blank: true, null: true, index: true
  field :kind, :enum, values: Kind, default: Kind::Image
  field :s3_key, :string, max_size: 255, unique: true
  field :content_type, :string, max_size: 128
  field :byte_size, :big_int
  field :width, :int, blank: true, null: true
  field :height, :int, blank: true, null: true
  field :duration_ms, :int, blank: true, null: true
  field :original_url, :text, blank: true, null: true
  with_timestamp_fields

  validate :validate_byte_size_non_negative

  private def validate_byte_size_non_negative
    if (size = byte_size) && size < 0
      errors.add(:byte_size, "must be greater than or equal to 0")
    end
  end
end
