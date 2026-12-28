class Migration::Main::V202612290028001 < Marten::Migration
  depends_on :main, "202612282356001_create_group_cluster_members"

  def plan
    add_column :group_settings, :daily_on_this_day_enabled, :bool, default: false
    add_column :group_settings, :last_on_this_day_sent_date, :string, max_size: 10, null: true
  end
end
