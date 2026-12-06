# typed: false

require "spec_helper"

RSpec.describe CloudProvider::Base do
  subject(:provider) { described_class.new }

  describe "#find_or_create_server" do
    let(:cloud_server) { create(:cloud_server) }

    it "creates a server when nothing carries the label yet" do
      allow(provider).to receive(:find_server_by_label).and_return(nil)
      expect(provider).to receive(:create_server).with(cloud_server).and_return("new-1")

      expect(provider.find_or_create_server(cloud_server)).to eq("new-1")
    end

    it "adopts a VM an earlier failed attempt left behind instead of creating a duplicate" do
      allow(provider).to receive(:find_server_by_label)
        .with(provider.cloud_server_name(cloud_server)).and_return("orphan-1")
      expect(provider).not_to receive(:create_server)

      expect(provider.find_or_create_server(cloud_server)).to eq("orphan-1")
    end

    it "looks up by the reservation-unique label" do
      cloud_server.update!(cloud_reservation_id: 4242)
      expect(provider).to receive(:find_server_by_label)
        .with(a_string_ending_with("-4242")).and_return("orphan-1")

      provider.find_or_create_server(cloud_server)
    end
  end

  describe "#find_server_by_label" do
    it "opts out by default so providers that cannot list by label are unaffected" do
      expect(provider.find_server_by_label("serveme-eu-1")).to be_nil
    end
  end

  describe "#cloud_init_script (private)" do
    let(:cloud_server) { create(:cloud_server, rcon: rcon_password, cloud_callback_token: "vm-callback-token") }

    before do
      allow(cloud_server).to receive(:cloud_ssh_public_key).and_return("ssh-rsa AAAA test@serveme")
    end

    context "when RCON password contains shell metacharacters" do
      let(:rcon_password) { '$(whoami)' }

      it "shell-escapes the RCON password" do
        script = provider.send(:cloud_init_script, cloud_server)

        expect(script).not_to include("-e RCON_PASSWORD=$(whoami)")
        expect(script).to match(/-e RCON_PASSWORD=(?:\\\$\\\(whoami\\\)|'\$\(whoami\)')/)
      end
    end

    context "split-packet filter" do
      let(:rcon_password) { "rcon" }

      it "installs the filter as a boot-time unit before starting the container" do
        script = provider.send(:cloud_init_script, cloud_server)

        expect(script).to include(SplitPacketFilter.install_script.strip)
        expect(script.index("systemctl restart serveme-splitpacket-filter.service")).to be < script.index("docker run")
      end

      it "still starts the container when the filter cannot be installed" do
        script = provider.send(:cloud_init_script, cloud_server)

        expect(script).to include(') || echo "serveme: split-packet filter not installed"')
      end
    end

    context "seccomp profile" do
      let(:rcon_password) { "rcon" }

      it "writes the custom seccomp profile and applies it to docker run" do
        script = provider.send(:cloud_init_script, cloud_server)

        expect(script).to include("/etc/docker/seccomp-tf2.json")
        expect(script).to match(%r{--security-opt seccomp=/etc/docker/seccomp-tf2\.json})
      end
    end

    context "VM-mode container env contract" do
      let(:rcon_password) { "rcon" }

      it "emits CALLBACK/SSH/RCON/SSH_PORT=2222/ENABLE_FAKEIP/EXPECTED_TF2_VERSION and no per-game ports" do
        allow(Server).to receive(:latest_version).and_return("9876543")
        script = provider.send(:cloud_init_script, cloud_server)

        aggregate_failures do
          expect(script).to match(%r{-e CALLBACK_URL=https://#{Regexp.escape(SITE_HOST)}/api/cloud_servers/#{cloud_server.id}/ready})
          expect(script).to match(/-e CALLBACK_TOKEN=vm-callback-token\b/)
          expect(script).to match(/-e SSH_AUTHORIZED_KEYS=(?:"ssh-rsa AAAA test@serveme"|ssh-rsa\\ AAAA\\ test@serveme|'ssh-rsa AAAA test@serveme')/)
          expect(script).to match(/-e SSH_PORT=2222\b/)
          expect(script).to match(/-e ENABLE_FAKEIP=1\b/)
          expect(script).to match(/-e EXPECTED_TF2_VERSION=9876543\b/)
          %w[PORT TV_PORT CLIENT_PORT STEAM_PORT].each do |var|
            expect(script).not_to match(/-e #{var}=/)
          end
        end
      end
    end

    context "DISCORD_STAC_WEBHOOK_URL" do
      let(:rcon_password) { "rcon" }

      before { allow(ENV).to receive(:[]).and_call_original }

      it "uses the ENV var when set" do
        allow(ENV).to receive(:[]).with("DISCORD_STAC_WEBHOOK_URL")
          .and_return("https://discord.com/api/webhooks/vm/from-env")

        script = provider.send(:cloud_init_script, cloud_server)
        expect(script).to match(%r{-e DISCORD_STAC_WEBHOOK_URL=https://discord\.com/api/webhooks/vm/from-env})
      end

      it "falls back to the discord.stac_webhook_url credential when ENV is unset" do
        allow(ENV).to receive(:[]).with("DISCORD_STAC_WEBHOOK_URL").and_return(nil)
        allow(Rails.application.credentials).to receive(:dig)
          .with(:discord, :stac_webhook_url)
          .and_return("https://discord.com/api/webhooks/vm/from-cred")

        script = provider.send(:cloud_init_script, cloud_server)
        expect(script).to match(%r{-e DISCORD_STAC_WEBHOOK_URL=https://discord\.com/api/webhooks/vm/from-cred})
      end

      it "omits the flag when neither source is set" do
        allow(ENV).to receive(:[]).with("DISCORD_STAC_WEBHOOK_URL").and_return(nil)
        allow(Rails.application.credentials).to receive(:dig)
          .with(:discord, :stac_webhook_url).and_return(nil)

        script = provider.send(:cloud_init_script, cloud_server)
        expect(script).not_to match(/DISCORD_STAC_WEBHOOK_URL/)
      end
    end
  end
end
