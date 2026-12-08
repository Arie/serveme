# typed: false
# frozen_string_literal: true

require "spec_helper"

RSpec.describe GameContainerEgressFilter do
  let(:script) { described_class.script }

  it "sends only the game slice's traffic through the chain, for IPv4 and IPv6" do
    expect(script).to include('families="iptables ip6tables"')
    expect(script).to include('jump="-m cgroup --path tf2.slice -j $chain"')
    expect(script).to include("$ipt -I OUTPUT $jump")
  end

  it "re-inserts the jump on every run, because the match is bound to the cgroup that existed at insert time" do
    expect(script).to include("while $ipt -D OUTPUT $jump 2>/dev/null; do :; done\n  $ipt -I OUTPUT $jump")
  end

  it "stops at the first rule that cannot be added" do
    expect(script.lines[1]).to eq("set -e\n")
  end

  it "leaves ip6tables alone when the host has no IPv6" do
    expect(script).to include("families=iptables\nif [ -e /proc/net/if_inet6 ]; then")
    expect(script).to include("if [ -e /proc/net/if_inet6 ]; then\n  ipt=\"ip6tables -w 5\"")
  end

  it "rejects host-local and private destinations" do
    expect(script).to include("-m addrtype --dst-type LOCAL -j REJECT")
    expect(script).to include("for net in 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 169.254.0.0/16; do")
    expect(script).to include("for net in fc00::/7 fe80::/10; do")
  end

  it "still allows DNS, replies, and the local web, game and log ports" do
    expect(script).to include("--ctstate ESTABLISHED,RELATED -j ACCEPT")
    expect(script).to include("-p udp --dport 53 -j ACCEPT")
    expect(script).to include("--dst-type LOCAL -p tcp -m multiport --dports 80,443,27000:29999 -j ACCEPT")
    expect(script).to include("--dst-type LOCAL -p udp --dport 40001 -j ACCEPT")
    expect(script).to include("-p tcp -m conntrack --ctstate DNAT --ctorigdstport $port -j ACCEPT")
  end

  it "accepts UDP by source port only for replies to containers on this host" do
    rule = "$ipt -A $chain -o br-+ -d 172.16.0.0/12 -p udp --dport 32768:60999 -m multiport --sports 27000:29999 -j ACCEPT"
    expect(script.scan("--sport").size).to eq(1)
    expect(script.index(rule)).to be > script.index("--dst-type LOCAL -j REJECT")
    expect(script.index(rule)).to be < script.index("for net in 10.0.0.0/8")
  end

  it "has a check mode that fails when the jump is missing" do
    expect(script).to include('if [ "$1" = check ]; then')
    expect(script).to include("$ipt -w 5 -C OUTPUT $jump 2>/dev/null")
  end

  describe "callback host" do
    it "is allowed before the rejects when it is an IPv4 address" do
      script = described_class.script(callback_host: "192.168.1.10:3000")
      rule = "$ipt -A $chain -p tcp -d 192.168.1.10 --dport 3000 -j ACCEPT"
      expect(script.index(rule)).to be < script.index("--dst-type LOCAL -j REJECT")
    end

    it "defaults to port 80" do
      expect(described_class.script(callback_host: "10.0.0.5")).to include("-d 10.0.0.5 --dport 80 -j ACCEPT")
    end

    it "adds nothing for a hostname or a malformed value" do
      [ nil, "ariekanarie.nl:3000", "1.2.3.4:80; reboot", "1.2.3.4 -j ACCEPT" ].each do |host|
        expect(described_class.script(callback_host: host)).not_to match(/-p tcp -d /)
      end
    end
  end

  it "is valid shell" do
    expect(system("sh", "-n", "-c", script)).to be true
  end
end
