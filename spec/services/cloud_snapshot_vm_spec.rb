# typed: false
# frozen_string_literal: true

require "spec_helper"

describe CloudSnapshotVm do
  let(:provider) { instance_double(CloudProvider::Hetzner) }
  let(:ssh) { instance_double(Net::SSH::Connection::Session) }
  let(:vm) { described_class.new("srv-1", "1.2.3.4", "ssh-rsa AAAA") }

  before do
    allow(CloudServer).to receive(:ssh_private_keys).and_return([ "cloud-key" ])
  end

  describe ".create" do
    it "boots the VM with a generated host key and the image pull" do
      stub_const("CloudServer::SSH_KEY_BITS", 1024)
      allow(provider).to receive(:create_snapshot_server).and_return([ "srv-1", "1.2.3.4" ])

      vm = described_class.create(provider, "fsn1")

      expect(vm.server_id).to eq("srv-1")
      expect(vm.ip).to eq("1.2.3.4")
      expect(provider).to have_received(:create_snapshot_server) do |location, user_data|
        config = YAML.safe_load(user_data)
        expect(location).to eq("fsn1")
        expect(config["runcmd"]).to eq([ "docker pull serveme/tf2-cloud-server:latest", "touch /tmp/image-ready" ])
        expect(vm.instance_variable_get(:@host_key)).to eq(config.dig("ssh_keys", "rsa_public"))
      end
    end
  end

  describe "#image_ready?" do
    it "connects as root with the cloud key and the pinned host key" do
      allow(Net::SSH).to receive(:start).and_yield(ssh)
      allow(ssh).to receive(:exec!).and_return("READY\n")

      expect(vm.image_ready?).to be true
      expect(Net::SSH).to have_received(:start).with("1.2.3.4", "root", hash_including(
        key_data: [ "cloud-key" ],
        keys_only: true,
        verify_host_key: an_instance_of(PinnedHostKeyVerifier),
        host_key: PinnedHostKeyVerifier::RSA_ALGORITHMS
      ))
    end

    it "is false while the pull is running" do
      allow(Net::SSH).to receive(:start).and_yield(ssh)
      allow(ssh).to receive(:exec!).and_return("")

      expect(vm.image_ready?).to be false
    end

    it "is false when the VM presents another host key" do
      allow(Net::SSH).to receive(:start).and_raise(Net::SSH::HostKeyMismatch)

      expect(vm.image_ready?).to be false
    end

    it "is false while the VM is unreachable" do
      allow(Net::SSH).to receive(:start).and_raise(Errno::ECONNREFUSED)

      expect(vm.image_ready?).to be false
    end
  end
end
