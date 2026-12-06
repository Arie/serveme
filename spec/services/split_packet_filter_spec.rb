# typed: false
# frozen_string_literal: true

require "spec_helper"

RSpec.describe SplitPacketFilter do
  it "inserts the DROP rule into raw PREROUTING unless it is already there" do
    script = described_class.script

    match = %(-p udp --dport 27000:29999 -m u32 --u32 "0>>22&0x3C@8=0xFEFFFFFF && 0>>22&0x3C@14&0xff=0x80:0xff" -j DROP)
    expect(script).to include("iptables -w 5 -t raw -C PREROUTING #{match}")
    expect(script).to include("iptables -w 5 -t raw -I PREROUTING #{match}")
  end

  it "inserts the egress DROP rule into raw OUTPUT unless it is already there" do
    script = described_class.script

    egress = %(-p udp --sport 27000:29999 -m u32 --u32 "0>>22&0x3C@8=0xFEFFFFFF && 0>>22&0x3C@14&0xff=0x80:0xff" -j DROP)
    expect(script).to include("iptables -w 5 -t raw -C OUTPUT #{egress}")
    expect(script).to include("iptables -w 5 -t raw -I OUTPUT #{egress}")
  end

  it "installs the script as a boot-time unit" do
    install = described_class.install_script
    expect(install).to include("echo '#{Base64.strict_encode64(described_class.script)}' | base64 -d > /usr/local/sbin/serveme-splitpacket-filter")
    expect(install).to include("echo '#{Base64.strict_encode64(described_class.unit)}' | base64 -d > /etc/systemd/system/serveme-splitpacket-filter.service")
    expect(install).to include("systemctl enable serveme-splitpacket-filter.service")
    expect(described_class.unit).to include("ExecStart=/usr/local/sbin/serveme-splitpacket-filter")
  end

  it "is valid shell" do
    expect(system("sh", "-n", "-c", described_class.script)).to be true
  end
end
