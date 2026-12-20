# typed: true
# frozen_string_literal: true

class CronWorker
  include Sidekiq::Worker
  sidekiq_options retry: false, queue: "priority"

  def perform
    ActiveLogsecrets.publish
    end_past_reservations
    provision_cloud_servers
    maintain_warm_pool
    start_active_reservations
    check_active_reservations
    check_inactive_servers
    update_servers_page
    broadcast_players_update
  end

  def end_past_reservations
    enqueue_reservation_transitions(unended_past_normal_reservations.pluck(:id), "end")
    end_past_cloud_reservations
  end

  def unended_past_normal_reservations
    unended_past_reservations.where(end_instantly: false)
  end

  def unended_past_reservations
    Reservation.where(ends_at: ...Time.current).where(provisioned: true, ended: false)
  end

  def end_past_cloud_reservations
    ids = Reservation.joins(:server)
                     .where(ends_at: ...Time.current, ended: false, provisioned: false)
                     .where(servers: { type: "CloudServer" })
                     .where.not(servers: { cloud_status: "destroyed" })
                     .pluck(:id)
    enqueue_reservation_transitions(ids, "end")
  end

  def provision_cloud_servers
    unprovisioned = CloudServer.where(cloud_status: "provisioning", cloud_provider_id: nil)

    # Cloud VMs (Hetzner/Vultr) need 5 minutes lead time
    unprovisioned.where.not(cloud_provider: "remote_docker")
                 .joins(:cloud_reservation)
                 .where(cloud_reservation: { starts_at: ..5.minutes.from_now })
                 .find_each { |cs| CloudServerProvisionWorker.perform_async(cs.id) }

    # Remote Docker containers start fast, no lead time needed
    unprovisioned.where(cloud_provider: "remote_docker")
                 .joins(:cloud_reservation)
                 .where(cloud_reservation: { starts_at: ..Time.current })
                 .find_each { |cs| CloudServerProvisionWorker.perform_async(cs.id) }
  end

  def maintain_warm_pool
    CloudServer.pooled.pluck(:id).each { |id| WarmPoolWorker.perform_async("check", id) }
    return unless WarmPool.size.positive?

    DockerHost.active.pluck(:id).each { |id| WarmPoolWorker.perform_async("fill", id) }
  end

  def start_active_reservations
    unstarted_now_reservations = now_reservations.where(provisioned: false, start_instantly: false)
    enqueue_reservation_transitions(unstarted_now_reservations.pluck(:id), "start")
  end

  def now_reservations
    Reservation.current
  end

  def enqueue_reservation_transitions(reservation_ids, action)
    return if reservation_ids.empty?

    ReservationTransitionWorker.perform_bulk(reservation_ids.map { |id| [ id, action ] })
  end

  def check_active_reservations
    unended_now_reservations      = now_reservations.where(ended: false)
    provisioned_now_reservations  = unended_now_reservations.where(provisioned: true)
    ActiveReservationsCheckerWorker.perform_async(provisioned_now_reservations.pluck(:id))
  end

  def check_inactive_servers
    inactive_servers = Server.active.where.not(id: now_reservations.pluck(:server_id))
    InactiveServersCheckerWorker.perform_async(inactive_servers.pluck(:id))
  end

  def update_servers_page
    UpdateServerPageWorker.perform_in(5.seconds)
  end

  def broadcast_players_update
    CurrentPlayersService.expire_cache
    servers_with_players = CurrentPlayersService.all_servers_with_current_players
    distance_unit = CurrentPlayersService.distance_unit_for_region

    # Broadcast to regular users
    BetaBroadcast.replace(
      "players",
      target: "players-content",
      partial: "players/players_content",
      locals: {
        servers_with_players: servers_with_players,
        distance_unit: distance_unit
      }
    )

    # Broadcast to admin users
    BetaBroadcast.replace(
      "admin-players",
      target: "admin-players-content",
      partial: "players/admin_players_content",
      locals: {
        servers_with_players: servers_with_players,
        distance_unit: distance_unit
      }
    )
  end
end
