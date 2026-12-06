# typed: strict
# frozen_string_literal: true

module SplitPacketFilter
  extend T::Sig

  PORT_RANGE = "27000:29999"
  U32_RULE = "0>>22&0x3C@8=0xFEFFFFFF"

  sig { returns(String) }
  def self.script
    match = %(-p udp --dport #{PORT_RANGE} -m u32 --u32 "#{U32_RULE}" -j DROP)
    <<~SH
      #!/bin/sh
      iptables -w 5 -t raw -C PREROUTING #{match} 2>/dev/null ||
        iptables -w 5 -t raw -I PREROUTING #{match}
    SH
  end
end
