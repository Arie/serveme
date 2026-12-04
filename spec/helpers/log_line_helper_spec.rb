# typed: false
# frozen_string_literal: true

require "spec_helper"

describe LogLineHelper do
  let(:host) { Class.new { include LogLineHelper }.new }
  let(:ts) { "L 02/07/2013 - 21:37:20:" }
  let(:red) { '"Attacker<14><[U:1:231702]><Red>"' }
  let(:blue) { '"Victim<15><[U:1:231704]><Blue>"' }

  describe "#interesting_line?" do
    {
      "a kill" => '%<red>s killed %<blue>s with "scattergun" (attacker_position "1 2 3") (victim_position "4 5 6")',
      "a feigned death" => '%<red>s killed %<blue>s with "scattergun" (customkill "feign_death") (attacker_position "1 2 3") (victim_position "4 5 6")',
      "damage" => '%<red>s triggered "damage" against %<blue>s (damage "40") (weapon "scattergun")',
      "a heal" => '%<red>s triggered "healed" against %<blue>s (healing "27")',
      "chat" => '%<red>s say "!extend"',
      "team chat" => '%<red>s say_team "push"',
      "a spawn" => '%<red>s spawned as "Scout"',
      "a connect" => '%<red>s connected, address "192.0.2.10:27005"',
      "a round win" => 'World triggered "Round_Win" (winner "Red")',
      "a mini round start" => 'World triggered "Mini_Round_Start"',
      "a map start" => 'Started map "cp_badlands" (CRC "0123456789abcdef")',
      "an rcon command" => 'rcon from "192.0.2.10:40000": command "status"'
    }.each do |name, body|
      it "keeps #{name}" do
        line = "#{ts} #{format(body, red: red, blue: blue)}"
        expect(host.interesting_line?(line)).to be true
      end
    end

    {
      "a shot fired" => '%<red>s triggered "shot_fired" (weapon "scattergun")',
      "a shot hit" => '%<red>s triggered "shot_hit" (weapon "scattergun")',
      "an empty uber" => '%<red>s triggered "empty_uber"',
      "a cvar change" => 'server_cvar: "mp_timelimit" "30"',
      "plugin noise" => "[META] Loaded 0 plugins."
    }.each do |name, body|
      it "drops #{name}" do
        line = "#{ts} #{format(body, red: red, blue: blue)}"
        expect(host.interesting_line?(line)).to be false
      end
    end

    it "copes with the logsecret the logdaemon leaves in front of the line" do
      expect(host.interesting_line?(%(1234567#{ts} #{red} killed #{blue} with "scattergun" (attacker_position "1 2 3")))).to be true
      expect(host.interesting_line?(%(1234567#{ts} #{red} triggered "shot_fired" (weapon "scattergun")))).to be false
    end
  end
end
