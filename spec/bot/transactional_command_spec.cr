require "../spec_helper"

private class RecordingTransaction < Bot::TransactionalCommand(Tuple(String, String), String)
  record CommitCall,
    scope : Tuple(String, String),
    entries : Array(String),
    reason : Bot::CommitReason,
    group_id : String

  getter commits = [] of CommitCall
  getter committed_signal = Channel(Nil).new(4)

  def stage_command_name : String
    "note:add"
  end

  def stage_aliases : Array(String)
    ["na"]
  end

  def stage_description : String?
    "Stage a note entry"
  end

  def commit_command_name : String
    "note:done"
  end

  def commit_aliases : Array(String)
    ["nd"]
  end

  def commit_description : String?
    "Commit staged notes"
  end

  def cancel_command_name : String?
    "note:cancel"
  end

  def cancel_aliases : Array(String)
    ["nc"]
  end

  def cancel_description : String?
    "Discard staged notes"
  end

  def scope(ctx : Bot::Context) : Tuple(String, String)
    {ctx.group_id, ctx.sender_id}
  end

  def stage(ctx : Bot::Context) : String?
    if ctx.raw_args.empty?
      ctx.reply_usage("text required")
      return nil
    end
    ctx.raw_args
  end

  def commit(
    scope : Tuple(String, String),
    entries : Array(String),
    reason : Bot::CommitReason,
    group_id : String,
    napcat : NapCat::Client,
  ) : Nil
    @commits << CommitCall.new(scope, entries, reason, group_id)
    napcat.send_group_msg(group_id, "Saved #{entries.size}: #{entries.join(",")}")
    select
    when @committed_signal.send(nil)
    else
    end
  end
end

private def group_msg(text : String, group_id : Int64 = 100_i64, user_id : Int64 = 10_i64) : NapCat::Event::GroupMessage
  NapCat::Event::GroupMessage.new(
    time: Time.utc,
    self_id: 999999_i64,
    group_id: group_id,
    user_id: user_id,
    message_id: 1_i64,
    raw_message: text,
    segments: [NapCat::Segment::Text.new(text)] of NapCat::Segment,
  )
end

describe Bot::TransactionalCommand do
  it "stages entries in order and commits them on manual commit" do
    tx = RecordingTransaction.new(timeout: 5.seconds)
    napcat = FakeNapCatClient.new
    router = Bot::Router.new(tx.commands)
    dispatcher = Bot::Dispatcher.new(router: router, napcat: napcat)

    begin
      router.commands.map(&.name).should eq(["note:add", "note:done", "note:cancel"])
      router.commands.map(&.description).should eq(["Stage a note entry", "Commit staged notes", "Discard staged notes"])

      dispatcher.dispatch(group_msg("/note:add first")).should be_true
      dispatcher.dispatch(group_msg("/na second")).should be_true
      tx.commits.should be_empty

      dispatcher.dispatch(group_msg("/nd")).should be_true
      tx.commits.size.should eq(1)
      tx.commits.first.entries.should eq(["first", "second"])
      tx.commits.first.reason.should eq(Bot::CommitReason::Manual)
      napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text.should eq("Saved 2: first,second")

      # Second commit with nothing pending replies with localized message
      I18n.with_locale(:en) do
        dispatcher.dispatch(group_msg("/note:done")).should be_true
      end
      napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text.should eq("nothing to commit")
    ensure
      tx.stop
    end
  end

  it "auto-commits after sliding inactivity timeout" do
    tx = RecordingTransaction.new(timeout: 60.milliseconds)
    napcat = FakeNapCatClient.new
    router = Bot::Router.new(tx.commands)
    dispatcher = Bot::Dispatcher.new(router: router, napcat: napcat)

    begin
      dispatcher.dispatch(group_msg("/note:add alpha"))
      sleep 30.milliseconds
      dispatcher.dispatch(group_msg("/note:add beta"))

      select
      when tx.committed_signal.receive
      when timeout(1.second)
        fail("Timed out waiting for transaction auto-commit")
      end

      tx.commits.size.should eq(1)
      tx.commits.first.entries.should eq(["alpha", "beta"])
      tx.commits.first.reason.should eq(Bot::CommitReason::Timeout)
    ensure
      tx.stop
    end
  end

  it "cancels and discards staged entries without committing" do
    tx = RecordingTransaction.new(timeout: 80.milliseconds)
    napcat = FakeNapCatClient.new
    router = Bot::Router.new(tx.commands)
    dispatcher = Bot::Dispatcher.new(router: router, napcat: napcat)

    begin
      dispatcher.dispatch(group_msg("/note:add one")).should be_true
      dispatcher.dispatch(group_msg("/note:add two")).should be_true

      I18n.with_locale(:en) do
        dispatcher.dispatch(group_msg("/nc")).should be_true
      end
      napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text.should eq("cancelled, discarded 2 staged items")

      # Wait past timeout to confirm timer was cancelled and no auto-commit fires
      sleep 120.milliseconds
      tx.commits.should be_empty

      I18n.with_locale(:en) do
        dispatcher.dispatch(group_msg("/note:cancel")).should be_true
      end
      napcat.sent_messages.last.segments.first.as(NapCat::Segment::Text).text.should eq("nothing to cancel")
    ensure
      tx.stop
    end
  end

  it "expires staged entries without committing when timeout_policy is Expire" do
    expired_signal = Channel(Array(String)).new(1)

    tx = ExpiringTransaction.new(timeout: 50.milliseconds, expired_signal: expired_signal)
    napcat = FakeNapCatClient.new
    router = Bot::Router.new(tx.commands)
    dispatcher = Bot::Dispatcher.new(router: router, napcat: napcat)

    begin
      dispatcher.dispatch(group_msg("/draft:add hello")).should be_true

      select
      when discarded = expired_signal.receive
        discarded.should eq(["hello"])
      when timeout(1.second)
        fail("Timed out waiting for transaction expiry")
      end

      tx.commits.should be_empty
    ensure
      tx.stop
    end
  end
end

private class ExpiringTransaction < Bot::TransactionalCommand(String, String)
  getter commits = [] of Array(String)

  def initialize(timeout : Time::Span, @expired_signal : Channel(Array(String)))
    super(timeout)
  end

  def stage_command_name : String
    "draft:add"
  end

  def commit_command_name : String
    "draft:done"
  end

  def timeout_policy : Bot::TimeoutPolicy
    Bot::TimeoutPolicy::Expire
  end

  def scope(ctx : Bot::Context) : String
    ctx.group_id
  end

  def stage(ctx : Bot::Context) : String?
    ctx.raw_args
  end

  def commit(
    scope : String,
    entries : Array(String),
    reason : Bot::CommitReason,
    group_id : String,
    napcat : NapCat::Client,
  ) : Nil
    @commits << entries
  end

  def on_expire(
    scope : String,
    entries : Array(String),
    group_id : String,
    napcat : NapCat::Client,
  ) : Nil
    @expired_signal.send(entries)
  end
end
