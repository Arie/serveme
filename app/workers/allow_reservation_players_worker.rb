# typed: true
# frozen_string_literal: true

class AllowReservationPlayersWorker
  include Sidekiq::Worker
  extend T::Sig

  sidekiq_options retry: 10, queue: "priority"

  sig { params(reservation_id: T.untyped).void }
  def perform(reservation_id)
    reservation = Reservation.includes(:server).find(reservation_id)
    server = T.must(reservation.server)
    return unless server.supports_mitigations?

    $lock.synchronize("mitigation-server-#{server.id}", retries: 7, initial_wait: 0.5, expiry: 30.seconds) do
      return if reservation.reload.ended?

      players_to_whitelist = reservation.reservation_players.where(whitelisted: [ false, nil ])
      return if players_to_whitelist.empty?

      players = players_to_whitelist.filter_map do |rp|
        [ rp.steam_uid, T.must(rp.ip) ] if T.unsafe(rp.duplicates).whitelisted.none?
      end

      server.mitigation_ssh_exec(HostFirewall.allow_command(port: server.port.to_s, players: players), log_stderr: true) if players.any?

      players_to_whitelist.update_all(whitelisted: true) # rubocop:disable Rails/SkipsModelValidations
    end
  end
end
