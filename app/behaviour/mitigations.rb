# typed: true
# frozen_string_literal: true

require "shellwords"

module Mitigations
  extend T::Sig
  extend T::Helpers

  requires_ancestor { Reservation }

  sig { returns(String) }
  def enable_mitigations
    server = T.must(self.server)
    server.mitigation_ssh_exec(
      %(
        #{iptables} -t raw -C PREROUTING -p udp -m udp --dport #{server.port} -j NOTRACK || #{iptables} -t raw -I PREROUTING -p udp -m udp --dport #{server.port} -j NOTRACK;
        #{iptables} -t raw --flush #{chain_name};
        #{iptables} -N #{chain_name} -t raw;
        #{iptables} -A #{chain_name} -t raw -p tcp -m limit --limit 100/s --limit-burst 100 -j ACCEPT;
        #{allow_limited_udp_rule}
        #{iptables} -A #{chain_name} -t raw -j DROP;
        #{iptables} -C PREROUTING -t raw -p udp --destination-port #{server.port} -j #{chain_name} || #{iptables} -A PREROUTING -t raw -p udp --destination-port #{server.port} -j #{chain_name};
        #{iptables} -C PREROUTING -t raw -p tcp --destination-port #{server.port} -j #{chain_name} || #{iptables} -A PREROUTING -t raw -p tcp --destination-port #{server.port} -j #{chain_name};
        #{iptables} -I #{chain_name} 1 -t raw -s #{DIRECT_HOST} -j ACCEPT -m comment --comment "#{chain_name}-system"
      ), log_stderr: false
    )
  end

  sig { params(reservation_player: ReservationPlayer).returns(T::Boolean) }
  def allow_reservation_player(reservation_player)
    if T.unsafe(reservation_player.duplicates).whitelisted.none?
      escaped_ip = Shellwords.shellescape(T.must(reservation_player.ip))
      T.must(server).mitigation_ssh_exec(
        %(
          #{iptables} -I #{chain_name} 1 -t raw -s #{escaped_ip} -j ACCEPT -m comment --comment "#{chain_name}-#{reservation_player.steam_uid}"
        ), log_stderr: true
      )
    end
    reservation_player.update_column(:whitelisted, true)
  end

  private

  sig { returns(String) }
  def iptables
    "sudo iptables -w #{xtables_timeout}"
  end

  sig { returns(Integer) }
  def xtables_timeout
    5
  end

  sig { returns(String) }
  def chain_name
    "serveme-#{T.must(server).port}"
  end

  sig { returns(String) }
  def allow_limited_udp_rule
    return "" if T.must(server).sdr?

    "#{iptables} -A #{chain_name} -t raw -p udp -m limit --limit 300/s --limit-burst 300 -j ACCEPT &&"
  end
end
