# typed: true
# frozen_string_literal: true

require "open3"

class CloudServer < RemoteServer
  extend T::Sig
  include SshExecution

  CLOUD_STATUSES = %w[provisioning ssh_ready ready warming warm destroyed].freeze
  POOL_STATUSES = %w[warming warm].freeze
  SSH_KEY_BITS = 4096
  validates :cloud_status, inclusion: { in: CLOUD_STATUSES }, allow_nil: true

  belongs_to :cloud_reservation, class_name: "Reservation", optional: true

  serialize :cloud_ssh_key, coder: CloudSshKeyCoder

  scope :pooled, -> { where(cloud_status: POOL_STATUSES) }

  sig { returns(T::Boolean) }
  def pooled?
    cloud_status.in?(POOL_STATUSES)
  end

  sig { returns(T::Boolean) }
  def claimed_from_pool?
    cloud_status == "ssh_ready" && cloud_provider_id.to_s.end_with?(":#{CloudProvider::DockerContainerProvider::POOL_CONTAINER_PREFIX}#{id}")
  end

  sig { void }
  def write_warm_pool_configuration
    write_configuration(server_config_file("first_map.txt"), WarmPool::IDLE_MAP)
    write_configuration(server_config_file("reservation.cfg"), %(sv_password "#{SecureRandom.hex(8)}"\n))
  end

  sig { returns(T.nilable(DockerHost)) }
  def docker_host
    return nil unless cloud_provider == "remote_docker" && cloud_location.present?

    @docker_host ||= DockerHost.find_by(id: cloud_location)
  end

  sig { returns(T.nilable(String)) }
  def host_hostname
    docker_host&.hostname || ip
  end

  # The place the user picked, for showing back to them. cloud_location is an
  # internal code (a DockerHost id for remote_docker), never show that.
  sig { returns(String) }
  def location_label
    docker_host&.city.presence || location&.name.presence || cloud_location.to_s
  end

  sig { returns(T.nilable(String)) }
  def public_ip
    return super if sdr?

    host_hostname
  end

  sig { override.returns(T.nilable(Net::SSH::Connection::Session)) }
  def ssh
    raise "Cannot SSH to cloud server #{id}: no IP assigned yet (#{ip})" if ip.blank? || ip == "0.0.0.0"

    @ssh ||= Net::SSH.start(ip, "tf2",
      port: cloud_ssh_port || 22,
      key_data: cloud_ssh_private_keys,
      keys_only: true,
      non_interactive: true,
      verify_host_key: cloud_host_key_verifier,
      timeout: 5,
      keepalive: true,
      keepalive_interval: 5,
      keepalive_maxcount: 2,
      bind_address: "0.0.0.0",
      config: false)
  end

  sig { returns(T::Boolean) }
  def supports_mitigations?
    # The firewall rules drop unknown UDP, which on a LAN only locks players out.
    !LAN_MODE
  end

  sig { override.returns(T::Boolean) }
  def cloud?
    true
  end

  sig { override.returns(T::Boolean) }
  def ssh_based?
    true
  end

  sig { params(command: String, log_stderr: T::Boolean).returns(String) }
  def mitigation_ssh_exec(command, log_stderr: false)
    case cloud_provider
    when "docker"
      out, err, = Open3.capture3(command)
      logger.info "STDERR while executing #{command}:\n#{err}" if log_stderr && err.present?
      out
    when "remote_docker"
      out = []
      err = []
      DockerHost.find(T.must(cloud_location)).with_ssh do |ssh|
        ssh.exec!(command) do |_channel, stream, data|
          out << data if stream == :stdout
          err << data if stream == :stderr
        end
      end
      logger.info "SSH STDERR while executing #{command}:\n#{err.join}" if log_stderr && err.any?
      out.join
    else
      ssh_exec(command, log_stderr: log_stderr)
    end
  end

  sig { returns(T::Boolean) }
  def outdated?
    false
  end

  sig { returns(CloudProvider::Base) }
  def provider
    @provider ||= CloudProvider.for(T.must(cloud_provider))
  end

  sig { override.params(reservation: Reservation).returns(T.nilable(T::Boolean)) }
  def write_first_map(reservation)
    first_map = reservation.first_map.presence || "ctf_turbine"
    write_configuration(server_config_file("first_map.txt"), first_map)
  end

  sig { params(reservation: Reservation).returns(T.nilable(T::Hash[Symbol, T.untyped])) }
  def provision_estimate(reservation)
    phases = provider.provision_phases

    if reservation.provisioned?
      return cloud_status == "destroyed" ? nil : { phases: phases, completed: true }
    end

    return unless cloud_created_at.present?
    return if cloud_status == "destroyed"

    current_phase, phase_started_at = cloud_current_phase(reservation)
    result = {
      phases: phases,
      current_phase: current_phase,
      phase_started_at: phase_started_at
    }
    if current_phase == "creating_vm"
      vm_status = reservation.reservation_statuses.find_by("status LIKE 'Creating server (%'")
      result[:vm_progress] = vm_status.status.to_s[/\((\d+)%\)/, 1]&.to_i if vm_status
    end
    result
  end

  sig { void }
  def mark_destroyed!
    update!(cloud_status: "destroyed", cloud_destroyed_at: Time.current, active: false, cloud_ssh_key: nil)
  end

  sig { params(files: T::Array[String], destination: String).returns(T.nilable(T::Boolean)) }
  def copy_to_server(files, destination)
    super
  ensure
    remove_scp_files
  end

  sig { params(files: T::Array[String], destination: String).returns(T.nilable(T::Boolean)) }
  def copy_from_server(files, destination)
    super
  ensure
    remove_scp_files
  end

  sig { void }
  def mark_ready!
    updated = self.class.where(id: id).where.not(cloud_status: "destroyed").update_all(cloud_status: "ready", active: true)
    return unless updated > 0

    reload
    broadcast_reservation_status
  end

  sig { void }
  def broadcast_reservation_status
    reservation = Reservation.find_by(id: cloud_reservation_id)
    return unless reservation

    BetaBroadcast.replace reservation,
      target: "reservation_status_message_#{reservation.id}",
      partial: "reservations/status",
      locals: { reservation: reservation }
    reservation.broadcast_connect_info
  end

  sig { params(reservation: Reservation).returns(T.nilable(T::Hash[Symbol, T.untyped])) }
  def end_estimate(reservation)
    return if !reservation.provisioned?

    super
  end

  sig { params(reservation: Reservation).void }
  def end_reservation(reservation)
    reservation.reload
    return if reservation.ended?

    unless reservation.provisioned? && cloud_status != "destroyed"
      reservation.status_update("Cancelling cloud server")
      return
    end

    # Skip remove_configuration, disable_plugins, disable_demos_tf, restore_rgl_base_cfg
    # — the container is destroyed after cleanup, so there's no point cleaning up configs.
    rcon_exec("sv_logflush 1; tv_stoprecord; kickall Reservation ended, every player can download the STV demo at https://#{SITE_HOST}")
    sleep 1 if Rails.env.production?

    move_files_to_temp_directory(reservation)

    # Don't restart — killing srcds stops the container and prevents the
    # ReservationCleanupWorker from downloading logs/demos via SSH.
    # CloudServerDestroyWorker (scheduled by the cleanup worker) handles destruction.
    rcon_disconnect
  rescue *SshExecution::SSH_RECOVERABLE_ERRORS => e
    Rails.logger.warn("CloudServer#end_reservation: SSH error for server #{id} (#{ip}:#{cloud_ssh_port}), server likely already destroyed: #{e.class}: #{e.message}")
    reservation.status_update("Cloud server unreachable, skipping cleanup")
  end

  sig { params(cloud_provider: String, cloud_location: T.untyped).returns(Integer) }
  def self.next_available_port_for(cloud_provider, cloud_location)
    start_port = if cloud_provider == "remote_docker"
      T.must(DockerHost.find(cloud_location).start_port)
    else
      27015
    end
    used_ports = where(cloud_provider: cloud_provider, cloud_location: cloud_location)
      .where.not(cloud_status: "destroyed")
      .pluck(:port).map(&:to_i).to_set
    port = start_port
    port += 10 while used_ports.include?(port)
    port
  end

  sig { returns(Integer) }
  def self.next_available_docker_port
    next_available_port_for("docker", "local")
  end

  sig { params(provider_name: String, location_code: String, rcon: String).returns(CloudServer) }
  def self.build_for_location(provider_name, location_code, rcon:)
    provider_class = CloudProvider::PROVIDERS[provider_name]
    raise ArgumentError, "Unknown provider: #{provider_name}" unless provider_class

    if provider_name == "remote_docker"
      docker_host = DockerHost.find(location_code)
      location = docker_host.location
      location_name = docker_host.city
    else
      location_info = provider_class.locations[location_code]
      raise ArgumentError, "Unknown location: #{location_code}" unless location_info

      location = Location.find_or_create_by!(name: "#{location_info[:name]}, #{location_info[:country]}") do |l|
        l.flag = location_info[:flag]
      end
      location_name = location_info[:name]
    end

    if provider_name.in?(%w[docker remote_docker])
      game_port = next_available_port_for(provider_name, location_code)
      start_port = provider_name == "remote_docker" ? T.must(T.must(docker_host).start_port) : 27015
      ssh_port = 22000 + (game_port - 27015) / 10
    else
      game_port = 27015
      ssh_port = 2222
    end

    attrs = {
      name: "#{location_name} (#{provider_name == "remote_docker" ? T.must(docker_host).hostname : provider_name.titleize})",
      ip: provider_name == "remote_docker" ? T.must(docker_host).ip : "0.0.0.0",
      port: game_port.to_s,
      path: "/home/tf2/hlserver/tf2",
      rcon: rcon,
      active: false,
      cloud_provider: provider_name,
      cloud_status: "provisioning",
      cloud_location: location_code,
      cloud_ssh_port: ssh_port,
      cloud_callback_token: SecureRandom.hex(32),
      cloud_ssh_key: OpenSSL::PKey::RSA.new(SSH_KEY_BITS).to_pem,
      location: location
    }

    if provider_name == "remote_docker" && T.must(docker_host).latitude && T.must(docker_host).longitude
      attrs[:latitude] = T.must(docker_host).latitude
      attrs[:longitude] = T.must(docker_host).longitude
    end

    new(attrs)
  end

  sig { returns(T::Array[String]) }
  def self.ssh_private_keys
    %i[ssh_private_key ssh_private_key_previous].filter_map { |name| Rails.application.credentials.dig(:cloud_servers, name).presence }
  end

  sig { returns(String) }
  def cloud_ssh_public_key
    key = Net::SSH::KeyFactory.load_data_private_key(cloud_ssh_key.presence || cloud_ssh_private_key)
    "#{key.ssh_type} #{[ key.to_blob ].pack('m0')}"
  end

  private

  sig { params(reservation: Reservation).returns([ String, ActiveSupport::TimeWithZone ]) }
  def cloud_current_phase(reservation)
    if cloud_status == "ready"
      tf2_port_open = reservation.reservation_statuses.find_by("status LIKE 'TF2 port open%'")
      started_at = if tf2_port_open
        T.cast(tf2_port_open.created_at, ActiveSupport::TimeWithZone)
      else
        T.must(cloud_ssh_ready_at || cloud_created_at)
      end
      [ "starting_tf2", started_at ]
    elsif cloud_ssh_ready_at.present?
      configs_sent = reservation.reservation_statuses.find_by("status LIKE 'Config files sent%'")
      if configs_sent
        [ "booting_tf2", T.cast(configs_sent.created_at, ActiveSupport::TimeWithZone) ]
      else
        [ "configuring", T.must(cloud_ssh_ready_at) ]
      end
    elsif cloud_vm_running_at.present?
      [ "booting", T.must(cloud_vm_running_at) ]
    else
      [ "creating_vm", T.must(cloud_created_at) ]
    end
  end

  sig { returns(T::Array[String]) }
  def cloud_ssh_private_keys
    return [ T.must(cloud_ssh_key) ] if cloud_ssh_key.present?

    [ cloud_ssh_private_key, Rails.application.credentials.dig(:cloud_servers, :ssh_private_key_previous) ].compact_blank
  end

  sig { returns(String) }
  def cloud_ssh_private_key
    cloud_ssh_private_key_from_file ||
      Rails.application.credentials.dig(:cloud_servers, :ssh_private_key)
  end

  sig { returns(T.nilable(String)) }
  def cloud_ssh_private_key_from_file
    path = Rails.root.join("tmp", "cloud_ssh_key")
    File.read(path) if File.exist?(path)
  end

  sig { override.returns(String) }
  def scp_command
    key_flags = cloud_ssh_key_files.map { |f| "-i #{f}" }.join(" ")
    ssh_port = cloud_ssh_port || 22
    "scp -4 -O -T -P #{ssh_port} -l 200000 #{key_flags} #{scp_host_key_flags} -o BatchMode=yes -o ConnectTimeout=5 -o ServerAliveInterval=5 -o ServerAliveCountMax=2"
  end

  sig { override.returns(String) }
  def scp_target
    "tf2@#{ip}"
  end

  sig { override.params(block: T.untyped).returns(T.untyped) }
  def sftp_start(&block)
    raise "Cannot SFTP to cloud server #{id}: no IP assigned yet (#{ip})" if ip.blank? || ip == "0.0.0.0"

    Net::SFTP.start(ip, "tf2", port: cloud_ssh_port || 22, key_data: cloud_ssh_private_keys, keys_only: true, non_interactive: true, verify_host_key: cloud_host_key_verifier, timeout: 5, bind_address: "0.0.0.0", config: false, &block)
  end

  sig { returns(T.any(Symbol, PinnedHostKeyVerifier)) }
  def cloud_host_key_verifier
    return PinnedHostKeyVerifier.new(T.must(cloud_ssh_host_key)) if cloud_ssh_host_key.present?

    refuse_unknown_host_key! if cloud_ssh_key.present?
    :never
  end

  sig { returns(String) }
  def scp_host_key_flags
    if cloud_ssh_host_key.blank?
      refuse_unknown_host_key! if cloud_ssh_key.present?
      return "-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"
    end

    @cloud_known_hosts_file ||= Tempfile.new("cloud_known_hosts").tap do |f|
      ssh_port = cloud_ssh_port || 22
      f.write("#{ssh_port == 22 ? ip : "[#{ip}]:#{ssh_port}"} #{cloud_ssh_host_key}\n")
      f.close
    end
    "-o StrictHostKeyChecking=yes -o UserKnownHostsFile=#{@cloud_known_hosts_file.path} -o GlobalKnownHostsFile=/dev/null"
  end

  sig { returns(T.noreturn) }
  def refuse_unknown_host_key!
    raise Net::SSH::HostKeyUnknown, "cloud server #{id} has not reported its ssh host key"
  end

  sig { void }
  def remove_scp_files
    Array(@cloud_ssh_key_tempfiles).each(&:close!)
    @cloud_known_hosts_file&.close!
    @cloud_ssh_key_tempfiles = nil
    @cloud_known_hosts_file = nil
  end

  sig { returns(T::Array[String]) }
  def cloud_ssh_key_files
    @cloud_ssh_key_tempfiles ||= cloud_ssh_private_keys.map do |key|
      f = Tempfile.new("cloud_ssh_key")
      f.write(key)
      f.chmod(0o600)
      f.close
      f
    end
    @cloud_ssh_key_tempfiles.map { |f| T.must(f.path) }
  end
end
