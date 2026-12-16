require "../spec_helper"

private def make_group_message(
  segments : Array(NapCat::Segment),
  *,
  self_id : Int64 = 999999_i64,
  group_id : Int64 = 200_i64,
  user_id : Int64 = 12345_i64,
  message_id : Int64 = 555_i64,
) : NapCat::Event::GroupMessage
  NapCat::Event::GroupMessage.new(
    time: Time.utc,
    self_id: self_id,
    group_id: group_id,
    user_id: user_id,
    message_id: message_id,
    raw_message: "",
    segments: segments,
  )
end

describe Bot::Parser do
  it "parses a plain slash command with arguments" do
    event = make_group_message([NapCat::Segment::Text.new("  /help  extra  ")] of NapCat::Segment)
    req = Bot::Parser.parse(event).not_nil!

    req.name.should eq("help")
    req.raw_args.should eq("extra")
    req.mentions_bot?.should be_false
    req.reply_to_id.should be_nil
    req.extra_segments.should be_empty
  end

  it "parses @bot mention and preserves trailing extra segments" do
    event = make_group_message([
      NapCat::Segment::At.new("999999"),
      NapCat::Segment::Text.new(" /steam:status "),
      NapCat::Segment::At.new("67890"),
    ] of NapCat::Segment)

    req = Bot::Parser.parse(event).not_nil!
    req.name.should eq("steam:status")
    req.raw_args.should eq("")
    req.mentions_bot?.should be_true
    req.extra_segments.size.should eq(1)
    req.extra_segments.first.as(NapCat::Segment::At).qq.should eq("67890")
  end

  it "skips NapCat auto-inserted @mention of replied-to user after Reply segment" do
    event = make_group_message([
      NapCat::Segment::Reply.new("4242"),
      NapCat::Segment::At.new("54321"),
      NapCat::Segment::At.new("999999"),
      NapCat::Segment::Text.new(" /thread:save"),
    ] of NapCat::Segment)

    req = Bot::Parser.parse(event).not_nil!
    req.reply_to_id.should eq("4242")
    req.mentions_bot?.should be_true
    req.name.should eq("thread:save")
  end

  it "ignores non-command messages and messages @-mentioning another user without reply" do
    Bot::Parser.parse(make_group_message([NapCat::Segment::Text.new("hello world")] of NapCat::Segment)).should be_nil
    Bot::Parser.parse(make_group_message([NapCat::Segment::Text.new("/")] of NapCat::Segment)).should be_nil
    Bot::Parser.parse(make_group_message([
      NapCat::Segment::At.new("54321"),
      NapCat::Segment::Text.new(" /help"),
    ] of NapCat::Segment)).should be_nil
  end
end
