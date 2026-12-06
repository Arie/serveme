# typed: false
# frozen_string_literal: true

require "spec_helper"

RSpec.describe SplitPacketFilter do
  it "inserts the DROP rule into raw PREROUTING unless it is already there" do
    script = described_class.script

    match = %(-p udp --dport 27000:29999 -m u32 --u32 "0>>22&0x3C@8=0xFEFFFFFF" -j DROP)
    expect(script).to include("iptables -w 5 -t raw -C PREROUTING #{match}")
    expect(script).to include("iptables -w 5 -t raw -I PREROUTING #{match}")
  end

  it "is valid shell" do
    expect(system("sh", "-n", "-c", described_class.script)).to be true
  end
end
