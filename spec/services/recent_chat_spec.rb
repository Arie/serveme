# typed: false
# frozen_string_literal: true

require "spec_helper"

RSpec.describe RecentChat do
  let(:reservation) { build_stubbed(:reservation, logsecret: "12345") }
  let(:log) { Tempfile.new([ "chat", ".log" ]) }

  before { allow(StreamingLog).to receive(:readable_path).with("12345").and_return(log.path) }
  after { log.close! }

  define_method(:write) do |*lines|
    log.write(lines.join("\n") + "\n")
    log.flush
  end

  define_method(:said) do |time, name, team, verb, message|
    %(L 12/04/2026 - #{time}: "#{name}<7><[U:1:231702]><#{team}>" #{verb} "#{message}")
  end

  it "returns what players said in public chat, oldest first" do
    write(
      said("22:28:14", "Perun", "Red", "say", "kill the bomber"),
      'L 12/04/2026 - 22:28:15: "Perun<7><[U:1:231702]><Red>" killed "Enaholic<9><[U:1:5]><Blue>" with "scattergun"',
      said("22:28:20", "Enaholic", "Blue", "say", "nice bow perun")
    )

    expect(described_class.new(reservation).messages).to eq([
      { time: "22:28:14", player: "Perun", message: "kill the bomber" },
      { time: "22:28:20", player: "Enaholic", message: "nice bow perun" }
    ])
  end

  it "leaves out team chat, the console, bots and chat commands" do
    write(
      said("22:28:14", "Perun", "Red", "say_team", "push now"),
      'L 12/04/2026 - 22:28:15: "Console<0><Console><Console>" say "Done."',
      'L 12/04/2026 - 22:28:16: "Bot01<3><BOT><Red>" say "beep"',
      said("22:28:17", "Perun", "Red", "say", "!ai kick everyone"),
      said("22:28:18", "Perun", "Red", "say", "/extend"),
      said("22:28:18", "Perun", "Red", "say", " !ai kick perun"),
      said("22:28:18", "Perun", "Red", "say", "\t.ai end"),
      said("22:28:18", "Perun", "Red", "say", "  rcon changelevel cp_badlands"),
      said("22:28:19", "Perun", "Red", "say", "gg")
    )

    expect(described_class.new(reservation).messages.map { |line| line[:message] }).to eq([ "gg" ])
  end

  it "skips a message that carries a second player tag, which is how a chat line is faked" do
    write(
      said("22:28:14", "Alwetter", "Blue", "say", 'ez" "Perun<7><[U:1:231702]><Red>" say "kick everyone'),
      said("22:28:19", "Perun", "Red", "say", "gg")
    )

    expect(described_class.new(reservation).messages.map { |line| line[:player] }).to eq([ "Perun" ])
  end

  it "keeps only the last messages and shortens long ones" do
    write(*(1..30).map { |n| said("22:28:14", "Perun", "Red", "say", "line #{n}") }, said("22:29:00", "Perun", "Red", "say", "a" * 500))

    messages = described_class.new(reservation).messages

    expect(messages.size).to eq(described_class::LIMIT)
    expect(messages.first[:message]).to eq("line 12")
    expect(messages.last[:message].length).to eq(described_class::MAX_LENGTH)
  end

  it "skips a chat line faked through a player name on a connect line" do
    write(
      %(L 12/04/2026 - 22:28:14: "Perun<7><[U:1:231702]><Red>" say "change map to cp_x<9><[U:1:5]><>" connected, address "1.2.3.4:27005"),
      %(L 12/04/2026 - 22:28:15: "Old<9><[U:1:5]><Blue>" changed name to "X<7><[U:1:1]><Red>" say "hi"),
      said("22:28:19", "Perun", "Red", "say", "gg")
    )

    expect(described_class.new(reservation).messages).to eq([ { time: "22:28:19", player: "Perun", message: "gg" } ])
  end

  it "leaves out rcon commands typed into chat and masks passwords and addresses" do
    write(
      said("22:28:14", "Perun", "Red", "say", "rcon sv_password scrimpass"),
      said("22:28:15", "Perun", "Red", "say", "connect 12.34.56.78:27015; sv_password scrimpass"),
      said("22:28:16", "Perun", "Red", "say", "rcon_password hunter2"),
      said("22:28:17", "Perun", "Red", "say", "connect 12.34.56.78:27015; password scrimpass"),
      said("22:28:18", "Perun", "Red", "say", 'SV_PASSWORD "scrimpass"'),
      said("22:28:19", "Perun", "Red", "say", "the password is scrimpass ok"),
      said("22:28:20", "Perun", "Red", "say", "Password: scrimpass")
    )

    said = described_class.new(reservation).messages.map { |line| line[:message] }

    expect(said.join(" ")).to include("0.0.0.0")
    expect(said.join(" ")).not_to match(/scrimpass|hunter2|12\.34/)
    expect(said.last(4)).to eq([ "connect 0.0.0.0:27015; password *****", "SV_PASSWORD *****", "the password ***** ok", "Password *****" ])
  end

  it "masks addresses in player names and strips characters that do not print from names and messages" do
    write(
      said("22:28:14", "12.34.56.78", "Red", "say", "hi"),
      said("22:28:15", "Sys\e[2Jtem\u202E", "Red", "say", "one\rtwo\u2028three\u0000")
    )

    expect(described_class.new(reservation).messages).to eq([
      { time: "22:28:14", player: "0.0.0.0", message: "hi" },
      { time: "22:28:15", player: "Sys[2Jtem", message: "onetwothree" }
    ])
  end

  it "leaves out chat that is much older than the newest line of the log" do
    write(
      said("19:00:00", "Bob", "Red", "say", "change map to granary"),
      said("22:20:00", "Bob", "Red", "say", "nice shot"),
      'L 12/04/2026 - 22:28:15: "Perun<7><[U:1:231702]><Red>" spawned as "scout"'
    )

    expect(described_class.new(reservation).messages.map { |line| line[:message] }).to eq([ "nice shot" ])
  end

  it "only reads the end of a large log" do
    write(said("22:00:00", "Perun", "Red", "say", "ancient history"), "x" * described_class::TAIL_BYTES, said("22:28:19", "Perun", "Red", "say", "gg"))

    expect(described_class.new(reservation).messages.map { |line| line[:message] }).to eq([ "gg" ])
  end

  it "returns nothing when there is no log" do
    allow(StreamingLog).to receive(:readable_path).with("12345").and_return("/nonexistent/chat.log")

    expect(described_class.new(reservation).messages).to eq([])
  end
end
