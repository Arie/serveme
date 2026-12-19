# typed: false
# frozen_string_literal: true

require "spec_helper"

describe "serveme-web-egress-filter" do
  it "is executable" do
    expect(File.executable?(Rails.root.join("config/host_helpers/serveme-web-egress-filter"))).to be(true)
  end

  it "puts its jumps first and fills its chains" do
    calls, stderr, status = HostHelperRunner.run("serveme-web-egress-filter", also_stub: %w[mkdir])
    expect([ stderr, status ]).to eq([ "", 0 ])
    expect(calls).to include(
      "iptables -w 5 -A SERVEME-APP-FORWARD -d 100.96.70.100/32 -p tcp -m tcp --dport 8333 -j RETURN",
      "iptables -w 5 -A SERVEME-APP-FORWARD -o tailscale0 -j REJECT --reject-with icmp-port-unreachable",
      "iptables -w 5 -A SERVEME-APP-FORWARD -d 169.254.0.0/16 -j REJECT --reject-with icmp-port-unreachable",
      "iptables -w 5 -I FORWARD 1 -s 172.16.0.0/12 -j SERVEME-APP-FORWARD",
      "iptables -w 5 -A SERVEME-APP-INPUT -p tcp -m tcp --dport 19999 -j REJECT --reject-with icmp-port-unreachable",
      "iptables -w 5 -I INPUT 1 -s 172.16.0.0/12 -j SERVEME-APP-INPUT",
      "mkdir -p /sys/fs/cgroup/serveme.slice/serveme-logdaemon.slice",
      "iptables -w 5 -A SERVEME-LOGDAEMON-EGRESS -o lo -p tcp -m multiport --dports 6379,40002 -j ACCEPT",
      "iptables -w 5 -A SERVEME-LOGDAEMON-EGRESS -j REJECT --reject-with icmp-port-unreachable",
      "iptables -w 5 -I OUTPUT 1 -m cgroup --path serveme.slice/serveme-logdaemon.slice -j SERVEME-LOGDAEMON-EGRESS",
      "ip6tables -w 5 -A SERVEME-LOGDAEMON-EGRESS -j REJECT --reject-with icmp6-port-unreachable",
      "ip6tables -w 5 -I OUTPUT 1 -m cgroup --path serveme.slice/serveme-logdaemon.slice -j SERVEME-LOGDAEMON-EGRESS",
      "mkdir -p /sys/fs/cgroup/serveme.slice/serveme-stvtf.slice",
      "iptables -w 5 -A SERVEME-STVTF-EGRESS -d 127.0.0.1/32 -o lo -p tcp -m tcp --dport 4318 -j ACCEPT",
      "iptables -w 5 -A SERVEME-STVTF-EGRESS -o tailscale0 -j REJECT --reject-with icmp-port-unreachable",
      "iptables -w 5 -A SERVEME-STVTF-EGRESS -p udp -m udp --sport 28100:28119 -j ACCEPT",
      "iptables -w 5 -A SERVEME-STVTF-EGRESS -j REJECT --reject-with icmp-port-unreachable",
      "iptables -w 5 -I OUTPUT 1 -m cgroup --path serveme.slice/serveme-stvtf.slice -j SERVEME-STVTF-EGRESS",
      "ip6tables -w 5 -I OUTPUT 1 -m cgroup --path serveme.slice/serveme-stvtf.slice -j SERVEME-STVTF-EGRESS"
    )
  end

  it "fills each chain before it places the jump to it" do
    calls, = HostHelperRunner.run("serveme-web-egress-filter", also_stub: %w[mkdir])
    [ %w[iptables SERVEME-APP-FORWARD], %w[iptables SERVEME-APP-INPUT], %w[iptables SERVEME-LOGDAEMON-EGRESS], %w[ip6tables SERVEME-LOGDAEMON-EGRESS],
      %w[iptables SERVEME-STVTF-EGRESS], %w[ip6tables SERVEME-STVTF-EGRESS] ].each do |table, chain|
      own = calls.grep(/\A#{table} /)
      expect(own.rindex { |call| call.include?("-A #{chain} ") }).to be < own.index { |call| call.match?(/-I \w+ 1 .*-j #{chain}\z/) }
    end
  end

  it "lets logdaemon answer on loopback only" do
    calls, = HostHelperRunner.run("serveme-web-egress-filter", also_stub: %w[mkdir])
    expect(calls.grep(/SERVEME-LOGDAEMON-EGRESS .*ESTABLISHED/)).to all(include("-o lo -m conntrack"))
  end

  it "lets the stv.tf relays reach the log collector before loopback is rejected" do
    calls, = HostHelperRunner.run("serveme-web-egress-filter", also_stub: %w[mkdir])
    own = calls.grep(/-A SERVEME-STVTF-EGRESS /)
    expect(own.index { |c| c.include?("--dport 4318 -j ACCEPT") }).to be < own.index { |c| c.include?("-o lo -j REJECT") }
  end

  it "leaves a chain alone that already holds its rules" do
    outputs = { /\Aiptables -w 5 -S SERVEME-APP-INPUT\z/ => "-N SERVEME-APP-INPUT\n-A SERVEME-APP-INPUT -p tcp -m tcp --dport 19999 -j REJECT --reject-with icmp-port-unreachable\n" }
    calls, = HostHelperRunner.run("serveme-web-egress-filter", also_stub: %w[mkdir], outputs: outputs)
    expect(calls.grep(/SERVEME-APP-INPUT -p tcp|-F SERVEME-APP-INPUT/)).to eq([])
  end

  # The stub keeps listing two jumps, so the failing delete is what ends the run
  it "removes the older cgroup jump after inserting the new one" do
    jump = "-A OUTPUT -m cgroup --path \"serveme.slice/serveme-logdaemon.slice\" -j SERVEME-LOGDAEMON-EGRESS\n"
    outputs = { /\Aiptables -w 5 -S OUTPUT\z/ => "-P OUTPUT ACCEPT\n#{jump}#{jump}" }
    calls, = HostHelperRunner.run("serveme-web-egress-filter", also_stub: %w[mkdir], outputs: outputs, fail_on: /\Aiptables -w 5 -D OUTPUT 2\z/)
    expect(calls.grep(/\Aiptables .* OUTPUT/).first(3)).to eq([
      "iptables -w 5 -I OUTPUT 1 -m cgroup --path serveme.slice/serveme-logdaemon.slice -j SERVEME-LOGDAEMON-EGRESS",
      "iptables -w 5 -S OUTPUT",
      "iptables -w 5 -D OUTPUT 2"
    ])
  end
end
