module Steam
  class GameSchemaCache
    DEFAULT_TTL = 24.hours

    private record Entry, schema : GameSchema, expires_at : Time::Instant

    def initialize(
      @steam : Client = Dian.steam_client,
      @ttl : Time::Span = DEFAULT_TTL,
    )
      @entries = {} of {String, Locale} => Entry
      @mutex = Mutex.new
    end

    def fetch(app_id : String, locale : Locale = :zh) : GameSchema?
      key = {app_id, locale}
      now = Time.instant

      @mutex.synchronize do
        if entry = @entries[key]?
          return entry.schema if entry.expires_at > now
          @entries.delete(key)
        end
      end

      schema = @steam.game_schema(app_id, locale)
      @mutex.synchronize do
        @entries[key] = Entry.new(schema, Time.instant + @ttl)
      end
      schema
    rescue ex : Error
      Log.warn(exception: ex) { "failed to fetch game schema (app_id=#{app_id}, locale=#{locale}, error=#{ex.class}: #{ex.message})" }
      nil
    end

    def clear : Nil
      @mutex.synchronize { @entries.clear }
    end
  end
end
