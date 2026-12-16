require "../spec_helper"

private def mgmt_event(
  segments : Array(NapCat::Segment),
  *,
  group_id : Int64 = 300_i64,
  user_id : Int64 = 1001_i64,
  role : NapCat::Role = NapCat::Role::Member,
) : NapCat::Event::GroupMessage
  NapCat::Event::GroupMessage.new(
    time: Time.utc,
    self_id: 999999_i64,
    group_id: group_id,
    user_id: user_id,
    message_id: 500_i64,
    raw_message: "",
    segments: segments,
    sender: NapCat::Sender.new(user_id: user_id, nickname: "User#{user_id}", role: role),
  )
end

private def last_reply_text(napcat : FakeNapCatClient) : String
  napcat.sent_messages.last.segments.compact_map do |seg|
    seg.is_a?(NapCat::Segment::Text) ? seg.text : nil
  end.join
end

private class SamplePairedTx < Bot::TransactionalCommand(String, String)
  def category : String
    "group"
  end

  def stage_command_name : String
    "quote:add"
  end

  def commit_command_name : String
    "quote:done"
  end

  def cancel_command_name : String?
    "quote:cancel"
  end

  def stage_description : String?
    "Collect quotes into a thread"
  end

  def scope(ctx : Bot::Context) : String
    ctx.group_id
  end

  def stage(ctx : Bot::Context) : String?
    ctx.raw_args.presence
  end

  def commit(scope, entries, reason, group_id, napcat) : Nil
  end
end

