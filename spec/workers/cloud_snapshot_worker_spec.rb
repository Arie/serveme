# typed: false
# frozen_string_literal: true

require "spec_helper"

describe CloudSnapshotWorker do
  let(:worker) { described_class.new }
  let(:provider) { instance_double(CloudProvider::Hetzner) }
  let(:redis) { instance_double(Redis) }
  let(:vm) { instance_double(CloudSnapshotVm, server_id: "srv-1", ip: "1.2.3.4") }

  before do
    allow(Sidekiq).to receive(:redis).and_yield(redis)
    allow(redis).to receive(:set).and_return(true)
    allow(redis).to receive(:del)
    allow(CloudProvider).to receive(:for).with("hetzner").and_return(provider)
  end

  describe "#perform" do
    it "skips if lock cannot be acquired" do
      allow(redis).to receive(:set).and_return(false)

      expect(CloudSnapshotVm).not_to receive(:create)

      worker.perform("hetzner", "fsn1")
    end

    it "releases the lock after completion" do
      allow(redis).to receive(:set).and_return(false)
      expect(redis).to receive(:del).with("cloud_snapshot")

      worker.perform("hetzner", "fsn1")
    end

    context "when the lock is acquired" do
      before do
        allow(CloudSnapshotVm).to receive(:create).with(provider, "fsn1").and_return(vm)
        allow(provider).to receive(:destroy_server)
        allow(provider).to receive(:halt_server)
        allow(provider).to receive(:create_snapshot).and_return("snap-2")
        allow(provider).to receive(:wait_for_snapshot)
        allow(provider).to receive(:delete_old_snapshots).and_return(1)
        allow(provider).to receive(:snapshot_credential_key).and_return("hetzner_snapshot_id")
        allow(worker).to receive(:sleep)
      end

      it "builds a snapshot from a temporary VM once the image is pulled" do
        allow(vm).to receive(:image_ready?).and_return(false, true)

        expect(provider).to receive(:halt_server).with("srv-1").ordered
        expect(provider).to receive(:create_snapshot).with("srv-1", match(/\Aserveme-cloud-\d{8}-\d{4}\z/)).ordered.and_return("snap-2")
        expect(provider).to receive(:wait_for_snapshot).with("snap-2").ordered
        expect(provider).to receive(:destroy_server).with("srv-1").ordered
        expect(provider).to receive(:delete_old_snapshots).with("snap-2").ordered.and_return(1)

        worker.perform("hetzner", "fsn1")

        expect(vm).to have_received(:image_ready?).twice
        expect(redis).to have_received(:del).with("cloud_snapshot")
      end

      it "destroys the VM without snapshotting when the image never becomes ready" do
        allow(vm).to receive(:image_ready?).and_return(false)

        worker.perform("hetzner", "fsn1")

        expect(vm).to have_received(:image_ready?).exactly(180).times
        expect(provider).to have_received(:destroy_server).with("srv-1")
        expect(provider).not_to have_received(:halt_server)
        expect(provider).not_to have_received(:create_snapshot)
        expect(redis).to have_received(:del).with("cloud_snapshot")
      end

      it "releases the lock when snapshotting fails" do
        allow(vm).to receive(:image_ready?).and_return(true)
        allow(provider).to receive(:create_snapshot).and_raise(RuntimeError, "api down")

        expect { worker.perform("hetzner", "fsn1") }.to raise_error(RuntimeError, "api down")
        expect(redis).to have_received(:del).with("cloud_snapshot")
      end
    end
  end
end
