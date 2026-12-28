require "../../spec_helper"

describe Archive::OnThisDayScheduler do
  it "computes next UTC+8 10:00 delay and 30-minute startup grace window accurately" do
    napcat = FakeNapCatClient.new
    scheduler = Archive::OnThisDayScheduler.new(
      service: Archive::Service.new(napcat: napcat),
      presenter: Archive::Presenter.new(s3: FakeS3Client.new),
      napcat: napcat,
      hour: 10,
      minute: 0,
    )

    # 09:30+08:00 (01:30Z) -> 30 minutes until 10:00, outside grace window
    before = Time.utc(2026, 12, 29, 1, 30, 0)
    scheduler.next_run_delay(before).should eq(30.minutes)
    scheduler.within_grace_window?(before).should be_false

    # 10:15+08:00 (02:15Z) -> inside 30m grace window; next scheduled run is tomorrow 10:00 (23h45m)
    during = Time.utc(2026, 12, 29, 2, 15, 0)
    scheduler.within_grace_window?(during).should be_true
    scheduler.next_run_delay(during).should eq(23.hours + 45.minutes)

    # 10:31+08:00 (02:31Z) -> past grace window
    after = Time.utc(2026, 12, 29, 2, 31, 0)
    scheduler.within_grace_window?(after).should be_false
  end

  it "delivers exact-match digests to opted-in groups, stays silent on misses, and prevents duplicate sends" do
    napcat = FakeNapCatClient.new
    service = Archive::Service.new(napcat: napcat)
    presenter = Archive::Presenter.new(s3: FakeS3Client.new)
    scheduler = Archive::OnThisDayScheduler.new(
      service: service,
      presenter: presenter,
      napcat: napcat,
      inter_group_delay: Time::Span.zero,
    )

    # Group 100: opted-in, has exact past-year match on 12-29
    GroupSetting.create!(group_id: "100", enabled: true, daily_on_this_day_enabled: true)
    t100 = ArchiveThread.create!(group_id: "100", creator_id: "1", archived_at: Time.utc(2024, 12, 29, 2, 0, 0))
    ArchiveMessage.create!(
      thread: t100,
      position: 0,
      sender_id: "10",
      sender_name: "Alice",
      segments: StoredSegmentList.new([StoredSegment::Text.new("两年前的今天")] of StoredSegment),
      plain_text: "两年前的今天",
    )

    # Group 200: opted-in, only has a +-2d nearby match (must stay silent in auto digest)
    GroupSetting.create!(group_id: "200", enabled: true, daily_on_this_day_enabled: true)
    t200 = ArchiveThread.create!(group_id: "200", creator_id: "1", archived_at: Time.utc(2024, 12, 27, 2, 0, 0))
    ArchiveMessage.create!(
      thread: t200,
      position: 0,
      sender_id: "20",
      sender_name: "Bob",
      segments: StoredSegmentList.new([StoredSegment::Text.new("两天前的话")] of StoredSegment),
      plain_text: "两天前的话",
    )

    # Group 300: disabled -> must not receive anything
    GroupSetting.create!(group_id: "300", enabled: true, daily_on_this_day_enabled: false)
    t300 = ArchiveThread.create!(group_id: "300", creator_id: "1", archived_at: Time.utc(2024, 12, 29, 2, 0, 0))
    ArchiveMessage.create!(
      thread: t300,
      position: 0,
      sender_id: "30",
      sender_name: "Charlie",
      segments: StoredSegmentList.new([StoredSegment::Text.new("未开启群的话")] of StoredSegment),
      plain_text: "未开启群的话",
    )

    now = Time.utc(2026, 12, 29, 2, 0, 0) # 2026-12-29 10:00+08:00
    I18n.with_locale(:zh) do
      delivered = scheduler.run_once(now)
      delivered.should eq(1)
      napcat.sent_messages.size.should eq(1)
      napcat.sent_messages.first.target_id.should eq("100")
      combined = napcat.sent_messages.first.segments.map(&.as(NapCat::Segment::Text).text).join
      combined.should contain("两年前的今天")

      # Persisted sent date prevents duplicate send if container restarts on the same day
      GroupSetting.get!(group_id: "100").last_on_this_day_sent_date.should eq("2026-12-29")
      GroupSetting.get!(group_id: "200").last_on_this_day_sent_date.should eq("2026-12-29")
      scheduler.run_once(now + 5.minutes).should eq(0)
      napcat.sent_messages.size.should eq(1)
    end
  end
end
