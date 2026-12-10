# typed: strict
# frozen_string_literal: true

# Blocks game containers from host-local and private destinations.
module GameContainerEgressFilter
  extend T::Sig

  SLICE = "tf2.slice"
  CHAIN = "SERVEME-GAME-EGRESS"
  SCRIPT_PATH = "/usr/local/sbin/serveme-game-egress-filter"
  UNIT = "serveme-game-egress-filter.service"
  PRIVATE_NETS = %w[10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 169.254.0.0/16].freeze
  PRIVATE_NETS_V6 = %w[fc00::/7 fe80::/10].freeze
  LAST_PORT = 29_999
  GAME_PORTS = T.let("27000:#{LAST_PORT}".freeze, String)

  sig { returns(String) }
  def self.slice_unit
    <<~UNIT
      [Unit]
      Description=serveme game server containers
    UNIT
  end

  # `check` fails when the jump is missing.
  sig { params(callback_host: T.nilable(String)).returns(String) }
  def self.script(callback_host: ENV["CLOUD_CALLBACK_HOST"])
    <<~SH
      #!/bin/sh
      set -e
      chain=#{CHAIN}
      jump="-m cgroup --path #{SLICE} -j $chain"
      families=iptables
      if [ -e /proc/net/if_inet6 ]; then families="iptables ip6tables"; fi

      if [ "$1" = check ]; then
        for ipt in $families; do
          $ipt -w 5 -C OUTPUT $jump 2>/dev/null
        done
        exit 0
      fi

      for ipt in $families; do
        ipt="$ipt -w 5"
        $ipt -N $chain 2>/dev/null || $ipt -F $chain
        $ipt -A $chain -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
        $ipt -A $chain -p udp --dport 53 -j ACCEPT
        $ipt -A $chain -p tcp --dport 53 -j ACCEPT
      done
      ipt="iptables -w 5"
      #{callback_rule(callback_host)}
      $ipt -A $chain -m addrtype --dst-type LOCAL -p tcp -m multiport --dports 80,443,#{GAME_PORTS} -j ACCEPT
      $ipt -A $chain -m addrtype --dst-type LOCAL -p udp --dport 40001 -j ACCEPT
      # Published proxy port: the destination is already DNATed.
      for port in 80 443; do
        $ipt -A $chain -p tcp -m conntrack --ctstate DNAT --ctorigdstport $port -j ACCEPT
      done
      $ipt -A $chain -m addrtype --dst-type LOCAL -j REJECT
      # Replies to the app on this host are untracked, so not ESTABLISHED.
      $ipt -A $chain -o br-+ -d 172.16.0.0/12 -p udp --dport 32768:60999 -m multiport --sports #{GAME_PORTS} -j ACCEPT
      for net in #{PRIVATE_NETS.join(' ')}; do
        $ipt -A $chain -d $net -j REJECT
      done
      if [ -e /proc/net/if_inet6 ]; then
        ipt="ip6tables -w 5"
        $ipt -A $chain -m addrtype --dst-type LOCAL -j REJECT
        for net in #{PRIVATE_NETS_V6.join(' ')}; do
          $ipt -A $chain -d $net -j REJECT
        done
      fi
      # The match binds to the cgroup at insert time.
      for ipt in $families; do
        ipt="$ipt -w 5"
        while $ipt -D OUTPUT $jump 2>/dev/null; do :; done
        $ipt -I OUTPUT $jump
      done
    SH
  end

  # Dev setups with the app on a private address.
  sig { params(callback_host: T.nilable(String)).returns(T.nilable(String)) }
  def self.callback_rule(callback_host)
    match = callback_host.to_s.match(/\A(\d{1,3}(?:\.\d{1,3}){3})(?::(\d{1,5}))?\z/)
    return nil unless match

    "$ipt -A $chain -p tcp -d #{match[1]} --dport #{match[2] || 80} -j ACCEPT"
  end
end