describe "Bot management commands, RBAC, confirmation, and /help" do
  it "enforces role-based authorization and supports super_admins override" do
    napcat = FakeNapCatClient.new
    router = Bot::Router.new([Bot::Commands::Notify.new] of Bot::Command)
    dispatcher = Bot::Dispatcher.new(
      router: router,
      napcat: napcat,
      super_admins: Set{"7777"},
    )

    begin
      I18n.with_locale(:en) do
        # Regular member is denied
        dispatcher.dispatch(mgmt_event(
          [NapCat::Segment::Text.new("/notify")] of NapCat::Segment,
          user_id: 1001_i64,
          role: NapCat::Role::Member,
        )).should be_true
        last_reply_text(napcat).should contain("permission denied")

        # Group admin is allowed
        dispatcher.dispatch(mgmt_event(
          [NapCat::Segment::Text.new("/notify")] of NapCat::Segment,
          user_id: 1002_i64,
          role: NapCat::Role::Admin,
        )).should be_true
        last_reply_text(napcat).should contain("Group notification settings")

        # SuperAdmin bypasses group role even when NapCat reports Member
        dispatcher.dispatch(mgmt_event(
          [NapCat::Segment::Text.new("/notify status on")] of NapCat::Segment,
          user_id: 7777_i64,
          role: NapCat::Role::Member,
        )).should be_true
        last_reply_text(napcat).should contain("updated")
      end
    ensure
      dispatcher.stop
    end
  end

  it "binds and unbinds Steam accounts via two-step preview + /confirm (/y) and /cancel (/n)" do
    steam = FakeSteamClient.new
    steam.add_summary(Steam::PlayerSummary.new(
      steam_id: "76561198000000010",
      name: "Gaben",
      state: Steam::PersonaState::Online,
    ))

    napcat = FakeNapCatClient.new
    router = Bot::Router.new([
      Bot::Commands::Confirm.new,
      Bot::Commands::Cancel.new,
      Bot::Commands::SteamBind.new(steam: steam),
      Bot::Commands::SteamUnbind.new,
      Bot::Commands::SteamList.new,
    ] of Bot::Command)
    dispatcher = Bot::Dispatcher.new(router: router, napcat: napcat)

    begin
      I18n.with_locale(:en) do
        # Stage bind: /steam:bind @20002 76561198000000010
        dispatcher.dispatch(mgmt_event(
          [
            NapCat::Segment::Text.new("/steam:bind "),
            NapCat::Segment::At.new("20002"),
            NapCat::Segment::Text.new(" 76561198000000010"),
          ] of NapCat::Segment,
          user_id: 10002_i64,
          role: NapCat::Role::Admin,
        )).should be_true

        last_reply_text(napcat).should contain("Gaben")
        last_reply_text(napcat).should contain("/confirm")
        SteamPlayer.get(qq_id: "20002").should be_nil

        # Confirm via /y
        dispatcher.dispatch(mgmt_event(
          [NapCat::Segment::Text.new("/y")] of NapCat::Segment,
          user_id: 10002_i64,
          role: NapCat::Role::Admin,
        )).should be_true

        last_reply_text(napcat).should contain("Bound Gaben")
        bound = SteamPlayer.get(qq_id: "20002").should_not be_nil
        bound.steam_id.should eq("76561198000000010")
        bound.display_name.should eq("Gaben")

        # /steam:list shows only bound players who belong to the current group
        SteamPlayer.create!(steam_id: "76561198000000099", qq_id: "99999", display_name: "Outsider")
        napcat.add_member(NapCat::GroupMember.new(group_id: 300_i64, user_id: 20002_i64, nickname: "GabeQQ"))

        dispatcher.dispatch(mgmt_event(
          [NapCat::Segment::Text.new("/steam:list")] of NapCat::Segment,
          user_id: 10001_i64,
          role: NapCat::Role::Member,
        )).should be_true
        list_text = last_reply_text(napcat)
        list_text.should contain("GabeQQ — Gaben")
        list_text.should_not contain("Outsider")

        # Stage unbind and cancel via /n
        dispatcher.dispatch(mgmt_event(
          [
            NapCat::Segment::Text.new("/steam:unbind "),
            NapCat::Segment::At.new("20002"),
          ] of NapCat::Segment,
          user_id: 10002_i64,
          role: NapCat::Role::Admin,
        )).should be_true
        last_reply_text(napcat).should contain("Confirm unbinding")

        dispatcher.dispatch(mgmt_event(
          [NapCat::Segment::Text.new("/n")] of NapCat::Segment,
          user_id: 10002_i64,
          role: NapCat::Role::Admin,
        )).should be_true
        last_reply_text(napcat).should contain("cancelled pending action")
        SteamPlayer.get(qq_id: "20002").should_not be_nil

        # Stage unbind again and confirm via /confirm
        dispatcher.dispatch(mgmt_event(
          [
            NapCat::Segment::Text.new("/steam:unbind "),
            NapCat::Segment::At.new("20002"),
          ] of NapCat::Segment,
          user_id: 10002_i64,
          role: NapCat::Role::Admin,
        )).should be_true
        dispatcher.dispatch(mgmt_event(
          [NapCat::Segment::Text.new("/confirm")] of NapCat::Segment,
          user_id: 10002_i64,
          role: NapCat::Role::Admin,
        )).should be_true

        last_reply_text(napcat).should contain("Unbound Gaben")
        SteamPlayer.get(qq_id: "20002").should be_nil

        # Regular member can self-bind without @mention
        dispatcher.dispatch(mgmt_event(
          [NapCat::Segment::Text.new("/steam:bind 76561198000000010")] of NapCat::Segment,
          user_id: 30003_i64,
          role: NapCat::Role::Member,
        )).should be_true
        last_reply_text(napcat).should contain("Gaben")

        dispatcher.dispatch(mgmt_event(
          [NapCat::Segment::Text.new("/y")] of NapCat::Segment,
          user_id: 30003_i64,
          role: NapCat::Role::Member,
        )).should be_true
        SteamPlayer.get(qq_id: "30003").should_not be_nil

        # Regular member cannot bind another user
        dispatcher.dispatch(mgmt_event(
          [
            NapCat::Segment::Text.new("/steam:bind "),
            NapCat::Segment::At.new("40004"),
            NapCat::Segment::Text.new(" 76561198000000010"),
          ] of NapCat::Segment,
          user_id: 30003_i64,
          role: NapCat::Role::Member,
        )).should be_true
        last_reply_text(napcat).should contain("permission denied")
      end
    ensure
      dispatcher.stop
    end
  end

  it "toggles GroupSetting notification flags via /notify" do
    napcat = FakeNapCatClient.new
    router = Bot::Router.new([Bot::Commands::Notify.new] of Bot::Command)
    dispatcher = Bot::Dispatcher.new(router: router, napcat: napcat)

    begin
      I18n.with_locale(:en) do
        dispatcher.dispatch(mgmt_event(
          [NapCat::Segment::Text.new("/notify status on")] of NapCat::Segment,
          group_id: 555_i64,
          role: NapCat::Role::Admin,
        )).should be_true

        setting = GroupSetting.get(group_id: "555").should_not be_nil
        setting.enabled?.should be_true
        setting.steam_status_enabled?.should be_true
        setting.steam_achievements_enabled?.should be_false

        dispatcher.dispatch(mgmt_event(
          [NapCat::Segment::Text.new("/notify all off")] of NapCat::Segment,
          group_id: 555_i64,
          role: NapCat::Role::Owner,
        )).should be_true

        setting = GroupSetting.get(group_id: "555").should_not be_nil
        setting.enabled?.should be_false
        setting.steam_status_enabled?.should be_false
        setting.steam_achievements_enabled?.should be_false
      end
    ensure
      dispatcher.stop
    end
  end

  it "supports grouped overview, pagination, detail view, topics, paired commands, and keyword search in /help" do
    napcat = FakeNapCatClient.new
    steam = FakeSteamClient.new
    paired = SamplePairedTx.new
    commands = [
      Bot::Commands::Help.new(page_size: 4),
      Bot::Commands::Confirm.new,
      Bot::Commands::Cancel.new,
      Bot::Commands::SteamStatus.new(steam: steam),
      Bot::Commands::SteamBind.new(steam: steam),
      Bot::Commands::SteamUnbind.new,
      Bot::Commands::SteamList.new,
      Bot::Commands::Notify.new,
    ] of Bot::Command
    commands.concat(paired.commands)

    router = Bot::Router.new(commands)
    dispatcher = Bot::Dispatcher.new(router: router, napcat: napcat)

    begin
      I18n.with_locale(:en) do
        # Page 1 overview (grouped + paginated)
        dispatcher.dispatch(mgmt_event([NapCat::Segment::Text.new("/help")] of NapCat::Segment)).should be_true
        page1 = last_reply_text(napcat)
        page1.should contain("🎮 Steam")
        page1.should contain("→ /confirm · /cancel")
        page1.should contain("Page 1/")

        # Page 2 includes paired transactional command (and hides commit/cancel subcommands from flat list)
        dispatcher.dispatch(mgmt_event([NapCat::Segment::Text.new("/help 2")] of NapCat::Segment)).should be_true
        page2 = last_reply_text(napcat)
        page2.should contain("/quote:add → /quote:done · /quote:cancel")
        page2.should_not contain("• /quote:done")
        page2.should contain("Page 2/")

        # Command detail by alias
        dispatcher.dispatch(mgmt_event([NapCat::Segment::Text.new("/help /zgsm")] of NapCat::Segment)).should be_true
        detail = last_reply_text(napcat)
        detail.should contain("📌 /steam:status @user")
        detail.should contain("Aliases: /zgsm")
        detail.should contain("Examples:")

        # Concept topic lookup
        dispatcher.dispatch(mgmt_event([NapCat::Segment::Text.new("/help roles")] of NapCat::Segment)).should be_true
        last_reply_text(napcat).should contain("Role-based permissions")

        dispatcher.dispatch(mgmt_event([NapCat::Segment::Text.new("/help confirm")] of NapCat::Segment)).should be_true
        # Exact command lookup matches /confirm; topic lookup works via "tx" or "确认"
        last_reply_text(napcat).should contain("/confirm")

        dispatcher.dispatch(mgmt_event([NapCat::Segment::Text.new("/help tx")] of NapCat::Segment)).should be_true
        last_reply_text(napcat).should contain("Confirmations & transactional commands")

        # Keyword search
        dispatcher.dispatch(mgmt_event([NapCat::Segment::Text.new("/help notifications")] of NapCat::Segment)).should be_true
        search = last_reply_text(napcat)
        search.should contain("Search \"notifications\"")
        search.should contain("/notify")
      end
    ensure
      paired.stop
      dispatcher.stop
    end
  end
end
