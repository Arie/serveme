# typed: strict
# frozen_string_literal: true

module SplitPacketFilter
  extend T::Sig

  LAST_PORT = 29_999
  PORT_RANGE = T.let("27000:#{LAST_PORT}".freeze, String)
  U32_RULE = "0>>22&0x3C@8=0xFEFFFFFF && 0>>22&0x3C@14&0xff=0x80:0xff"
  SCRIPT_PATH = "/usr/local/sbin/serveme-splitpacket-filter"
  UNIT = "serveme-splitpacket-filter.service"

  sig { returns(String) }
  def self.script
    match = %(-p udp --dport #{PORT_RANGE} -m u32 --u32 "#{U32_RULE}" -j DROP)
    egress = %(-p udp --sport #{PORT_RANGE} -m u32 --u32 "#{U32_RULE}" -j DROP)
    <<~SH
      #!/bin/sh
      iptables -w 5 -t raw -C PREROUTING #{match} 2>/dev/null ||
        iptables -w 5 -t raw -I PREROUTING #{match}
      iptables -w 5 -t raw -C OUTPUT #{egress} 2>/dev/null ||
        iptables -w 5 -t raw -I OUTPUT #{egress}
    SH
  end

  sig { returns(String) }
  def self.unit
    <<~UNIT
      [Unit]
      Description=serveme drop malformed Source split packets
      After=network-online.target docker.service
      Wants=network-online.target

      [Service]
      Type=oneshot
      RemainAfterExit=yes
      ExecStart=#{SCRIPT_PATH}

      [Install]
      WantedBy=multi-user.target
    UNIT
  end

  sig { returns(String) }
  def self.install_script
    <<~BASH
      echo '#{Base64.strict_encode64(script)}' | base64 -d > #{SCRIPT_PATH}
      chmod 755 #{SCRIPT_PATH}
      echo '#{Base64.strict_encode64(unit)}' | base64 -d > /etc/systemd/system/#{UNIT}
      systemctl daemon-reload
      systemctl enable #{UNIT}
      systemctl restart #{UNIT}
    BASH
  end
end
