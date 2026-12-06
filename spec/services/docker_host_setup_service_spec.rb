# typed: false
# frozen_string_literal: true

require "spec_helper"
require "webmock/rspec"

describe DockerHostSetupService do
  let(:docker_host) { create(:docker_host, hostname: "de1.serveme.tf", ip: "1.2.3.4") }
  subject { described_class.new(docker_host) }

  describe "#create_vm" do
    let(:docker_host) { create(:docker_host, hostname: "de1.serveme.tf", ip: nil, provider: "hetzner", provider_location: "fsn1") }

    it "creates a Hetzner VM and assigns the IP" do
      hetzner = instance_double(CloudProvider::Hetzner)
      allow(CloudProvider::Hetzner).to receive(:new).and_return(hetzner)
      allow(hetzner).to receive(:create_bare_server)
        .with(name: "docker-host-de1-serveme-tf", location: "fsn1", user_data: a_string_starting_with("#cloud-config\n"))
        .and_return([ "12345", "5.6.7.8" ])

      tcp_socket = instance_double(TCPSocket)
      allow(TCPSocket).to receive(:new).with("5.6.7.8", 22).and_return(tcp_socket)
      allow(tcp_socket).to receive(:close)

      result = subject.create_vm

      expect(result).to eq({ success: true, message: "Hetzner VM created (5.6.7.8) in fsn1" })
      expect(hetzner).to have_received(:create_bare_server) do |user_data:, **|
        config = YAML.safe_load(user_data)
        host_key = OpenSSL::PKey::RSA.new(config.dig("ssh_keys", "rsa_private"))
        expect(config["ssh_deletekeys"]).to be true
        expect(docker_host.reload.ssh_host_key).to eq("ssh-rsa #{[ host_key.to_blob ].pack('m0')}")
        expect(config.dig("ssh_keys", "rsa_public")).to eq(docker_host.ssh_host_key)
      end
      expect(docker_host.reload.ip).to eq("5.6.7.8")
      expect(docker_host.provider_server_id).to eq("12345")
      expect(docker_host.setup_status).to eq("vm_created")
    end

    it "returns an error when no provider is configured" do
      docker_host.update_columns(provider: nil)

      result = subject.create_vm

      expect(result[:success]).to be false
      expect(result[:message]).to include("No cloud provider configured")
    end

    it "returns an error when VM already exists" do
      docker_host.update_columns(provider_server_id: "99999")

      result = subject.create_vm

      expect(result[:success]).to be false
      expect(result[:message]).to include("VM already created")
    end
  end

  describe "#check_dns" do
    context "with a serveme.tf hostname" do
      it "creates a Cloudflare A record when none exists" do
        dns_service = instance_double(CloudflareDnsService)
        allow(CloudflareDnsService).to receive(:new).and_return(dns_service)
        allow(dns_service).to receive(:record_exists?).with("de1.serveme.tf").and_return(false)
        allow(dns_service).to receive(:create_a_record).with("de1.serveme.tf", "1.2.3.4").and_return("record_123")

        result = subject.check_dns

        expect(dns_service).to have_received(:create_a_record)
        expect(result).to eq({ success: true, message: "DNS record created in Cloudflare" })
        expect(docker_host.reload.setup_status).to eq("dns_configured")
      end

      it "updates the Cloudflare A record when it already exists" do
        dns_service = instance_double(CloudflareDnsService)
        allow(CloudflareDnsService).to receive(:new).and_return(dns_service)
        allow(dns_service).to receive(:record_exists?).with("de1.serveme.tf").and_return(true)
        allow(dns_service).to receive(:update_a_record).with("de1.serveme.tf", "1.2.3.4").and_return("record_123")

        result = subject.check_dns

        expect(dns_service).to have_received(:update_a_record)
        expect(result).to eq({ success: true, message: "DNS record updated in Cloudflare" })
      end

      it "returns an error when Cloudflare API fails" do
        dns_service = instance_double(CloudflareDnsService)
        allow(CloudflareDnsService).to receive(:new).and_return(dns_service)
        allow(dns_service).to receive(:record_exists?).with("de1.serveme.tf").and_return(false)
        allow(dns_service).to receive(:create_a_record).and_raise(CloudflareDnsService::Error, "API error")

        result = subject.check_dns

        expect(result).to eq({ success: false, message: "Cloudflare API error: API error" })
      end
    end

    context "with a non-serveme.tf hostname" do
      let(:docker_host) { create(:docker_host, hostname: "server1.example.com", ip: "1.2.3.4") }

      it "verifies DNS resolves to the correct IP" do
        allow(Resolv).to receive(:getaddress).with("server1.example.com").and_return("1.2.3.4")

        result = subject.check_dns

        expect(result).to eq({ success: true, message: "DNS resolves correctly to 1.2.3.4" })
        expect(docker_host.reload.setup_status).to eq("dns_configured")
      end

      it "returns an error when DNS does not resolve" do
        allow(Resolv).to receive(:getaddress).with("server1.example.com").and_raise(Resolv::ResolvError)

        result = subject.check_dns

        expect(result).to eq({ success: false, message: "DNS for server1.example.com does not resolve. Please create an A record pointing to 1.2.3.4" })
      end

      it "returns an error when DNS resolves to wrong IP" do
        allow(Resolv).to receive(:getaddress).with("server1.example.com").and_return("9.9.9.9")

        result = subject.check_dns

        expect(result).to eq({ success: false, message: "DNS for server1.example.com resolves to 9.9.9.9, expected 1.2.3.4" })
      end
    end
  end

  describe "#check_ssh" do
    it "returns success when SSH connection works" do
      ssh = instance_double(Net::SSH::Connection::Session)
      allow(Net::SSH).to receive(:start).with("de1.serveme.tf", "tf2", hash_including(timeout: 5, port: 22)).and_yield(ssh)
      allow(ssh).to receive(:exec!).with("hostname").and_return("de1\n")

      result = subject.check_ssh

      expect(result).to eq({ success: true, message: "SSH connection successful (hostname: de1)" })
      expect(docker_host.reload.setup_status).to eq("ssh_verified")
    end

    it "returns an error when SSH connection fails" do
      allow(Net::SSH).to receive(:start).and_raise(Net::SSH::AuthenticationFailed, "auth failed")

      result = subject.check_ssh

      expect(result[:success]).to be false
      expect(result[:message]).to include("SSH connection failed")
    end
  end

  describe "#provision_host" do
    let(:ssh) { instance_double(Net::SSH::Connection::Session) }

    before do
      allow(Net::SSH).to receive(:start).and_yield(ssh)
      allow(subject).to receive(:local_ssh_public_key).and_return("ssh-ed25519 AAAA fake-key")
    end

    it "runs each step, persists a setup log per step, and marks the host provisioned" do
      allow(subject).to receive(:ssh_exec_with_status).and_return([ "ok\n", 0 ])

      result = subject.provision_host

      expect(result).to eq({ success: true, message: "Host provisioned successfully" })
      expect(docker_host.reload.setup_status).to eq("provisioned")

      logs = docker_host.setup_logs.order(:created_at)
      expect(logs.map(&:step)).to eq(%w[install_prerequisites harden_network install_docker install_seccomp_profile setup_app_user install_compose_services])
      expect(logs.map(&:success)).to all(be true)
      expect(logs.map(&:exit_status)).to all(eq(0))
      expect(logs.map(&:output)).to all(include("ok"))
    end

    it "stops at the first failed step, persists the failure log, and reports the error" do
      call_count = 0
      allow(subject).to receive(:ssh_exec_with_status) do
        call_count += 1
        if call_count == 2
          [ "apt failure: package not found\n", 100 ]
        else
          [ "ok\n", 0 ]
        end
      end

      result = subject.provision_host

      expect(result[:success]).to be false
      expect(result[:message]).to include("harden_network failed")
      expect(docker_host.setup_logs.count).to eq(2)
      expect(docker_host.setup_logs.last.success).to be false
      expect(docker_host.setup_logs.last.exit_status).to eq(100)
      expect(docker_host.setup_logs.last.output).to include("apt failure")
    end

    it "writes a compose file that pulls the EU-built images from Docker Hub" do
      script = subject.send(:install_compose_services_script)
      decoded_b64 = script.scan(/echo '([^']+)' \| base64 -d > .*docker-compose\.yml/).flatten.first
      compose = Base64.decode64(decoded_b64)
      expect(compose).to include("image: serveme/caddy-cloudflare:latest")
      expect(compose).to include("image: serveme/websocket-echo:latest")
      expect(compose).to include("network_mode: host")
      expect(compose).not_to include("build:")
    end

    it "runs docker compose pull and then up -d on the host" do
      script = subject.send(:install_compose_services_script)
      expect(script).to include("docker compose pull")
      expect(script).to include("docker compose up -d --remove-orphans")
    end

    it "removes the migration bootstrap sudo file as the very last action" do
      script = subject.send(:install_compose_services_script)
      expect(script).to include("rm -f /etc/sudoers.d/serveme-bootstrap")
      lines = script.lines.map(&:strip).reject(&:empty?)
      compose_up_idx = lines.index { |l| l.start_with?("docker compose up -d") }
      bootstrap_rm_idx = lines.index { |l| l == "rm -f /etc/sudoers.d/serveme-bootstrap" }
      expect(bootstrap_rm_idx).to be > compose_up_idx
    end

    context "when runs_caddy is false (web-app host with its own nginx)" do
      let(:docker_host) { create(:docker_host, hostname: "new.fakkelbrigade.eu", ip: "1.2.3.4", runs_caddy: false) }

      it "omits the caddy service + caddy volumes from the compose file" do
        compose = subject.send(:compose_yml)
        expect(compose).not_to include("caddy:")
        expect(compose).not_to include("caddy_data")
        expect(compose).not_to include("caddy_config")
        expect(compose).to include("websocket-echo:")
        expect(compose).to include("image: serveme/websocket-echo:latest")
      end

      it "does not disable nginx and does not write a Caddyfile" do
        script = subject.send(:install_compose_services_script)
        expect(script).not_to include("systemctl disable --now nginx.service")
        expect(script).not_to match(%r{> /opt/serveme-host/Caddyfile})
        expect(script).to include("rm -f /opt/serveme-host/Caddyfile")
      end

      it "still disables certbot + legacy caddy/websocket systemd units" do
        script = subject.send(:install_compose_services_script)
        expect(script).to include("systemctl disable --now caddy.service")
        expect(script).to include("systemctl disable --now certbot.timer certbot.service")
        expect(script).to include("systemctl disable --now websocket-echo.service websocket-echo-server.service")
      end
    end

    it "raises the conntrack table size and shortens UDP flow expiry" do
      script = subject.send(:harden_network_script)
      sysctl_b64 = script.scan(%r{echo '([^']+)' \| base64 -d > /etc/sysctl\.d/99-serveme-conntrack\.conf}).flatten.first
      sysctl = Base64.decode64(sysctl_b64)
      expect(sysctl).to include("net.netfilter.nf_conntrack_max = 1048576")
      expect(sysctl).to include("net.netfilter.nf_conntrack_udp_timeout = 20")
      expect(script).to include("sysctl -p /etc/sysctl.d/99-serveme-conntrack.conf")
    end

    it "installs an always-on NOTRACK for the whole reservation game-port range" do
      script = subject.send(:harden_network_script)
      unit_b64 = script.scan(%r{echo '([^']+)' \| base64 -d > /etc/systemd/system/serveme-notrack\.service}).flatten.first
      unit = Base64.decode64(unit_b64)
      start = docker_host.start_port
      expect(unit).to include("-t raw -C PREROUTING -p udp --dport #{start}:#{start + 100} -j NOTRACK")
      expect(unit).to include("-t raw -A PREROUTING -p udp --dport #{start}:#{start + 100} -j NOTRACK")
      expect(script).to include("systemctl enable serveme-notrack.service")
      # restart, not "enable --now", so a re-provision re-applies a changed range
      expect(script).to include("systemctl restart serveme-notrack.service")
    end

    it "installs the split-packet filter as a boot-time unit" do
      script = subject.send(:harden_network_script)
      filter_b64 = script.scan(%r{echo '([^']+)' \| base64 -d > /usr/local/sbin/serveme-splitpacket-filter}).flatten.first
      expect(Base64.decode64(filter_b64)).to eq(SplitPacketFilter.script)
      unit_b64 = script.scan(%r{echo '([^']+)' \| base64 -d > /etc/systemd/system/serveme-splitpacket-filter\.service}).flatten.first
      expect(Base64.decode64(unit_b64)).to include("ExecStart=/usr/local/sbin/serveme-splitpacket-filter")
      expect(script).to include("systemctl enable serveme-splitpacket-filter.service")
      expect(script).to include("systemctl restart serveme-splitpacket-filter.service")
    end

    it "installs the game container slice and egress filter as a boot-time unit" do
      script = subject.send(:harden_network_script)
      slice_b64 = script.scan(%r{echo '([^']+)' \| base64 -d > /etc/systemd/system/tf2\.slice}).flatten.first
      expect(Base64.decode64(slice_b64)).to eq(GameContainerEgressFilter.slice_unit)
      filter_b64 = script.scan(%r{echo '([^']+)' \| base64 -d > /usr/local/sbin/serveme-game-egress-filter}).flatten.first
      expect(Base64.decode64(filter_b64)).to eq(GameContainerEgressFilter.script)
      unit_b64 = script.scan(%r{echo '([^']+)' \| base64 -d > /etc/systemd/system/serveme-game-egress-filter\.service}).flatten.first
      unit = Base64.decode64(unit_b64)
      expect(unit).to include("Requires=tf2.slice")
      expect(unit).to include("ExecStart=/usr/local/sbin/serveme-game-egress-filter")
      expect(script).to include("systemctl enable serveme-game-egress-filter.service")
      expect(script).to include("systemctl restart serveme-game-egress-filter.service")
    end

    it "re-applies firewall rules that a firewall reload dropped" do
      script = subject.send(:harden_network_script)
      check_b64 = script.scan(%r{echo '([^']+)' \| base64 -d > /usr/local/sbin/serveme-firewall-check}).flatten.first
      check = Base64.decode64(check_b64)
      start = docker_host.start_port
      expect(check).to include("-t raw -C PREROUTING -p udp --dport #{start}:#{start + 100} -j NOTRACK 2>/dev/null || systemctl restart serveme-notrack.service")
      expect(check).to include("/usr/local/sbin/serveme-splitpacket-filter\n")
      expect(check).to include("/usr/local/sbin/serveme-game-egress-filter check || systemctl restart serveme-game-egress-filter.service")
      timer_b64 = script.scan(%r{echo '([^']+)' \| base64 -d > /etc/systemd/system/serveme-firewall-check\.timer}).flatten.first
      expect(Base64.decode64(timer_b64)).to include("OnUnitActiveSec=5min")
      expect(script).to include("systemctl enable --now serveme-firewall-check.timer")
    end

    context "on a host that runs many containers (more than 10)" do
      let(:docker_host) { create(:docker_host, hostname: "big1.serveme.tf", ip: "1.2.3.4", start_port: 27015, max_containers: 20) }

      it "widens the NOTRACK and firewall ranges to cover every game port" do
        # 20 containers use game ports up to start_port + 190 (+ STV above);
        # (20 + 1) * 10 = 210 covers them with a slot of headroom.
        expected_end = 27015 + 210
        script = subject.send(:harden_network_script)
        unit_b64 = script.scan(%r{echo '([^']+)' \| base64 -d > /etc/systemd/system/serveme-notrack\.service}).flatten.first
        unit = Base64.decode64(unit_b64)
        expect(unit).to include("--dport 27015:#{expected_end} -j NOTRACK")
        ufw = subject.send(:install_prerequisites_script)
        expect(ufw).to include("ufw allow 27015:#{expected_end}/udp")
        expect(ufw).to include("ufw allow 27015:#{expected_end}/tcp")
      end
    end

    it "installs Docker via apt with signed repository (not via curl|sh)" do
      script = subject.send(:install_docker_script)
      expect(script).to include("/etc/apt/keyrings/docker.gpg")
      expect(script).to include("download.docker.com/linux/$repo_path")
      expect(script).to include("docker-ce")
      expect(script).to include("docker-compose-plugin")
      expect(script).not_to include("get.docker.com")
    end

    it "skips the Docker install when docker + compose are already present" do
      script = subject.send(:install_docker_script)
      expect(script).to include("if command -v docker")
      expect(script).to include("docker compose version >/dev/null 2>&1")
      expect(script).to match(/exit 0\b/)
    end

    it "supports both Ubuntu and Debian apt repos" do
      script = subject.send(:install_docker_script)
      expect(script).to include("ubuntu) repo_path=ubuntu")
      expect(script).to include("debian) repo_path=debian")
    end

    it "only apt-installs the prerequisites that are actually missing" do
      script = subject.send(:install_prerequisites_script)
      expect(script).to include("dpkg -s")
      expect(script).to include("missing+=(")
      expect(script).to include('"${missing[@]}"')
    end

    it "appends managed SSH keys to authorized_keys without removing operator-added ones" do
      allow(subject).to receive(:local_ssh_public_key).and_return("ssh-ed25519 LOCAL operator@admin")
      allow(subject).to receive(:cloud_ssh_public_key).and_return("ssh-ed25519 CLOUD cloud@worker")
      script = subject.send(:setup_app_user_script)
      expect(script).to include("touch \"$auth_keys\"")
      expect(script).to include("managed_keys=( 'ssh-ed25519 LOCAL operator@admin' )")
      expect(script).to include("managed_keys+=( 'ssh-ed25519 CLOUD cloud@worker' )")
      expect(script).to include('grep -qxF "$key" "$auth_keys" || echo "$key" >> "$auth_keys"')
      expect(script).not_to include("> /home/tf2/.ssh/authorized_keys")
    end

    it "gives the app user the host helpers instead of the docker group and iptables" do
      script = subject.send(:setup_app_user_script)
      expect(script).not_to include("usermod -aG docker")
      expect(script).not_to include("NOPASSWD: /usr/sbin/iptables")
      expect(script).to include(HostHelperInstall.script("tf2"))
      expect(script.index("rm -f /etc/sudoers.d/serveme-iptables")).to be > script.index(HostHelperInstall.script("tf2"))
    end

    it "takes an existing app user out of the docker group once the helpers are installed" do
      script = subject.send(:setup_app_user_script)
      removal = "if id -nG tf2 | tr ' ' '\\n' | grep -qx docker; then gpasswd -d tf2 docker; fi"
      expect(script).to include(removal)
      expect(script.index(removal)).to be > script.index(HostHelperInstall.script("tf2"))
    end

    it "removes the bootstrap grant when a step fails" do
      commands = []
      allow(subject).to receive(:ssh_exec_with_status) do |_, cmd|
        commands << cmd
        commands.size == 2 ? [ "apt failure\n", 100 ] : [ "ok\n", 0 ]
      end

      result = subject.provision_host

      expect(result[:message]).to include("harden_network failed")
      expect(commands.size).to eq(3)
      expect(commands.last).to eq("sudo -n rm -f /etc/sudoers.d/serveme-bootstrap 2>&1")
    end

    it "reports the failed step even when the bootstrap grant cannot be removed" do
      allow(subject).to receive(:ssh_exec_with_status) do |_, cmd|
        raise IOError, "closed stream" if cmd.start_with?("sudo -n rm")

        [ "apt failure\n", 100 ]
      end

      expect(subject.provision_host[:message]).to include("install_prerequisites failed")
    end

    context "on a provider host" do
      let(:docker_host) { create(:docker_host, hostname: "hz1.serveme.tf", ip: "1.2.3.4", provider: "hetzner", provider_location: "fsn1", setup_status: "ssh_verified") }
      let(:current_key) { OpenSSL::PKey::RSA.new(2048) }
      let(:previous_key) { OpenSSL::PKey::RSA.new(2048) }

      before do
        allow(CloudServer).to receive(:ssh_private_keys).and_return([ current_key.to_pem, previous_key.to_pem ])
      end

      define_method(:blob) { |key| [ key.to_blob ].pack("m0") }

      it "ends by removing the cloud keys from root" do
        commands = []
        allow(subject).to receive(:ssh_exec_with_status) do |_, cmd|
          commands << cmd
          [ "ok\n", 0 ]
        end

        expect(subject.provision_host[:success]).to be true

        expect(docker_host.setup_logs.order(:created_at).last.step).to eq("revoke_root_key")
        expect(commands.last).to include("/root/.ssh/authorized_keys")
      end

      it "removes only the cloud keys from root's authorized_keys" do
        Dir.mktmpdir do |dir|
          auth_keys = File.join(dir, "authorized_keys")
          File.write(auth_keys, "ssh-rsa #{blob(current_key)} cloud\nssh-ed25519 OPERATOR me\nssh-rsa #{blob(previous_key)}\n")
          script = subject.send(:revoke_root_key_script).gsub("/root/.ssh", dir)

          2.times { expect(system("bash", "-c", script)).to be true }

          expect(File.read(auth_keys)).to eq("ssh-ed25519 OPERATOR me\n")

          File.write(auth_keys, "ssh-rsa #{blob(current_key)}\n")
          expect(system("bash", "-c", script)).to be true
          expect(File.read(auth_keys)).to eq("")
        end
      end

      it "fails rather than leaving root open when there is no cloud key to remove" do
        allow(CloudServer).to receive(:ssh_private_keys).and_return([])
        allow(subject).to receive(:ssh_exec_with_status).and_return([ "ok\n", 0 ])

        expect(subject.provision_host[:success]).to be false
        expect(docker_host.reload.setup_status).to eq("ssh_verified")
      end
    end
  end

  describe "SSH login on a provider host" do
    let(:docker_host) { create(:docker_host, hostname: "hz1.serveme.tf", ip: "1.2.3.4", provider: "hetzner", provider_location: "fsn1") }
    let(:ssh) { instance_double(Net::SSH::Connection::Session, exec!: "hz1\n") }

    before { allow(Net::SSH).to receive(:start).and_yield(ssh) }

    %w[pending vm_created dns_configured ssh_verified].each do |status|
      it "uses root while #{status}" do
        docker_host.update!(setup_status: status)

        subject.check_ssh

        expect(Net::SSH).to have_received(:start).with("1.2.3.4", "root", anything)
      end
    end

    %w[provisioned ssl_verified ready].each do |status|
      it "uses the app user once #{status}, and a repeated check keeps it that way" do
        docker_host.update!(setup_status: status)
        allow(Resolv).to receive(:getaddress).and_return("1.2.3.4")
        allow(docker_host).to receive(:serveme_hostname?).and_return(false)

        subject.check_ssh
        subject.check_dns

        expect(Net::SSH).to have_received(:start).with("1.2.3.4", "tf2", anything)
        expect(docker_host.reload.setup_status).to eq(status)
      end
    end
  end

  describe "#check_ssl" do
    it "returns success when HTTPS is working" do
      stub_request(:get, "https://de1.serveme.tf/ping")
        .to_return(status: 200)

      result = subject.check_ssl

      expect(result).to eq({ success: true, message: "SSL certificate is valid and HTTPS is working" })
      expect(docker_host.reload.setup_status).to eq("ssl_verified")
    end

    it "returns an error when HTTPS is not working" do
      stub_request(:get, "https://de1.serveme.tf/ping")
        .to_raise(OpenSSL::SSL::SSLError.new("certificate verify failed"))

      result = subject.check_ssl

      expect(result[:success]).to be false
      expect(result[:message]).to include("SSL check failed")
    end
  end

  describe "#pull_image" do
    it "pulls the Docker image through the helper and marks host as ready" do
      ssh = instance_double(Net::SSH::Connection::Session)
      allow(Net::SSH).to receive(:start).and_yield(ssh)
      commands = []
      allow(ssh).to receive(:exec!) do |command|
        commands << command
        command.include?("has-image") ? "EXISTS\n" : "Status: Image is up to date"
      end

      result = subject.pull_image

      expect(result).to eq({ success: true, message: "Docker image pulled successfully" })
      expect(docker_host.reload.setup_status).to eq("ready")
      image = DockerHostSetupService::DOCKER_IMAGE
      expect(commands).to match([
        a_string_including("sudo -n /usr/local/sbin/serveme-container pull; else docker pull #{image}\n"),
        a_string_including("sudo -n /usr/local/sbin/serveme-container prune; else docker image prune -f\n"),
        a_string_including("sudo -n /usr/local/sbin/serveme-container has-image; else docker image inspect #{image} > /dev/null 2>&1 && echo EXISTS\n")
      ])
    end

    it "reports a refused helper instead of marking the host ready" do
      ssh = instance_double(Net::SSH::Connection::Session)
      allow(Net::SSH).to receive(:start).and_yield(ssh)
      allow(ssh).to receive(:exec!) do |command|
        command.include?("serveme-container pull;") ? "sudo: a password is required\n" : "EXISTS\n"
      end

      result = subject.pull_image

      expect(result[:success]).to be false
      expect(result[:message]).to include("sudo: a password is required")
      expect(docker_host.reload.setup_status).not_to eq("ready")
    end

    it "returns an error when image is not present after pull" do
      ssh = instance_double(Net::SSH::Connection::Session)
      allow(Net::SSH).to receive(:start).and_yield(ssh)
      allow(ssh).to receive(:exec!).and_return("")

      result = subject.pull_image

      expect(result[:success]).to be false
      expect(result[:message]).to include("Image pull failed")
    end

    it "returns an error when connection fails" do
      allow(Net::SSH).to receive(:start).and_raise(StandardError, "connection refused")

      result = subject.pull_image

      expect(result[:success]).to be false
      expect(result[:message]).to include("Image pull failed")
    end
  end
end
