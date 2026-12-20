# typed: true
# frozen_string_literal: true

class WarmPool
  extend T::Sig

  IDLE_MAP = "ctf_turbine"
  DEFAULT_SIZE = 1
  MAX_AGE = 12.hours
  # the container starts without its config after 5 minutes
  MAX_WARMING_TIME = 3.minutes
  PREPARE_RETRY_AFTER = 30.seconds
  CAPACITY_HORIZON = 10.minutes
  MAX_FAILURES = 2

  sig { returns(Integer) }
  def self.size
    (SiteSetting.get("warm_pool_size") || DEFAULT_SIZE).to_i
  end

  sig { params(docker_host: DockerHost).returns(T.untyped) }
  def self.rows(docker_host)
    CloudServer.pooled.where(cloud_provider: "remote_docker", cloud_location: docker_host.id.to_s)
  end

  sig { params(docker_host: DockerHost).void }
  def self.fill(docker_host)
    return unless docker_host.active? && size.positive? && !DockerImageReadiness.stale?

    $lock.synchronize(DockerHostReservationCreator.lock_key(docker_host.id), retries: 5, initial_wait: 0.1, expiry: 30) do
      pooled = rows(docker_host).count
      next if pooled >= size || reserved(docker_host) + pooled >= (docker_host.max_containers || 4)

      cloud_server = CloudServer.build_for_location("remote_docker", docker_host.id.to_s, rcon: SecureRandom.hex(8))
      cloud_server.cloud_status = "warming"
      cloud_server.save!
      CloudServerProvisionWorker.perform_async(cloud_server.id)
    end
  rescue RemoteLock::Error
    nil
  end

  sig { params(cloud_server: CloudServer).void }
  def self.prepare(cloud_server)
    return unless cloud_server.cloud_status == "warming"

    cloud_server.write_warm_pool_configuration
  end

  sig { params(cloud_server: CloudServer).void }
  def self.check(cloud_server)
    return unless cloud_server.pooled?

    docker_host = cloud_server.docker_host
    return destroy(cloud_server) if docker_host.nil? || !docker_host.active? || surplus?(docker_host) || T.must(cloud_server.created_at) < MAX_AGE.ago

    if healthy?(cloud_server)
      Rails.cache.delete(failures_key(cloud_server))
      CloudServer.where(id: cloud_server.id, cloud_status: "warming").update_all(cloud_status: "warm")
    elsif cloud_server.cloud_status == "warming"
      return destroy(cloud_server) if T.must(cloud_server.created_at) < MAX_WARMING_TIME.ago

      prepare(cloud_server) if cloud_server.cloud_ssh_ready_at&.<(PREPARE_RETRY_AFTER.ago)
    elsif Rails.cache.increment(failures_key(cloud_server), 1, expires_in: 10.minutes).to_i >= MAX_FAILURES
      destroy(cloud_server)
    end
  end

  sig { params(cloud_server: CloudServer).returns(T::Boolean) }
  def self.healthy?(cloud_server)
    status = cloud_server.rcon_exec("status").to_s
    cloud_server.rcon_disconnect
    return false unless status.match?(/^map\s*: #{IDLE_MAP} /)

    latest = Server.latest_version
    latest.nil? || status[/^version\s*: (\d+)/, 1].to_i == latest
  rescue SteamCondenser::Error, Errno::ECONNREFUSED, Errno::EHOSTUNREACH, Errno::ETIMEDOUT
    false
  end

  sig { params(docker_host: DockerHost).returns(T.nilable(CloudServer)) }
  def self.claim(docker_host)
    rows(docker_host).where(cloud_status: "warm").order(:id).each do |cloud_server|
      claimed = CloudServer.where(id: cloud_server.id, cloud_status: "warm")
        .update_all(cloud_status: "ssh_ready", cloud_created_at: Time.current, cloud_ssh_ready_at: Time.current)
      return cloud_server.reload if claimed == 1
    end
    nil
  end

  sig { params(cloud_server: CloudServer).void }
  def self.release(cloud_server)
    cloud_server.update!(cloud_status: "warm", cloud_reservation_id: nil)
  end

  sig { params(cloud_server: CloudServer, reservation: Reservation).void }
  def self.start_cold(cloud_server, reservation)
    provider_id = T.must(cloud_server.cloud_provider_id)
    raise "Could not remove warm container #{provider_id}" unless cloud_server.provider.destroy_server(provider_id)

    cloud_server.update!(cloud_provider_id: nil, cloud_status: "provisioning", cloud_ssh_ready_at: nil, cloud_ssh_host_key: nil, rcon: reservation.rcon)
    CloudServerProvisionWorker.perform_async(cloud_server.id)
  end

  sig { params(docker_host: DockerHost).void }
  def self.trim(docker_host)
    rows(docker_host).order(id: :desc).each do |cloud_server|
      break unless surplus?(docker_host)

      destroy(cloud_server)
    end
  end

  sig { params(docker_host: DockerHost).void }
  def self.drain(docker_host)
    rows(docker_host).each { |cloud_server| destroy(cloud_server) }
  end

  sig { params(docker_host: DockerHost).returns(T::Boolean) }
  def self.surplus?(docker_host)
    pooled = rows(docker_host).count
    pooled > size || reserved(docker_host) + pooled > (docker_host.max_containers || 4)
  end
  private_class_method :surplus?

  sig { params(docker_host: DockerHost).returns(Integer) }
  def self.reserved(docker_host)
    docker_host.container_count_during(Time.current, CAPACITY_HORIZON.from_now)
  end
  private_class_method :reserved

  sig { params(cloud_server: CloudServer).void }
  def self.destroy(cloud_server)
    destroyed = CloudServer.pooled.where(id: cloud_server.id).update_all(cloud_status: "destroyed")
    CloudServerDestroyWorker.perform_async(cloud_server.id) if destroyed == 1
  end
  private_class_method :destroy

  sig { params(cloud_server: CloudServer).returns(String) }
  def self.failures_key(cloud_server)
    "warm_pool_failures:#{cloud_server.id}"
  end
  private_class_method :failures_key
end
