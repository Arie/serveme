# typed: false
# frozen_string_literal: true

require "spec_helper"

describe "serveme-firewall" do
  define_method(:run) do |*args, **options|
    HostHelperRunner.run("serveme-firewall", *args, **options)
  end

  define_method(:expect_refusal) do |*args|
    calls, stderr, status = run(*args)
    expect([ args, status, calls ]).to eq([ args, 2, [] ])
    expect(stderr).to match(/\Aserveme-firewall: [^\n]+\n\z/)
    stderr
  end

  it "is executable" do
    expect(File.executable?(Rails.root.join("config/host_helpers/serveme-firewall"))).to be(true)
  end

  describe "open" do
    it "builds the chain in the order enable_mitigations does" do
      calls, _, status = run("open", "27015", "direct.serveme.tf", fail_on: /-N |-C PREROUTING/)
      expect(status).to eq(0)
      expect(calls).to eq([
        "iptables -w 5 -t raw -C PREROUTING -p udp -m udp --dport 27015 -j NOTRACK",
        "iptables -w 5 -t raw -I PREROUTING -p udp -m udp --dport 27015 -j NOTRACK",
        "iptables -w 5 -t raw -N serveme-27015",
        "iptables -w 5 -t raw -F serveme-27015",
        "iptables -w 5 -t raw -A serveme-27015 -p tcp -m limit --limit 100/s --limit-burst 100 -j ACCEPT",
        "iptables -w 5 -t raw -A serveme-27015 -p udp -m limit --limit 300/s --limit-burst 300 -j ACCEPT",
        "iptables -w 5 -t raw -A serveme-27015 -j DROP",
        "iptables -w 5 -t raw -C PREROUTING -p udp --destination-port 27015 -j serveme-27015",
        "iptables -w 5 -t raw -A PREROUTING -p udp --destination-port 27015 -j serveme-27015",
        "iptables -w 5 -t raw -C PREROUTING -p tcp --destination-port 27015 -j serveme-27015",
        "iptables -w 5 -t raw -A PREROUTING -p tcp --destination-port 27015 -j serveme-27015",
        "iptables -w 5 -t raw -I serveme-27015 1 -s direct.serveme.tf -j ACCEPT -m comment --comment serveme-27015-system",
        "iptables -w 5 -t raw -I serveme-27015 1 -i br-+ -j ACCEPT -m comment --comment serveme-27015-local"
      ])
    end

    it "does not rate limit udp for sdr servers" do
      calls, _, status = run("open", "27015", "direct.serveme.tf", "sdr")
      expect(status).to eq(0)
      expect(calls.grep(/-p udp -m limit/)).to be_empty
      expect(calls).to include("iptables -w 5 -t raw -A serveme-27015 -j DROP")
    end

    it "does not flush a new chain or duplicate existing PREROUTING rules" do
      calls, _, status = run("open", "27015", "direct.serveme.tf")
      expect(status).to eq(0)
      expect(calls.grep(/ -F /)).to be_empty
      expect(calls.grep(/ -[AI] PREROUTING /)).to be_empty
    end

    it "stops when a rule cannot be added" do
      calls, _, status = run("open", "27015", "direct.serveme.tf", fail_on: /--limit 100/)
      expect(status).not_to eq(0)
      expect(calls.last).to include("--limit 100/s")
    end

    it "accepts the edges of the port range and an IPv4 system host" do
      %w[27000 29999].each do |port|
        _, _, status = run("open", port, "192.0.2.10")
        expect(status).to eq(0)
      end
    end

    it "refuses ports outside the game range" do
      [ "22", "26999", "30000", "027015", "27015;reboot", "27015\n", "-F", "", "a[$(reboot)]" ].each do |port|
        expect_refusal("open", port, "direct.serveme.tf")
      end
    end

    it "refuses anything but a plain hostname or IPv4 address as system host" do
      [ "-j", "1.2.3.4/0", "a b", "a,b", "!direct", "::1", "010.0.0.1", "0x7f000001", "1.2.3", "", "a" * 254 ].each do |host|
        expect_refusal("open", "27015", host)
      end
    end

    it "refuses other arguments" do
      expect_refusal("open", "27015")
      expect_refusal("open", "27015", "direct.serveme.tf", "tcp")
      expect_refusal("open", "27015", "direct.serveme.tf", "")
      expect_refusal("open", "27015", "direct.serveme.tf", "sdr", "sdr")
    end
  end

  describe "allow" do
    it "inserts a rule per player" do
      calls, _, status = run("allow", "27015", "76561197960497430", "1.2.3.4", "1001", "5.6.7.8")
      expect(status).to eq(0)
      expect(calls).to eq([
        "iptables -w 5 -t raw -I serveme-27015 1 -s 1.2.3.4 -j ACCEPT -m comment --comment serveme-27015-76561197960497430",
        "iptables -w 5 -t raw -I serveme-27015 1 -s 5.6.7.8 -j ACCEPT -m comment --comment serveme-27015-1001"
      ])
    end

    it "refuses anything but a single IPv4 address" do
      [ "1.2.3.4/0", "0.0.0.0/0", "256.1.1.1", "01.2.3.4", "::1", "example.com", "1.2.3.4,5.6.7.8", "1.2.3.4\n", "" ].each do |ip|
        expect_refusal("allow", "27015", "1001", ip)
      end
    end

    it "refuses a bad uid or port" do
      [ "x", "-1", "", "1 2", "1" * 21 ].each { |uid| expect_refusal("allow", "27015", uid, "1.2.3.4") }
      expect_refusal("allow", "22", "1001", "1.2.3.4")
    end

    it "refuses a missing or unpaired player" do
      expect_refusal("allow")
      expect_refusal("allow", "27015")
      expect_refusal("allow", "27015", "1001")
      expect_refusal("allow", "27015", "1001", "1.2.3.4", "1002")
    end

    it "refuses the whole call for one bad pair" do
      expect_refusal("allow", "27015", "1001", "1.2.3.4", "1002", "0.0.0.0/0", "1003", "5.6.7.8")
    end
  end

  it "refuses unknown or missing verbs" do
    expect_refusal
    expect_refusal("flush", "27015")
  end

  it "does not echo the rejected value" do
    expect(expect_refusal("open", "31337", "direct.serveme.tf")).not_to include("31337")
    expect(expect_refusal("s3cret")).not_to include("s3cret")
  end
end
