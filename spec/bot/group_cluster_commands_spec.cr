require "../spec_helper"

private def group_cmd(
  text : String,
  group_id : Int64 = 100_i64,
  user_id : Int64 = 999_i64,
  role : NapCat::Role = NapCat::Role::Owner,
) : NapCat::Event::GroupMessage
  NapCat::Event::GroupMessage.new(
    time: Time.utc,
    self_id: 888888_i64,
    group_id: group_id,
    user_id: user_id,
    message_id: 1_i64,
    raw_message: text,
    sender: NapCat::Sender.new(user_id: user_id, nickname: "Admin", role: role),
    segments: [NapCat::Segment::Text.new(text)] of NapCat::Segment,
  )
end

describe "Group cluster commands and shared archive pool" do
  it "restricts /group:link, /group:unlink, and /group:cluster to SuperAdmin" do
    napcat = FakeNapCatClient.new
    router = Bot::Router.new([
      Bot::Commands::GroupLink.new,
      Bot::Commands::GroupUnlink.new,
      Bot::Commands::GroupCluster.new,
    ] of Bot::Command)
    dispatcher = Bot::Dispatcher.new(
      router: router,
      napcat: napcat,
      super_admins: Set{"999"},
    )

    I18n.with_locale(:zh) do
      # Group owner (not super admin) is denied
      dispatcher.dispatch(group_cmd("/group:link hsy 100 200", user_id: 100_i64, role: NapCat::Role::Owner)).should be_true
      napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text.should contain("权限不足")
      GroupClusterMember.all.count.should eq(0)

      # Super admin succeeds
      dispatcher.dispatch(group_cmd("/group:link hsy 100 200 300", user_id: 999_i64)).should be_true
      napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text.should contain("新增 3 个")
      GroupClusterMember.group_ids_in_cluster("hsy").should eq(["100", "200", "300"])

      # Inspect cluster from member group
      dispatcher.dispatch(group_cmd("/group:cluster", group_id: 100_i64, user_id: 999_i64)).should be_true
      detail = napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text
      detail.should contain("小团体「hsy」")
      detail.should contain("100 [当前群]")
      detail.should contain("200")
      detail.should contain("300")

      # Unlink one group
      dispatcher.dispatch(group_cmd("/group:unlink 300", group_id: 100_i64, user_id: 999_i64)).should be_true
      GroupClusterMember.group_ids_in_cluster("hsy").should eq(["100", "200"])
    end
  end

  it "shares random, pic, voice, today, search, and quiz pools across linked groups while isolating others" do
    napcat = FakeNapCatClient.new
    service = Archive::Service.new(napcat: napcat)

    # Dead historical group 200 (2024) + current group 100 (2026) + unrelated group 999
    t_old = ArchiveThread.create!(group_id: "200", creator_id: "1", archived_at: Time.utc(2024, 10, 1, 4, 0, 0))
    ArchiveMessage.create!(
      thread: t_old,
      position: 0,
      sender_id: "10",
      sender_name: "Alice",
      segments: StoredSegmentList.new([
        StoredSegment::Text.new("坏手艺初代经典黑历史"),
        StoredSegment::Image.new("imgsha", "[图]"),
      ] of StoredSegment),
      plain_text: "坏手艺初代经典黑历史",
    )

    t_voice = ArchiveThread.create!(group_id: "200", creator_id: "1", archived_at: Time.utc(2025, 5, 1, 4, 0, 0))
    ArchiveMessage.create!(
      thread: t_voice,
      position: 0,
      sender_id: "20",
      sender_name: "Bob",
      segments: StoredSegmentList.new([StoredSegment::Audio.new("audsha", nil)] of StoredSegment),
    )

    t_new = ArchiveThread.create!(group_id: "100", creator_id: "1", archived_at: Time.utc(2026, 8, 1, 4, 0, 0))
    ArchiveMessage.create!(
      thread: t_new,
      position: 0,
      sender_id: "20",
      sender_name: "Bob",
      segments: StoredSegmentList.new([StoredSegment::Text.new("二零二六年的新发言")] of StoredSegment),
      plain_text: "二零二六年的新发言",
    )

    t_other = ArchiveThread.create!(group_id: "999", creator_id: "1", archived_at: Time.utc(2024, 10, 1, 4, 0, 0))
    ArchiveMessage.create!(
      thread: t_other,
      position: 0,
      sender_id: "30",
      sender_name: "Charlie",
      segments: StoredSegmentList.new([StoredSegment::Text.new("别群的坏手艺初代机密")] of StoredSegment),
      plain_text: "别群的坏手艺初代机密",
    )

    # Before linking, group 100 cannot see group 200's archives
    service.search_threads("100", "坏手艺").empty?.should be_true
    service.random_threads("100", 5, only_with_images: true).empty?.should be_true
    service.random_thread("100", segment_type: "audio").should be_nil
    service.on_this_day("100", month: 10, day: 1, now: Time.utc(2026, 10, 1, 4, 0, 0)).empty?.should be_true

    # Link 100 and 200 into the same cluster
    GroupClusterMember.link_groups("huaishouyi", ["100", "200"])

    # Now group 100 sees both 100 and 200, but NEVER 999
    random_ids = service.random_threads("100", 10).map(&.id!.to_i64)
    random_ids.should contain(t_old.id!.to_i64)
    random_ids.should contain(t_new.id!.to_i64)
    random_ids.should_not contain(t_other.id!.to_i64)

    pic_ids = service.random_threads("100", 5, only_with_images: true).map(&.id!.to_i64)
    pic_ids.should eq([t_old.id!.to_i64])

    voice = service.random_thread("100", segment_type: "audio")
    voice.try(&.id).should eq(t_voice.id)

    otd = service.on_this_day("100", month: 10, day: 1, now: Time.utc(2026, 10, 1, 4, 0, 0))
    otd.threads.map(&.id).should eq([t_old.id])

    search = service.search_threads("100", "坏手艺")
    search.total_count.should eq(1)
    search.threads.map(&.id).should eq([t_old.id])

    # Quiz now sees both Alice (group 200) and Bob (group 100/200), but not Charlie (group 999)
    quiz = service.random_quiz_question("100")
    quiz.should_not be_nil
    quiz.not_nil!.choices.map(&.sender_name).sort.should eq(["Alice", "Bob"])

    # Unlinking restores strict single-group isolation
    GroupClusterMember.unlink_groups(["100"])
    service.search_threads("100", "坏手艺").empty?.should be_true
  end
end
