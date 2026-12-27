module Archive
  # Manages the SQLite FTS5 trigram virtual table and sync triggers for `messages.plain_text`.
  module FtsIndex
    CREATE_TABLE_SQL = <<-SQL
      CREATE VIRTUAL TABLE IF NOT EXISTS messages_fts USING fts5(
        plain_text,
        content='messages',
        content_rowid='id',
        tokenize='trigram'
      )
      SQL

    CREATE_INSERT_TRIGGER_SQL = <<-SQL
      CREATE TRIGGER IF NOT EXISTS messages_fts_ai AFTER INSERT ON messages BEGIN
        INSERT INTO messages_fts(rowid, plain_text) VALUES (new.id, new.plain_text);
      END
      SQL

    CREATE_DELETE_TRIGGER_SQL = <<-SQL
      CREATE TRIGGER IF NOT EXISTS messages_fts_ad AFTER DELETE ON messages BEGIN
        INSERT INTO messages_fts(messages_fts, rowid, plain_text) VALUES ('delete', old.id, old.plain_text);
      END
      SQL

    CREATE_UPDATE_TRIGGER_SQL = <<-SQL
      CREATE TRIGGER IF NOT EXISTS messages_fts_au AFTER UPDATE OF plain_text ON messages BEGIN
        INSERT INTO messages_fts(messages_fts, rowid, plain_text) VALUES ('delete', old.id, old.plain_text);
        INSERT INTO messages_fts(rowid, plain_text) VALUES (new.id, new.plain_text);
      END
      SQL

    REBUILD_SQL = "INSERT INTO messages_fts(messages_fts) VALUES('rebuild')"

    def self.ensure!(rebuild : Bool = false) : Nil
      Marten::DB::Connection.default.open do |db|
        db.exec(CREATE_TABLE_SQL)
        db.exec(CREATE_INSERT_TRIGGER_SQL)
        db.exec(CREATE_DELETE_TRIGGER_SQL)
        db.exec(CREATE_UPDATE_TRIGGER_SQL)
        db.exec(REBUILD_SQL) if rebuild
      end
    end
  end
end
