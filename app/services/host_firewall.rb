# typed: strict
# frozen_string_literal: true

require "shellwords"

module HostFirewall
  extend T::Sig

  IPTABLES = "sudo iptables -w 5"
  # What serveme-firewall accepts; it refuses the whole call on one bad pair.
  STEAM_UID = /\A[0-9]{1,20}\z/
  OCTET = "(?:25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])"
  IPV4 = /\A#{OCTET}(?:\.#{OCTET}){3}\z/

  sig { params(port: String, system_host: String, sdr: T::Boolean).returns(String) }
  def self.open_command(port:, system_host:, sdr:)
    args = [ "open", port, system_host ]
    args << "sdr" if sdr

    HostHelper.command(HostHelper::FIREWALL, args, fallback: "{ #{raw_open(port, system_host, sdr)}\n} 2>/dev/null")
  end

  sig { params(port: String, players: T::Array[[ T.nilable(String), String ]]).returns(String) }
  def self.allow_command(port:, players:)
    accepted = players.select { |steam_uid, ip| steam_uid.to_s.match?(STEAM_UID) && ip.match?(IPV4) }
    args = accepted.empty? ? [] : [ "allow", port, *accepted.flatten.map(&:to_s) ]

    HostHelper.command(HostHelper::FIREWALL, args, fallback: raw_allow(port, players))
  end

  sig { params(port: String, system_host: String, sdr: T::Boolean).returns(String) }
  def self.raw_open(port, system_host, sdr)
    chain = chain_name(port)
    udp_limit = "#{IPTABLES} -A #{chain} -t raw -p udp -m limit --limit 300/s --limit-burst 300 -j ACCEPT &&" unless sdr

    %(
      #{IPTABLES} -t raw -C PREROUTING -p udp -m udp --dport #{port} -j NOTRACK || #{IPTABLES} -t raw -I PREROUTING -p udp -m udp --dport #{port} -j NOTRACK;
      #{IPTABLES} -t raw --flush #{chain};
      #{IPTABLES} -N #{chain} -t raw;
      #{IPTABLES} -A #{chain} -t raw -p tcp -m limit --limit 100/s --limit-burst 100 -j ACCEPT;
      #{udp_limit}
      #{IPTABLES} -A #{chain} -t raw -j DROP;
      #{IPTABLES} -C PREROUTING -t raw -p udp --destination-port #{port} -j #{chain} || #{IPTABLES} -A PREROUTING -t raw -p udp --destination-port #{port} -j #{chain};
      #{IPTABLES} -C PREROUTING -t raw -p tcp --destination-port #{port} -j #{chain} || #{IPTABLES} -A PREROUTING -t raw -p tcp --destination-port #{port} -j #{chain};
      #{IPTABLES} -I #{chain} 1 -t raw -s #{system_host} -j ACCEPT -m comment --comment "#{chain}-system";
      #{IPTABLES} -I #{chain} 1 -t raw -i br-+ -j ACCEPT -m comment --comment "#{chain}-local"
    )
  end
  private_class_method :raw_open

  sig { params(port: String, players: T::Array[[ T.nilable(String), String ]]).returns(String) }
  def self.raw_allow(port, players)
    chain = chain_name(port)

    players.map do |steam_uid, ip|
      %(#{IPTABLES} -I #{chain} 1 -t raw -s #{ip.shellescape} -j ACCEPT -m comment --comment "#{chain}-#{steam_uid}")
    end.join("; ")
  end
  private_class_method :raw_allow

  sig { params(port: String).returns(String) }
  def self.chain_name(port)
    "serveme-#{port}"
  end
  private_class_method :chain_name
end
