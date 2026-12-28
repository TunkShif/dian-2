module Archive
  # Daily background scheduler that delivers exact-match On-This-Day archives
  # at a fixed local time (default: 10:00 UTC+8) to opted-in groups.
  class OnThisDayScheduler
    DEFAULT_HOUR              = 10
    DEFAULT_MINUTE            =  0
    DEFAULT_LIMIT             =  5
    DEFAULT_GRACE_WINDOW      = 30.minutes
    DEFAULT_INTER_GROUP_DELAY = 1.second

    def initialize(
      @service : Service,
      @presenter : Presenter,
      @napcat : NapCat::Client,
      @hour : Int32 = DEFAULT_HOUR,
      @minute : Int32 = DEFAULT_MINUTE,
      @location : Time::Location = Service::ASIA_SHANGHAI,
      @limit : Int32 = DEFAULT_LIMIT,
      @grace_window : Time::Span = DEFAULT_GRACE_WINDOW,
      @inter_group_delay : Time::Span = DEFAULT_INTER_GROUP_DELAY,
    )
      @stop_channel = Channel(Nil).new(1)
      @stopped = Atomic(Bool).new(false)
    end

    def start : self
      spawn(name: "archive-on-this-day-scheduler") do
        run_loop
      end
      Log.info do
        "on-this-day scheduler started (time=#{sprintf("%02d:%02d", @hour, @minute)} #{@location.name}, " \
        "groups=#{GroupSetting.daily_on_this_day_targets.size})"
      end
      self
    end

    def stop : Nil
      return unless @stopped.compare_and_set(false, true).last
      @stop_channel.close unless @stop_channel.closed?
    end

    def next_run_delay(now : Time = Time.utc) : Time::Span
      local_now = now.in(@location)
      scheduled = Time.local(local_now.year, local_now.month, local_now.day, @hour, @minute, 0, location: @location)
      scheduled = scheduled + 1.day if scheduled <= local_now
      scheduled.to_utc - now
    end

    def within_grace_window?(now : Time = Time.utc) : Bool
      local_now = now.in(@location)
      scheduled = Time.local(local_now.year, local_now.month, local_now.day, @hour, @minute, 0, location: @location)
      local_now >= scheduled && local_now < (scheduled + @grace_window)
    end

    # Runs one delivery pass across all opted-in groups for `now`'s local date.
    # Returns the number of groups that received a digest.
    def run_once(now : Time = Time.utc) : Int32
      today_str = now.in(@location).to_s("%Y-%m-%d")
      targets = GroupSetting.daily_on_this_day_targets
      delivered_count = 0

      targets.each_with_index do |setting, idx|
        group_id = setting.group_id
        next unless group_id
        next if setting.last_on_this_day_sent_date == today_str

        delivered = deliver_for_group(setting, group_id, today_str, now)
        if delivered
          delivered_count += 1
          if idx + 1 < targets.size && @inter_group_delay > Time::Span.zero
            break unless wait_or_stop(@inter_group_delay)
          end
        end
      end

      delivered_count
    end

    private def run_loop : Nil
      if within_grace_window?
        safe_run_once
      end

      loop do
        delay = next_run_delay
        break unless wait_or_stop(delay)

        safe_run_once
      end
    end

    private def safe_run_once : Nil
      run_once
    rescue ex
      Log.warn(exception: ex) { "on-this-day scheduled run failed (error=#{ex.class}: #{ex.message})" }
    end

    private def deliver_for_group(
      setting : GroupSetting,
      group_id : String,
      today_str : String,
      now : Time,
    ) : Bool
      result = @service.on_this_day(
        group_id,
        limit: @limit,
        now: now,
        location: @location,
        windows: [0],
      )

      if result.empty?
        mark_sent(setting, today_str)
        Log.debug { "on-this-day digest skipped (no exact match, group_id=#{group_id}, date=#{today_str})" }
        return false
      end

      @presenter.deliver_on_this_day(result, group_id, @napcat)
      mark_sent(setting, today_str)
      Log.info { "on-this-day digest delivered (group_id=#{group_id}, date=#{today_str}, count=#{result.threads.size})" }
      true
    rescue ex
      Log.warn(exception: ex) do
        "on-this-day digest failed for group (group_id=#{group_id}, date=#{today_str}, error=#{ex.class}: #{ex.message})"
      end
      false
    end

    private def mark_sent(setting : GroupSetting, today_str : String) : Nil
      setting.last_on_this_day_sent_date = today_str
      setting.save!
    end

    private def wait_or_stop(span : Time::Span) : Bool
      select
      when @stop_channel.receive?
        false
      when timeout(span)
        !@stopped.get
      end
    end
  end
end
