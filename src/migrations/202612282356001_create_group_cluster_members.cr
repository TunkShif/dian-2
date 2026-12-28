class Migration::Main::V202612282356001 < Marten::Migration
  depends_on :main, "202612272210001_add_messages_fts"

  def plan
    create_table :group_cluster_members do
      column :id, :big_int, primary_key: true, auto: true
      column :cluster, :string, max_size: 64, index: true
      column :group_id, :string, max_size: 32, unique: true
      column :created_at, :date_time
      column :updated_at, :date_time
    end
  end
end
