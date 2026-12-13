# typed: false
# frozen_string_literal: true

require "spec_helper"
require "open3"
require "tmpdir"

describe "serveme-ssh-gate" do
  let(:source) { Rails.root.join("config/host_helpers/serveme-ssh-gate") }

  # Returns what the stubbed binaries were called with ("argv|stdin"), stderr and the exit status
  define_method(:gate) do |command|
    Dir.mktmpdir do |dir|
      log = File.join(dir, "calls.log")
      %w[sudo timeout cat hostname].each do |name|
        File.write(File.join(dir, name), <<~RUBY)
          #!#{RbConfig.ruby} --disable-gems
          File.write(#{log.inspect}, [ #{name.inspect}, *ARGV ].inspect + "|" + ($stdin.tty? ? "" : $stdin.read).inspect + "\\n", mode: "a")
        RUBY
        File.chmod(0o755, File.join(dir, name))
      end
      copy = File.join(dir, "gate")
      File.write(copy, File.read(source).sub(/^PATH = .*$/) { "PATH = #{dir.inspect}" })
      _, stderr, status = Open3.capture3({ "SSH_ORIGINAL_COMMAND" => command }, "python3", "-I", copy, stdin_data: "")
      [ File.exist?(log) ? File.readlines(log, chomp: true) : [], stderr, status.exitstatus ]
    end
  end

  define_method(:expect_refusal) do |command|
    expect([ command, *gate(command) ]).to eq([ command, [], "serveme-ssh-gate: refused\n", 2 ])
  end

  it "is executable" do
    expect(File.executable?(source)).to be(true)
  end

  it "runs a helper call the app builds, without its fallback" do
    command = HostHelper.command(HostHelper::CONTAINER, [ "remove", "res-1-cloud-2" ], fallback: "docker rm -f res-1-cloud-2")
    expect(gate(command)).to eq([ [ %(["sudo", "-n", "/usr/local/sbin/serveme-container", "remove", "res-1-cloud-2"]|"") ], "", 0 ])
  end

  it "passes stdin lines through untouched" do
    lines = [ "PORT=27015", "RCON_PASSWORD=a b$(id)\"'; else x\nfi".delete("\n"), "SSH_AUTHORIZED_KEYS=ssh-rsa AAAA | sudo -n x", "|" ]
    command = HostHelper.command(HostHelper::CONTAINER, [ "start", "res-1-cloud-2" ], fallback: "docker run x", stdin_lines: lines)
    calls, stderr, status = gate(command)
    expect([ stderr, status ]).to eq([ "", 0 ])
    expect(calls).to eq([ %(["sudo", "-n", "/usr/local/sbin/serveme-container", "start", "res-1-cloud-2"]|#{(lines.join("\n") + "\n").inspect}) ])
  end

  it "runs the firewall helper with the app's arguments" do
    command = HostFirewall.allow_command(port: "27015", players: [ [ "76561197960497430", "1.2.3.4" ] ])
    expect(gate(command).first).to eq([ %(["sudo", "-n", "/usr/local/sbin/serveme-firewall", "allow", "27015", "76561197960497430", "1.2.3.4"]|"") ])
  end

  it "does nothing for a call without arguments" do
    expect(gate(HostFirewall.allow_command(port: "27015", players: []))).to eq([ [], "", 0 ])
  end

  it "runs an mtr and the host key lookup" do
    expect(gate("timeout 40 mtr --raw -n -c 10 1.2.3.4").first).to eq([ %(["timeout", "40", "mtr", "--raw", "-n", "-c", "10", "1.2.3.4"]|"") ])
    expect(gate("cat /etc/ssh/ssh_host_rsa_key.pub").first).to eq([ %(["cat", "/etc/ssh/ssh_host_rsa_key.pub"]|"") ])
  end

  it "refuses everything else" do
    [
      "",
      "bash",
      "id; hostname",
      "cat /etc/serveme-secrets/db_password",
      "timeout 40 mtr --raw -n -c 10 1.2.3.4; id",
      "sudo -n /usr/local/sbin/serveme-container remove res-1-cloud-2",
      "if [ -x /bin/bash ]; then sudo -n /bin/bash -c id; else :\nfi",
      "if [ -x /usr/local/sbin/serveme-container ]; then id; else :\nfi",
      "if [ -x /usr/local/sbin/serveme-container ]; then sudo -n /usr/local/sbin/serveme-container; else :\nfi",
      "if [ -x /usr/local/sbin/serveme-container ]; then sudo -n /usr/local/sbin/serveme-firewall open 27015 x; else :\nfi",
      "if [ -x /usr/local/sbin/serveme-container ]; then printf '%s\\n' a | sudo -n /bin/bash; else :\nfi",
      "if [ -x /usr/local/sbin/serveme-container ]; then sudo -n /usr/local/sbin/serveme-container 'unterminated; else :\nfi"
    ].each { |command| expect_refusal(command) }
  end

  it "passes a second command after the helper call to the helper as arguments" do
    command = "if [ -x /usr/local/sbin/serveme-container ]; then sudo -n /usr/local/sbin/serveme-container status x && id; else :\nfi"
    expect(gate(command).first).to eq([ %(["sudo", "-n", "/usr/local/sbin/serveme-container", "status", "x", "&&", "id"]|"") ])
  end
end
