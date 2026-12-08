# typed: false
# frozen_string_literal: true

require 'spec_helper'

def valid_sh?(command)
  system("sh", "-n", "-c", command)
end

describe HostHelper do
  describe '.command' do
    it 'uses the helper only where it is installed' do
      command = HostHelper.command(HostHelper::FIREWALL, [ "open", "27015", "h" ], fallback: "echo raw")

      expect(command).to start_with("if [ -x /usr/local/sbin/serveme-firewall ]; then sudo -n /usr/local/sbin/serveme-firewall open 27015 h; else echo raw")
      expect(valid_sh?(command)).to be true
    end

    it 'escapes the arguments and pipes the escaped lines to the helper' do
      command = HostHelper.command(HostHelper::CONTAINER, [ "run", "a;b" ], fallback: "echo raw;", stdin_lines: [ "KEY=a b", "OTHER=$(id)" ])

      expect(command).to include("then printf '%s\\n' KEY\\=a\\ b OTHER\\=\\$\\(id\\) | sudo -n /usr/local/sbin/serveme-container run a\\;b; else echo raw;\nfi")
      expect(valid_sh?(command)).to be true
    end

    it 'refuses a stdin line that spans lines' do
      [ "a\nb", "a\rb" ].each do |line|
        expect { HostHelper.command(HostHelper::CONTAINER, [ "run" ], fallback: ":", stdin_lines: [ line ]) }.to raise_error(ArgumentError)
      end
    end
  end

  describe '.refused?' do
    it 'recognises sudo and helper refusals' do
      expect(HostHelper.refused?("sudo: a password is required\n")).to be true
      expect(HostHelper.refused?("ok\nserveme-container: invalid port\n")).to be true
      expect(HostHelper.refused?("serveme-firewall: invalid ip\n")).to be true
      expect(HostHelper.refused?("running\n")).to be false
      expect(HostHelper.refused?("Sorry, user tf2 is not allowed to execute '/usr/local/sbin/serveme-container pull' as root.\n")).to be true
    end

    it 'ignores only the unresolved host warning from sudo' do
      warning = "sudo: unable to resolve host tf2box: Name or service not known\n"

      expect(HostHelper.refused?(warning)).to be false
      expect(HostHelper.refused?("#{warning}4f2a9c\n")).to be false
      expect(HostHelper.refused?("#{warning}sudo: a password is required\n")).to be true
      expect(HostHelper.refused?("sudo: unable to execute /usr/local/sbin/serveme-container\n")).to be true
    end
  end
end

describe HostFirewall do
  describe '.open_command' do
    it 'is valid POSIX sh, with and without SDR' do
      [ true, false ].each do |sdr|
        expect(valid_sh?(HostFirewall.open_command(port: "27015", system_host: "direct.serveme.tf", sdr: sdr))).to be true
      end
    end
  end

  describe '.allow_command' do
    it 'gives the helper only IPv4 players, and the raw path all of them' do
      command = HostFirewall.allow_command(port: "27015", players: [ [ "1", "1.2.3.4" ], [ "2", "::1" ] ])
      helper, raw = command.split("; else ")

      expect(helper).to include("allow 27015 1 1.2.3.4")
      expect(helper).not_to include("::1")
      expect(raw).to include("-s 1.2.3.4 ").and include("-s ::1 ")
      expect(valid_sh?(command)).to be true
    end

    it 'keeps pairs the helper would refuse out of the helper call' do
      players = [
        [ nil, "1.1.1.1" ], [ "", "2.2.2.2" ], [ "BOT", "3.3.3.3" ], [ "1" * 21, "4.4.4.4" ],
        [ "2", "010.0.0.1" ], [ "3", "256.0.0.1" ], [ "4", "1.2.3.4/8" ], [ "5", "5.5.5.5\n" ],
        [ "76561197960497430", "255.249.199.0" ]
      ]

      helper, raw = HostFirewall.allow_command(port: "27015", players: players).split("; else ")

      expect(helper).to end_with("sudo -n /usr/local/sbin/serveme-firewall allow 27015 76561197960497430 255.249.199.0")
      expect(raw.scan(" -I serveme-27015 1 ").size).to eq(players.size)
    end

    it 'does nothing on a helper host without an acceptable player' do
      command = HostFirewall.allow_command(port: "27015", players: [ [ "2", "::1" ] ])

      expect(command).to start_with("if [ -x /usr/local/sbin/serveme-firewall ]; then :; else ")
      expect(valid_sh?(command)).to be true
    end
  end
end
