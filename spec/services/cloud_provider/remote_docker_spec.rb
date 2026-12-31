# typed: false

require "spec_helper"
require "open3"

RSpec.describe CloudProvider::RemoteDocker do
  subject(:provider) { described_class.new }

  let(:docker_host) { create(:docker_host, ip: '10.0.0.1', start_port: 27015) }

  describe ".locations" do
    it "returns active docker hosts" do
      active_host = create(:docker_host, city: "Amsterdam", active: true)
      create(:docker_host, city: "Frankfurt", active: false, ip: "10.0.0.2")

      locations = described_class.locations
      expect(locations.keys).to eq([ active_host.id.to_s ])
      expect(locations[active_host.id.to_s][:name]).to eq("Amsterdam")
    end

    it "returns empty hash when no active hosts" do
      expect(described_class.locations).to eq({})
    end

    it "returns empty hash when the docker image is stale" do
      create(:docker_host, active: true)
      allow(DockerImageReadiness).to receive(:stale?).and_return(true)

      expect(described_class.locations).to eq({})
    end
  end

  describe "#create_server" do
    let(:cloud_server) do
      create(:cloud_server,
        cloud_provider: "remote_docker",
        cloud_callback_token: "test-token",
        port: "27015",
        cloud_location: docker_host.id.to_s)
    end
    let(:ssh_session) { instance_double(Net::SSH::Connection::Session) }

    before do
      allow(cloud_server).to receive(:cloud_ssh_public_key)
        .and_return("ssh-ed25519 AAAA test@cloud")
      allow(Net::SSH).to receive(:start).and_yield(ssh_session)
      allow(ssh_session).to receive(:exec!).and_return("container_id_abc123\n")
    end

    it "returns the provider_id with host id and container name" do
      result = provider.create_server(cloud_server)
      expect(result).to eq("#{docker_host.id}:res-0-cloud-#{cloud_server.id}")
    end

    it "SSHes to the docker host" do
      provider.create_server(cloud_server)
      expect(Net::SSH).to have_received(:start).with(docker_host.hostname, "tf2", hash_including(timeout: 5))
    end

    it "pulls the image first" do
      provider.create_server(cloud_server)
      expect(ssh_session).to have_received(:exec!).with(a_string_including("else timeout 600 docker pull serveme/tf2-cloud-server:latest"))
    end

    it "pulls and runs :latest even when an image version has been recorded" do
      SiteSetting.set(DockerImageReadiness::VERSION_SETTING_KEY, "9876543")

      provider.create_server(cloud_server)

      expect(ssh_session).to have_received(:exec!).with(a_string_including("else timeout 600 docker pull serveme/tf2-cloud-server:latest"))
      expect(ssh_session).to have_received(:exec!).with(a_string_matching(%r{else docker run .* serveme/tf2-cloud-server:latest}))
    end

    it "pulls through the helper" do
      provider.create_server(cloud_server)
      expect(ssh_session).to have_received(:exec!).with(a_string_including("then sudo -n /usr/local/sbin/serveme-container pull; else "))
    end

    it "starts through the helper with the env on stdin" do
      provider.create_server(cloud_server)
      expect(ssh_session).to have_received(:exec!).with(a_string_matching(
        /printf '%s\\n' .*PORT\\=27015.* \| sudo -n \/usr\/local\/sbin\/serveme-container start res-\d*-cloud-#{cloud_server.id}; else docker run -d --net=host/
      ))
    end

    context "running the start command in a shell" do
      let(:start_commands) { [] }

      before do
        allow(ssh_session).to receive(:exec!) do |command|
          start_commands << command if command.include?("serveme-container start")
          "container_id_abc123\n"
        end
      end

      define_method(:received_by_helper) do
        Dir.mktmpdir do |dir|
          helper = File.join(dir, "serveme-container")
          File.write(helper, "#!/bin/sh\ncat\n")
          File.write(File.join(dir, "sudo"), "#!/bin/sh\nshift\nexec \"$@\"\n")
          FileUtils.chmod(0o755, [ helper, File.join(dir, "sudo") ])
          stub_const("HostHelper::CONTAINER", helper)

          provider.create_server(cloud_server)

          output, status = Open3.capture2({ "PATH" => "#{dir}:/usr/bin:/bin" }, "/bin/sh", "-c", start_commands.fetch(0))
          expect(status).to be_success
          output.split("\n")
        end
      end

      it "delivers values byte for byte" do
        cloud_server.rcon = %q(a b$(id)"'\\\\ %s é `id`)

        expect(received_by_helper).to include(
          "RCON_PASSWORD=#{%q(a b$(id)"'\\\\ %s é `id`)}",
          "SSH_AUTHORIZED_KEYS=ssh-ed25519 AAAA test@cloud",
          "PORT=27015"
        )
      end

      it "keeps surrounding spaces and drops a trailing newline" do
        cloud_server.rcon = "  secret  \n"

        expect(received_by_helper).to include("RCON_PASSWORD=  secret  ")
      end

      it "sends lines the real helper accepts, empty values included" do
        cloud_server.rcon = nil
        cloud_server.cloud_reservation_id = 1
        lines = received_by_helper

        calls, stderr, status = HostHelperRunner.run("serveme-container", "start", provider.container_name(cloud_server), stdin: lines.map { |line| "#{line}\n" }.join)

        expect(lines).to include("RCON_PASSWORD=")
        expect([ status, stderr ]).to eq([ 0, "" ])
        expect(calls.size).to eq(1)
      end

      it "names a warm pool container so the real helper accepts it" do
        cloud_server.cloud_reservation_id = nil
        name = provider.container_name(cloud_server)

        _calls, stderr, status = HostHelperRunner.run("serveme-container", "start", name, stdin: received_by_helper.map { |line| "#{line}\n" }.join)

        expect(name).to eq("res-0-cloud-#{cloud_server.id}")
        expect([ status, stderr ]).to eq([ 0, "" ])
      end
    end

    it "shell-escapes the password in the helper input" do
      cloud_server.rcon = "a b$(id)"

      provider.create_server(cloud_server)

      expect(ssh_session).to have_received(:exec!).with(a_string_including("RCON_PASSWORD\\=a\\ b\\$\\(id\\) "))
    end

    it "does not run docker with a password containing a newline" do
      cloud_server.rcon = "a\nb"

      expect { provider.create_server(cloud_server) }.to raise_error(ArgumentError)
      expect(ssh_session).not_to have_received(:exec!)
    end

    it "does not report success when the helper is refused" do
      allow(ssh_session).to receive(:exec!).and_return("serveme-container: invalid port\n")

      expect { provider.create_server(cloud_server) }.to raise_error(/failed to start/)
    end

    it "succeeds when sudo warns that it cannot resolve the host" do
      allow(ssh_session).to receive(:exec!).and_return("sudo: unable to resolve host tf2box: Name or service not known\ncontainer_id_abc123\n")

      expect(provider.create_server(cloud_server)).to start_with("#{docker_host.id}:res-")
    end

    it "fails when the sudo warning is all the output" do
      allow(ssh_session).to receive(:exec!).and_return("sudo: unable to resolve host tf2box: Name or service not known\n")

      expect { provider.create_server(cloud_server) }.to raise_error(/failed to start/)
    end

    it "runs docker with host networking and port env vars" do
      provider.create_server(cloud_server)
      expect(ssh_session).to have_received(:exec!).with(a_string_matching(
        /docker run -d --net=host.*-e PORT=27015.*-e TV_PORT=27020.*-e SSH_PORT=22000/
      ))
    end

    it "uses the custom seccomp profile so 32-bit srcds_linux can call socketcall" do
      provider.create_server(cloud_server)
      expect(ssh_session).to have_received(:exec!).with(a_string_matching(
        %r{--security-opt seccomp=/etc/docker/seccomp-tf2\.json}
      ))
    end

    it "drops all privileges and places the container in the game slice" do
      provider.create_server(cloud_server)
      expect(ssh_session).to have_received(:exec!).with(a_string_matching(
        /--cap-drop=ALL --security-opt no-new-privileges --cgroup-parent=tf2\.slice/
      ))
    end

    it "runs the container as the tf2 user when the host has no helper" do
      provider.create_server(cloud_server)
      expect(ssh_session).to have_received(:exec!).with(a_string_matching(/else docker run .*--user 52000:52000 --name/m))
    end

    it "passes callback URL using SITE_HOST" do
      provider.create_server(cloud_server)
      expect(ssh_session).to have_received(:exec!).with(a_string_matching(
        /-e CALLBACK_URL=https:\/\/#{Regexp.escape(SITE_HOST)}\/api\/cloud_servers\/#{cloud_server.id}\/ready/
      ))
    end

    it "does not include port mappings or --add-host entries" do
      provider.create_server(cloud_server)
      expect(ssh_session).not_to have_received(:exec!).with(a_string_matching(/--add-host/))
      expect(ssh_session).not_to have_received(:exec!).with(a_string_matching(/-p \d+:/))
    end

    it "passes CLIENT_PORT and STEAM_PORT env vars" do
      provider.create_server(cloud_server)
      expect(ssh_session).to have_received(:exec!).with(a_string_matching(/-e CLIENT_PORT=40001.*-e STEAM_PORT=30001/))
    end

    context "with non-default start_port" do
      let(:docker_host) { create(:docker_host, ip: '10.0.0.1', start_port: 27115) }
      let(:cloud_server) do
        create(:cloud_server,
          cloud_provider: "remote_docker",
          cloud_callback_token: "test-token",
          port: "27115",
          cloud_location: docker_host.id.to_s)
      end

      it "calculates port offset from absolute game port" do
        provider.create_server(cloud_server)
        # port_offset = (27115 - 27015) / 10 = 10
        # ssh_port = 22010, client_port = 40011, steam_port = 30011
        expect(ssh_session).to have_received(:exec!).with(a_string_matching(/-e SSH_PORT=22010/))
        expect(ssh_session).to have_received(:exec!).with(a_string_matching(/-e CLIENT_PORT=40011/))
      end
    end

    context "when discord.stac_webhook_url credential is set (ENV unset)" do
      before do
        allow(ENV).to receive(:[]).and_call_original
        allow(ENV).to receive(:[]).with("DISCORD_STAC_WEBHOOK_URL").and_return(nil)
        allow(Rails.application.credentials).to receive(:dig).and_call_original
        allow(Rails.application.credentials).to receive(:dig)
          .with(:discord, :stac_webhook_url).and_return("https://discord.com/api/webhooks/abc/def")
      end

      it "passes DISCORD_STAC_WEBHOOK_URL env var to docker run via credential fallback" do
        provider.create_server(cloud_server)
        expect(ssh_session).to have_received(:exec!).with(a_string_matching(
          %r{-e DISCORD_STAC_WEBHOOK_URL=https://discord\.com/api/webhooks/abc/def}
        ))
      end
    end

    context "when DISCORD_STAC_WEBHOOK_URL env var is set" do
      before do
        allow(ENV).to receive(:[]).and_call_original
        allow(ENV).to receive(:[]).with("DISCORD_STAC_WEBHOOK_URL")
          .and_return("https://discord.com/api/webhooks/env/override")
      end

      it "passes DISCORD_STAC_WEBHOOK_URL env var to docker run from ENV" do
        provider.create_server(cloud_server)
        expect(ssh_session).to have_received(:exec!).with(a_string_matching(
          %r{-e DISCORD_STAC_WEBHOOK_URL=https://discord\.com/api/webhooks/env/override}
        ))
      end
    end

    context "when neither credential nor env var is set" do
      before do
        allow(ENV).to receive(:[]).and_call_original
        allow(ENV).to receive(:[]).with("DISCORD_STAC_WEBHOOK_URL").and_return(nil)
        allow(Rails.application.credentials).to receive(:dig).and_call_original
        allow(Rails.application.credentials).to receive(:dig)
          .with(:discord, :stac_webhook_url).and_return(nil)
      end

      it "omits the DISCORD_STAC_WEBHOOK_URL flag" do
        provider.create_server(cloud_server)
        expect(ssh_session).not_to have_received(:exec!).with(a_string_matching(/DISCORD_STAC_WEBHOOK_URL/))
      end
    end
  end

  describe "#server_status" do
    let(:ssh_session) { instance_double(Net::SSH::Connection::Session) }

    before do
      allow(Net::SSH).to receive(:start).and_yield(ssh_session)
    end

    it "returns 'running' for a running container" do
      allow(ssh_session).to receive(:exec!).and_return("running\n")
      expect(provider.server_status("#{docker_host.id}:cloud-1")).to eq("running")
    end

    it "returns 'provisioning' for a created container" do
      allow(ssh_session).to receive(:exec!).and_return("created\n")
      expect(provider.server_status("#{docker_host.id}:cloud-1")).to eq("provisioning")
    end

    it "returns 'stopped' for an exited container" do
      allow(ssh_session).to receive(:exec!).and_return("exited\n")
      expect(provider.server_status("#{docker_host.id}:cloud-1")).to eq("stopped")
    end

    it "reads the status past a sudo warning" do
      allow(ssh_session).to receive(:exec!).and_return("sudo: unable to resolve host tf2box: Name or service not known\nrunning\n")
      expect(provider.server_status("#{docker_host.id}:res-1-cloud-1")).to eq("running")
    end

    it "returns 'provisioning' when SSH returns nil" do
      allow(ssh_session).to receive(:exec!).and_return(nil)
      expect(provider.server_status("#{docker_host.id}:cloud-1")).to eq("provisioning")
    end

    it "shell-escapes the container name in docker inspect" do
      allow(ssh_session).to receive(:exec!).and_return("running\n")
      provider.server_status("#{docker_host.id}:evil; rm -rf /")
      expect(ssh_session).to have_received(:exec!).with(a_string_including("else docker inspect -f '{{.State.Status}}' evil\\;\\ rm\\ -rf\\ /\n"))
      expect(ssh_session).to have_received(:exec!).with(a_string_including("sudo -n /usr/local/sbin/serveme-container status evil\\;\\ rm\\ -rf\\ /; else "))
    end
  end

  describe "#server_ip" do
    it "returns the docker host IP" do
      expect(provider.server_ip("#{docker_host.id}:cloud-1")).to eq("10.0.0.1")
    end
  end

  describe "#destroy_server" do
    let(:ssh_session) { instance_double(Net::SSH::Connection::Session) }

    define_method(:ssh_output) do |text, exitstatus|
      Net::SSH::Connection::Session::StringWithExitstatus.new(text, exitstatus)
    end

    before do
      allow(Net::SSH).to receive(:start).and_yield(ssh_session)
      allow(ssh_session).to receive(:exec!).and_return(ssh_output("cloud-1\n", 0))
    end

    it "runs docker rm -f on the remote host" do
      expect(provider.destroy_server("#{docker_host.id}:cloud-1")).to be true
      expect(ssh_session).to have_received(:exec!).with(a_string_including("else docker rm -f cloud-1"))
    end

    it "succeeds when sudo warns that it cannot resolve the host" do
      allow(ssh_session).to receive(:exec!).and_return(ssh_output("sudo: unable to resolve host tf2box: Name or service not known\nres-1-cloud-1\n", 0))
      expect(provider.destroy_server("#{docker_host.id}:res-1-cloud-1")).to be true
    end

    it "removes through the helper" do
      provider.destroy_server("#{docker_host.id}:res-1-cloud-1")
      expect(ssh_session).to have_received(:exec!).with(a_string_including("then sudo -n /usr/local/sbin/serveme-container remove res-1-cloud-1; else "))
    end

    it "does not report success when the helper is refused" do
      allow(ssh_session).to receive(:exec!).and_return(ssh_output("sudo: a password is required\n", 1))
      expect(provider.destroy_server("#{docker_host.id}:res-1-cloud-1")).to be false
    end

    it "succeeds when the container is already gone" do
      allow(ssh_session).to receive(:exec!).and_return(ssh_output("", 0))
      expect(provider.destroy_server("#{docker_host.id}:res-1-cloud-1")).to be true
    end

    it "fails when docker reports an error" do
      allow(ssh_session).to receive(:exec!).and_return(ssh_output("Cannot connect to the Docker daemon\n", 1))
      expect(provider.destroy_server("#{docker_host.id}:res-1-cloud-1")).to be false
    end

    it "fails when the connection drops before an exit status arrives" do
      allow(ssh_session).to receive(:exec!).and_return(ssh_output("", nil))
      expect(provider.destroy_server("#{docker_host.id}:res-1-cloud-1")).to be false
    end
  end

  describe "#estimated_provision_time" do
    it "returns about 1 minute" do
      expect(provider.estimated_provision_time).to eq("about 1 minute")
    end
  end
end
