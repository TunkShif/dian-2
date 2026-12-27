class Migration::Main::V202612272210001 < Marten::Migration
  depends_on :main, "202612271619441_auto"

  def plan
    execute Archive::FtsIndex::CREATE_TABLE_SQL, "DROP TABLE IF EXISTS messages_fts"
    execute Archive::FtsIndex::CREATE_INSERT_TRIGGER_SQL, "DROP TRIGGER IF EXISTS messages_fts_ai"
    execute Archive::FtsIndex::CREATE_DELETE_TRIGGER_SQL, "DROP TRIGGER IF EXISTS messages_fts_ad"
    execute Archive::FtsIndex::CREATE_UPDATE_TRIGGER_SQL, "DROP TRIGGER IF EXISTS messages_fts_au"
    execute Archive::FtsIndex::REBUILD_SQL
  end
end
