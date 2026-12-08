# typed: true
# frozen_string_literal: true

module Mitigations
  extend T::Sig
  extend T::Helpers

  requires_ancestor { Reservation }

  sig { returns(String) }
  def enable_mitigations
    server = T.must(self.server)
    server.mitigation_ssh_exec(
      HostFirewall.open_command(port: server.port.to_s, system_host: DIRECT_HOST, sdr: !!server.sdr?),
      log_stderr: true
    )
  end

  sig { params(reservation_player: ReservationPlayer).returns(T::Boolean) }
  def allow_reservation_player(reservation_player)
    if T.unsafe(reservation_player.duplicates).whitelisted.none?
      server = T.must(self.server)
      server.mitigation_ssh_exec(
        HostFirewall.allow_command(port: server.port.to_s, players: [ [ reservation_player.steam_uid, T.must(reservation_player.ip) ] ]),
        log_stderr: true
      )
    end
    reservation_player.update_column(:whitelisted, true)
  end
end
