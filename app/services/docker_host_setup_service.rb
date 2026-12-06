# typed: true
# frozen_string_literal: true

require "base64"

class DockerHostSetupService
  extend T::Sig

  DOCKER_IMAGE = "serveme/tf2-cloud-server:latest"
  CADDY_IMAGE = "serveme/caddy-cloudflare:latest"
  WEBSOCKET_ECHO_IMAGE = "serveme/websocket-echo:latest"

  # Set to e.g. "5:27.5.1-1~ubuntu.24.04~noble" to lock the docker-ce
  # package; empty string tracks the apt repo's current.
  DOCKER_CE_VERSION = ""

  COMPOSE_DIR = "/opt/serveme-host"

  PROVISIONED_STATUSES = %w[provisioned ssl_verified ready].freeze

  sig { returns(DockerHost) }
  attr_reader :docker_host

  sig { params(docker_host: DockerHost).void }
  def initialize(docker_host)
    @docker_host = docker_host
  end

  sig { returns(T::Hash[Symbol, T.untyped]) }
  def create_vm
    raise "No cloud provider configured" unless docker_host.provider?
    raise "VM already created" if docker_host.provider_server_id.present?

    provider = cloud_provider
    host_key = OpenSSL::PKey::RSA.new(CloudServer::SSH_KEY_BITS)
    server_id, ip = provider.create_bare_server(
      name: "docker-host-#{docker_host.hostname.tr('.', '-')}",
      location: T.must(docker_host.provider_location),
      user_data: PinnedHostKeyVerifier.cloud_config(host_key)
    )

    docker_host.update!(provider_server_id: server_id, ip: ip, ssh_host_key: PinnedHostKeyVerifier.public_key(host_key))
    wait_for_ssh(ip)
    docker_host.update!(setup_status: "vm_created")
    { success: true, message: "#{T.must(docker_host.provider).capitalize} VM created (#{ip}) in #{docker_host.provider_location}" }
  rescue StandardError => e
    { success: false, message: "VM creation failed: #{e.message}" }
  end

  sig { returns(T::Hash[Symbol, T.untyped]) }
  def check_dns
    if docker_host.serveme_hostname?
      configure_cloudflare_dns
    else
      verify_external_dns
    end
  end

  sig { returns(T::Hash[Symbol, T.untyped]) }
  def check_ssh
    ssh_to_host do |ssh|
      hostname = ssh.exec!("hostname").to_s.strip
      record_early_status("ssh_verified")
      { success: true, message: "SSH connection successful (hostname: #{hostname})" }
    end
  rescue Net::SSH::AuthenticationFailed, Errno::ECONNREFUSED, Errno::ETIMEDOUT, SocketError, StandardError => e
    { success: false, message: "SSH connection failed: #{e.message}" }
  end

  sig { returns(T::Hash[Symbol, T.untyped]) }
  def provision_host
    ssh_to_host do |ssh|
      provisioned = T.let(false, T::Boolean)
      run_script(ssh, "install_prerequisites", install_prerequisites_script)
      run_script(ssh, "harden_network", harden_network_script)
      run_script(ssh, "install_docker", install_docker_script)
      run_script(ssh, "install_seccomp_profile", install_seccomp_profile_script)
      run_script(ssh, "setup_app_user", setup_app_user_script)
      run_script(ssh, "install_compose_services", install_compose_services_script)
      run_script(ssh, "revoke_root_key", revoke_root_key_script) if docker_host.provider?
      docker_host.update!(setup_status: "provisioned")
      provisioned = true
      { success: true, message: "Host provisioned successfully" }
    ensure
      remove_bootstrap_grant(ssh) unless provisioned
    end
  rescue StandardError => e
    { success: false, message: "Provisioning failed: #{e.message}" }
  end

  sig { returns(T::Hash[Symbol, T.untyped]) }
  def check_ssl
    attempts = docker_host.provider? ? 12 : 1
    last_error = T.let(nil, T.nilable(StandardError))
    attempts.times do |attempt|
      uri = URI("https://#{docker_host.hostname}/ping")
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = true
      http.open_timeout = 5
      http.read_timeout = 5

      http.request(Net::HTTP::Get.new(uri))
      docker_host.update!(setup_status: "ssl_verified")
      return { success: true, message: "SSL certificate is valid and HTTPS is working" }
    rescue StandardError => e
      last_error = e
      sleep 10 if attempt < attempts - 1
    end
    { success: false, message: "SSL check failed: #{last_error&.message}" }
  end

  sig { returns(T::Hash[Symbol, T.untyped]) }
  def pull_image
    ssh_to_host do |ssh|
      output = run_container_helper(ssh, "pull", fallback: "docker pull #{DOCKER_IMAGE}")
      raise output.strip if HostHelper.refused?(output)

      run_container_helper(ssh, "prune", fallback: "docker image prune -f")
      image_check = run_container_helper(ssh, "has-image", fallback: "docker image inspect #{DOCKER_IMAGE} > /dev/null 2>&1 && echo EXISTS")
      raise "Image not found after pull. Output: #{output.strip.lines.last}" unless image_check.include?("EXISTS")

      docker_host.update!(setup_status: "ready")
      { success: true, message: "Docker image pulled successfully" }
    end
  rescue StandardError => e
    { success: false, message: "Image pull failed: #{e.message}" }
  end

  private

  sig { returns(CloudProvider::Base) }
  def cloud_provider
    case docker_host.provider
    when "hetzner" then CloudProvider::Hetzner.new
    when "vultr" then CloudProvider::Vultr.new
    else raise "Unknown provider: #{docker_host.provider}"
    end
  end

  sig { returns(T::Hash[Symbol, T.untyped]) }
  def configure_cloudflare_dns
    dns_service = CloudflareDnsService.new
    if dns_service.record_exists?(docker_host.hostname)
      dns_service.update_a_record(docker_host.hostname, docker_host.ip)
      record_early_status("dns_configured")
      { success: true, message: "DNS record updated in Cloudflare" }
    else
      dns_service.create_a_record(docker_host.hostname, docker_host.ip)
      record_early_status("dns_configured")
      { success: true, message: "DNS record created in Cloudflare" }
    end
  rescue CloudflareDnsService::Error => e
    { success: false, message: "Cloudflare API error: #{e.message}" }
  end

  sig { returns(T::Hash[Symbol, T.untyped]) }
  def verify_external_dns
    resolved_ip = Resolv.getaddress(docker_host.hostname)
    if resolved_ip == docker_host.ip
      record_early_status("dns_configured")
      { success: true, message: "DNS resolves correctly to #{docker_host.ip}" }
    else
      { success: false, message: "DNS for #{docker_host.hostname} resolves to #{resolved_ip}, expected #{docker_host.ip}" }
    end
  rescue Resolv::ResolvError
    { success: false, message: "DNS for #{docker_host.hostname} does not resolve. Please create an A record pointing to #{docker_host.ip}" }
  end

  sig { params(ip: String, attempts: Integer, delay: Integer).void }
  def wait_for_ssh(ip, attempts: 30, delay: 5)
    attempts.times do
      TCPSocket.new(ip, 22).close
      return
    rescue Errno::ECONNREFUSED, Errno::ETIMEDOUT, SocketError
      sleep delay
    end
    raise "SSH port not reachable on #{ip} after #{attempts * delay}s"
  end

  sig { params(block: T.proc.params(ssh: T.untyped).returns(T.untyped)).returns(T.untyped) }
  def ssh_to_host(&block)
    if docker_host.provider?
      # Hetzner pre-installs the cloud key on root only; provision_host creates
      # docker_host.ssh_user and then removes the key from root.
      user = provisioned? ? docker_host.ssh_user : "root"
      docker_host.with_ssh(user: user, host: docker_host.ip, &block)
    else
      docker_host.with_ssh(&block)
    end
  end

  sig { returns(T::Boolean) }
  def provisioned?
    PROVISIONED_STATUSES.include?(docker_host.setup_status)
  end

  # Going back would make ssh_to_host try root on a provider host again
  sig { params(status: String).void }
  def record_early_status(status)
    docker_host.update!(setup_status: status) unless docker_host.provider? && provisioned?
  end

  sig { params(ssh: T.untyped, verb: String, fallback: String).returns(String) }
  def run_container_helper(ssh, verb, fallback:)
    ssh.exec!(HostHelper.command(HostHelper::CONTAINER, [ verb ], fallback: fallback)).to_s
  end

  sig { params(ssh: T.untyped).void }
  def remove_bootstrap_grant(ssh)
    output, exit_status = ssh_exec_with_status(ssh, "sudo -n rm -f /etc/sudoers.d/serveme-bootstrap 2>&1")
    Rails.logger.warn "DockerHostSetupService[#{docker_host.hostname}] bootstrap grant not removed: #{output.strip}" unless exit_status == 0
  rescue StandardError => e
    Rails.logger.warn "DockerHostSetupService[#{docker_host.hostname}] bootstrap grant not removed: #{e.class}: #{e.message}"
  end

  # Raises on non-zero exit so a failed step doesn't silently let the next
  # one run — `ssh.exec!` discarded exit codes and used to mask failures.
  sig { params(ssh: T.untyped, step: String, script: String).returns(String) }
  def run_script(ssh, step, script)
    cmd = "sudo bash -c #{Shellwords.shellescape(script)} 2>&1"
    output, exit_status = ssh_exec_with_status(ssh, cmd)

    success = exit_status == 0
    docker_host.setup_logs.create!(step: step, success: success, output: output, exit_status: exit_status) if docker_host.persisted?
    Rails.logger.info "DockerHostSetupService[#{docker_host.hostname}] #{step}: exit=#{exit_status}, last=#{output.lines.last&.strip}"
    raise "#{step} failed (exit #{exit_status}). Last line: #{output.lines.last&.strip}" unless success
    output
  end

  sig { params(ssh: T.untyped, cmd: String).returns([ String, T.nilable(Integer) ]) }
  def ssh_exec_with_status(ssh, cmd)
    output = +""
    exit_status = T.let(nil, T.nilable(Integer))
    channel = ssh.open_channel do |ch|
      ch.exec(cmd) do |c, ok|
        raise "ssh exec failed" unless ok
        c.on_data { |_, data| output << data }
        c.on_extended_data { |_, _, data| output << data }
        c.on_request("exit-status") { |_, data| exit_status = data.read_long }
      end
    end
    channel.wait
    [ output, exit_status ]
  end

  sig { returns(String) }
  def install_prerequisites_script
    start_port = T.must(docker_host.start_port)
    end_port = docker_host.port_range_end
    <<~BASH
      set -e
      export DEBIAN_FRONTEND=noninteractive
      missing=()
      for pkg in curl ca-certificates gnupg mtr-tiny; do
        dpkg -s "$pkg" >/dev/null 2>&1 || missing+=("$pkg")
      done
      if [ ${#missing[@]} -gt 0 ]; then
        apt-get update -qq
        apt-get install -y -qq "${missing[@]}"
      fi
      if command -v ufw >/dev/null && ufw status | grep -q "Status: active"; then
        ufw allow 80/tcp
        ufw allow 443/tcp
        ufw allow #{start_port}:#{end_port}/tcp
        ufw allow #{start_port}:#{end_port}/udp
      fi
    BASH
  end

  sig { returns(String) }
  def harden_network_script
    notrack_rule = "PREROUTING -p udp --dport #{T.must(docker_host.start_port)}:#{docker_host.port_range_end} -j NOTRACK"
    sysctl_b64 = Base64.strict_encode64(<<~CONF)
      net.netfilter.nf_conntrack_max = 1048576
      net.netfilter.nf_conntrack_udp_timeout = 20
    CONF
    unit_b64 = Base64.strict_encode64(<<~UNIT)
      [Unit]
      Description=serveme always-on NOTRACK for game-server UDP ports
      After=network-online.target docker.service
      Wants=network-online.target

      [Service]
      Type=oneshot
      RemainAfterExit=yes
      ExecStart=/bin/sh -c 'iptables -w 5 -t raw -C #{notrack_rule} 2>/dev/null || iptables -w 5 -t raw -A #{notrack_rule}'

      [Install]
      WantedBy=multi-user.target
    UNIT
    slice_b64 = Base64.strict_encode64(GameContainerEgressFilter.slice_unit)
    egress_b64 = Base64.strict_encode64(GameContainerEgressFilter.script)
    egress_unit_b64 = Base64.strict_encode64(<<~UNIT)
      [Unit]
      Description=serveme game container egress filter
      Requires=#{GameContainerEgressFilter::SLICE}
      After=network-online.target docker.service #{GameContainerEgressFilter::SLICE}
      Wants=network-online.target

      [Service]
      Type=oneshot
      RemainAfterExit=yes
      ExecStart=#{GameContainerEgressFilter::SCRIPT_PATH}

      [Install]
      WantedBy=multi-user.target
    UNIT
    # Firewall reloads drop the rules; the units stay active.
    check_b64 = Base64.strict_encode64(<<~SH)
      #!/bin/sh
      iptables -w 5 -t raw -C #{notrack_rule} 2>/dev/null || systemctl restart serveme-notrack.service
      #{GameContainerEgressFilter::SCRIPT_PATH} check || systemctl restart #{GameContainerEgressFilter::UNIT}
    SH
    check_unit_b64 = Base64.strict_encode64(<<~UNIT)
      [Unit]
      Description=serveme re-apply missing firewall rules

      [Service]
      Type=oneshot
      ExecStart=/usr/local/sbin/serveme-firewall-check
    UNIT
    check_timer_b64 = Base64.strict_encode64(<<~UNIT)
      [Unit]
      Description=serveme re-apply missing firewall rules

      [Timer]
      OnBootSec=2min
      OnUnitActiveSec=5min

      [Install]
      WantedBy=timers.target
    UNIT
    filter_b64 = Base64.strict_encode64(SplitPacketFilter.script)
    filter_unit_b64 = Base64.strict_encode64(<<~UNIT)
      [Unit]
      Description=serveme drop malformed Source split packets
      After=network-online.target docker.service
      Wants=network-online.target

      [Service]
      Type=oneshot
      RemainAfterExit=yes
      ExecStart=/usr/local/sbin/serveme-splitpacket-filter

      [Install]
      WantedBy=multi-user.target
    UNIT
    <<~BASH
      set -e
      echo '#{sysctl_b64}' | base64 -d > /etc/sysctl.d/99-serveme-conntrack.conf
      modprobe nf_conntrack 2>/dev/null || true
      sysctl -p /etc/sysctl.d/99-serveme-conntrack.conf || true
      echo '#{unit_b64}' | base64 -d > /etc/systemd/system/serveme-notrack.service
      systemctl daemon-reload
      systemctl enable serveme-notrack.service
      # restart (not "enable --now") so re-provisioning a host whose
      # max_containers/start_port changed re-runs ExecStart and applies the
      # new range immediately — "start" on an already-active oneshot is a
      # no-op. The -C || -A inside ExecStart keeps the rule itself idempotent.
      systemctl restart serveme-notrack.service
      echo '#{filter_b64}' | base64 -d > /usr/local/sbin/serveme-splitpacket-filter
      chmod 755 /usr/local/sbin/serveme-splitpacket-filter
      echo '#{filter_unit_b64}' | base64 -d > /etc/systemd/system/serveme-splitpacket-filter.service
      systemctl daemon-reload
      systemctl enable serveme-splitpacket-filter.service
      systemctl restart serveme-splitpacket-filter.service
      echo '#{slice_b64}' | base64 -d > /etc/systemd/system/#{GameContainerEgressFilter::SLICE}
      echo '#{egress_b64}' | base64 -d > #{GameContainerEgressFilter::SCRIPT_PATH}
      chmod 755 #{GameContainerEgressFilter::SCRIPT_PATH}
      echo '#{egress_unit_b64}' | base64 -d > /etc/systemd/system/#{GameContainerEgressFilter::UNIT}
      systemctl daemon-reload
      systemctl enable #{GameContainerEgressFilter::UNIT}
      systemctl restart #{GameContainerEgressFilter::UNIT}
      echo '#{check_b64}' | base64 -d > /usr/local/sbin/serveme-firewall-check
      chmod 755 /usr/local/sbin/serveme-firewall-check
      echo '#{check_unit_b64}' | base64 -d > /etc/systemd/system/serveme-firewall-check.service
      echo '#{check_timer_b64}' | base64 -d > /etc/systemd/system/serveme-firewall-check.timer
      systemctl daemon-reload
      systemctl enable --now serveme-firewall-check.timer
    BASH
  end

  sig { returns(String) }
  def install_docker_script
    pin = DOCKER_CE_VERSION.empty? ? "" : "=#{DOCKER_CE_VERSION}"
    <<~BASH
      set -e
      export DEBIAN_FRONTEND=noninteractive
      if command -v docker >/dev/null && docker compose version >/dev/null 2>&1; then
        systemctl enable --now docker >/dev/null 2>&1 || true
        docker --version
        docker compose version
        exit 0
      fi
      . /etc/os-release
      case "$ID" in
        ubuntu) repo_path=ubuntu ;;
        debian) repo_path=debian ;;
        *) echo "Unsupported OS for Docker apt repo: $ID" >&2; exit 1 ;;
      esac
      install -m 0755 -d /etc/apt/keyrings
      curl -fsSL "https://download.docker.com/linux/$repo_path/gpg" \
        | gpg --batch --yes --dearmor -o /etc/apt/keyrings/docker.gpg
      chmod a+r /etc/apt/keyrings/docker.gpg
      arch="$(dpkg --print-architecture)"
      echo "deb [arch=$arch signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/$repo_path $VERSION_CODENAME stable" \
        > /etc/apt/sources.list.d/docker.list
      apt-get update -qq
      apt-get install -y -qq \
        docker-ce#{pin} docker-ce-cli#{pin} containerd.io \
        docker-buildx-plugin docker-compose-plugin
      systemctl enable --now docker >/dev/null 2>&1 || true
      docker --version
      docker compose version
    BASH
  end

  sig { returns(String) }
  def install_seccomp_profile_script
    profile_path = Rails.root.join("config/docker/seccomp-tf2.json")
    profile_b64 = Base64.strict_encode64(File.read(profile_path))
    <<~BASH
      set -e
      install -d -m 0755 /etc/docker
      echo '#{profile_b64}' | base64 -d > /etc/docker/seccomp-tf2.json
      chmod 0644 /etc/docker/seccomp-tf2.json
      # Sanity-check it parses
      python3 -c 'import json,sys; json.load(open("/etc/docker/seccomp-tf2.json"))' \
        2>/dev/null || jq empty /etc/docker/seccomp-tf2.json
    BASH
  end

  sig { returns(String) }
  def setup_app_user_script
    username = docker_host.ssh_user
    pub_key = local_ssh_public_key
    cloud_pub_key = cloud_ssh_public_key
    raise "No SSH public key found" unless pub_key

    <<~BASH
      set -e
      export DEBIAN_FRONTEND=noninteractive
      id #{username} &>/dev/null || useradd -m -s /bin/bash #{username}
      install -d -m 0700 -o #{username} -g #{username} /home/#{username}/.ssh
      auth_keys=/home/#{username}/.ssh/authorized_keys
      touch "$auth_keys"
      managed_keys=( '#{pub_key}' )
      #{"managed_keys+=( '#{cloud_pub_key}' )" if cloud_pub_key}
      for key in "${managed_keys[@]}"; do
        grep -qxF "$key" "$auth_keys" || echo "$key" >> "$auth_keys"
      done
      chmod 600 "$auth_keys"
      chown -R #{username}:#{username} /home/#{username}/.ssh
      #{HostHelperInstall.script(username)}
      rm -f /etc/sudoers.d/serveme-iptables
      if id -nG #{username} | tr ' ' '\\n' | grep -qx docker; then gpasswd -d #{username} docker; fi
    BASH
  end

  sig { returns(String) }
  def revoke_root_key_script
    blobs = CloudServer.ssh_private_keys.map { |key_data| public_key(key_data).split.last }
    raise "No cloud SSH key to remove from root" if blobs.empty?

    <<~BASH
      set -e
      auth_keys=/root/.ssh/authorized_keys
      grep -vF #{blobs.map { |blob| "-e '#{blob}'" }.join(' ')} "$auth_keys" > "$auth_keys.new" || [ $? -eq 1 ]
      chmod 600 "$auth_keys.new"
      mv -f "$auth_keys.new" "$auth_keys"
    BASH
  end

  sig { returns(String) }
  def install_compose_services_script
    compose_b64 = Base64.strict_encode64(compose_yml)
    caddyfile_drop = if docker_host.runs_caddy?
      caddyfile_b64 = Base64.strict_encode64(caddyfile_content)
      "echo '#{caddyfile_b64}' | base64 -d > #{COMPOSE_DIR}/Caddyfile"
    else
      "rm -f #{COMPOSE_DIR}/Caddyfile"
    end
    # Skip the nginx disable on hosts where it's load-bearing for the
    # regional web app (runs_caddy=false). Their nginx already terminates
    # TLS and proxies /ping → 127.0.0.1:8083 — exactly what the compose
    # websocket-echo binds.
    nginx_disable = docker_host.runs_caddy? ? "systemctl disable --now nginx.service 2>/dev/null || true" : ""
    <<~BASH
      set -e
      install -d -m 0755 #{COMPOSE_DIR}
      echo '#{compose_b64}' | base64 -d > #{COMPOSE_DIR}/docker-compose.yml
      #{caddyfile_drop}

      # Disable services from prior provisioning eras so they release
      # ports 80 / 443 / 8083 before compose claims them. All idempotent.
      rm -f #{COMPOSE_DIR}/.env
      #{nginx_disable}
      systemctl disable --now caddy.service 2>/dev/null || true
      systemctl disable --now certbot.timer certbot.service 2>/dev/null || true
      systemctl disable --now websocket-echo.service websocket-echo-server.service 2>/dev/null || true

      cd #{COMPOSE_DIR}
      docker compose pull 2>&1 || echo "[install_compose_services] pull failed; relying on local images"
      docker compose up -d --remove-orphans

      # Self-clean the operator's migration-time broad sudo grant. By the
      # time we're here every step that needed broad sudo has succeeded.
      rm -f /etc/sudoers.d/serveme-bootstrap
    BASH
  end

  sig { returns(String) }
  def compose_yml
    docker_host.runs_caddy? ? compose_yml_with_caddy : compose_yml_without_caddy
  end

  sig { returns(String) }
  def compose_yml_with_caddy
    <<~YAML
      services:
        caddy:
          image: #{CADDY_IMAGE}
          container_name: serveme-host-caddy
          network_mode: host
          restart: unless-stopped
          volumes:
            - ./Caddyfile:/etc/caddy/Caddyfile:ro
            - caddy_data:/data
            - caddy_config:/config
        websocket-echo:
          image: #{WEBSOCKET_ECHO_IMAGE}
          container_name: serveme-host-websocket-echo
          network_mode: host
          restart: unless-stopped
          environment:
            BIND_PORT: "8083"
            BIND_ADDRESS: "127.0.0.1"
      volumes:
        caddy_data:
        caddy_config:
    YAML
  end

  sig { returns(String) }
  def compose_yml_without_caddy
    <<~YAML
      services:
        websocket-echo:
          image: #{WEBSOCKET_ECHO_IMAGE}
          container_name: serveme-host-websocket-echo
          network_mode: host
          restart: unless-stopped
          environment:
            BIND_PORT: "8083"
            BIND_ADDRESS: "127.0.0.1"
    YAML
  end

  # Port 80 must be reachable from the public internet at this hostname —
  # Caddy auto-issues via HTTP-01.
  sig { returns(String) }
  def caddyfile_content
    <<~CADDYFILE
      #{docker_host.hostname} {
        reverse_proxy /ping localhost:8083
      }
    CADDYFILE
  end

  sig { returns(T.nilable(String)) }
  def local_ssh_public_key
    %w[id_rsa.pub id_ed25519.pub id_ecdsa.pub].each do |name|
      path = File.expand_path("~/.ssh/#{name}")
      return File.read(path).strip if File.exist?(path)
    end
    nil
  end

  sig { returns(T.nilable(String)) }
  def cloud_ssh_public_key
    key_data = Rails.application.credentials.dig(:cloud_servers, :ssh_private_key)
    return nil unless key_data.present?

    public_key(key_data)
  rescue StandardError
    nil
  end

  sig { params(key_data: String).returns(String) }
  def public_key(key_data)
    key = Net::SSH::KeyFactory.load_data_private_key(key_data)
    "#{key.ssh_type} #{[ key.to_blob ].pack('m0')}"
  end
end
