# typed: false
# frozen_string_literal: true

require "spec_helper"

describe WarmPool do
  let(:docker_host) { create(:docker_host) }
  let(:status) { "hostname: x\nversion : 100/24 100 secure\nmap     : ctf_turbine at: 0 x, 0 y, 0 z\n" }

  define_method(:pool_server) do |attrs = {}|
    server = create(:cloud_server, { cloud_provider: "remote_docker", cloud_location: docker_host.id.to_s, cloud_status: "warm", active: false }.merge(attrs))
    server.update_columns(cloud_provider_id: "#{docker_host.id}:res-0-cloud-#{server.id}")
    server
  end

  before do
    Rails.cache.clear
    SiteSetting.set("warm_pool_size", "1")
    allow($lock).to receive(:synchronize).and_yield
    allow(DockerImageReadiness).to receive(:stale?).and_return(false)
    allow(Server).to receive(:latest_version).and_return(100)
  end

  it "keeps one server per host unless the site setting says otherwise" do
    SiteSetting.where(key: "warm_pool_size").delete_all
    Rails.cache.clear
    expect(described_class.size).to eq(1)

    SiteSetting.set("warm_pool_size", "0")
    expect(described_class.size).to eq(0)
  end

  describe ".fill" do
    it "starts a warming container when the pool is short" do
      expect(CloudServerProvisionWorker).to receive(:perform_async)

      described_class.fill(docker_host)

      server = CloudServer.last
      expect(server.cloud_status).to eq("warming")
      expect(server.cloud_reservation_id).to be_nil
      expect(server.active).to be(false)
    end

    it "does nothing when the pool is full, switched off, or the image is stale" do
      expect(CloudServerProvisionWorker).not_to receive(:perform_async)

      pool_server
      described_class.fill(docker_host)
      SiteSetting.set("warm_pool_size", "0")
      described_class.fill(create(:docker_host))
      SiteSetting.set("warm_pool_size", "1")
      allow(DockerImageReadiness).to receive(:stale?).and_return(true)
      described_class.fill(create(:docker_host))
    end

    it "leaves room for reservations on a full host" do
      docker_host.update!(max_containers: 1)
      create(:reservation, server: create(:cloud_server, cloud_provider: "remote_docker", cloud_location: docker_host.id.to_s))
      expect(CloudServerProvisionWorker).not_to receive(:perform_async)

      described_class.fill(docker_host)
    end
  end

  describe ".trim and .drain" do
    it "trims the pool when reservations starting soon fill the host" do
      docker_host.update!(max_containers: 1)
      server = pool_server
      create(:reservation, server: create(:cloud_server, cloud_provider: "remote_docker", cloud_location: docker_host.id.to_s),
                           starts_at: 5.minutes.from_now, ends_at: 1.hour.from_now)
      expect(CloudServerDestroyWorker).to receive(:perform_async).with(server.id)

      described_class.trim(docker_host)

      expect(server.reload.cloud_status).to eq("destroyed")
    end

    it "keeps the pool when the host has room" do
      server = pool_server
      expect(CloudServerDestroyWorker).not_to receive(:perform_async)

      described_class.trim(docker_host)

      expect(server.reload.cloud_status).to eq("warm")
    end

    it "drains warm and warming servers of one host" do
      servers = [ pool_server, pool_server(cloud_status: "warming") ]
      elsewhere = create(:cloud_server, cloud_provider: "remote_docker", cloud_location: create(:docker_host).id.to_s, cloud_status: "warm")
      allow(CloudServerDestroyWorker).to receive(:perform_async)

      described_class.drain(docker_host)

      expect(servers.map { |server| server.reload.cloud_status }).to all(eq("destroyed"))
      expect(elsewhere.reload.cloud_status).to eq("warm")
    end
  end

  describe ".check" do
    it "marks a warming server warm once it idles on the idle map" do
      server = pool_server(cloud_status: "warming")
      allow_any_instance_of(CloudServer).to receive(:rcon_exec).with("status").and_return(status)

      described_class.check(server)

      expect(server.reload.cloud_status).to eq("warm")
    end

    it "destroys a warm server that fails twice in a row" do
      server = pool_server
      allow_any_instance_of(CloudServer).to receive(:rcon_exec).and_return(nil)
      expect(CloudServerDestroyWorker).to receive(:perform_async).with(server.id).once

      described_class.check(server)
      expect(server.reload.cloud_status).to eq("warm")
      described_class.check(server)
      expect(server.reload.cloud_status).to eq("destroyed")
    end

    it "treats an outdated TF2 version as a failure" do
      server = pool_server
      allow(Server).to receive(:latest_version).and_return(101)
      allow_any_instance_of(CloudServer).to receive(:rcon_exec).and_return(status)

      expect(described_class.healthy?(server)).to be(false)
    end

    it "destroys servers that are old, surplus, or on an inactive host" do
      old = pool_server
      old.update_columns(created_at: 13.hours.ago)
      surplus_host = create(:docker_host)
      surplus = create(:cloud_server, cloud_provider: "remote_docker", cloud_location: surplus_host.id.to_s, cloud_status: "warm")
      create(:cloud_server, cloud_provider: "remote_docker", cloud_location: surplus_host.id.to_s, cloud_status: "warm")
      inactive_host = create(:docker_host, active: false)
      orphan = create(:cloud_server, cloud_provider: "remote_docker", cloud_location: inactive_host.id.to_s, cloud_status: "warm")
      allow(CloudServerDestroyWorker).to receive(:perform_async)

      [ old, surplus, orphan ].each { |server| described_class.check(server) }

      expect([ old, surplus, orphan ].map { |server| server.reload.cloud_status }).to all(eq("destroyed"))
    end

    it "gives up on a server that is still warming after three minutes" do
      server = pool_server(cloud_status: "warming")
      server.update_columns(created_at: 4.minutes.ago)
      allow_any_instance_of(CloudServer).to receive(:rcon_exec).and_return(nil)
      expect(CloudServerDestroyWorker).to receive(:perform_async).with(server.id)

      described_class.check(server)
    end

    it "pushes the idle config again when a warming server has not picked it up" do
      server = pool_server(cloud_status: "warming", cloud_ssh_ready_at: 1.minute.ago)
      allow_any_instance_of(CloudServer).to receive(:rcon_exec).and_return(nil)
      expect_any_instance_of(CloudServer).to receive(:write_warm_pool_configuration)

      described_class.check(server)

      expect(server.reload.cloud_status).to eq("warming")
    end

    it "leaves a claimed server alone" do
      server = pool_server(cloud_status: "ready")
      expect_any_instance_of(CloudServer).not_to receive(:rcon_exec)

      described_class.check(server)
    end
  end

  describe ".claim" do
    it "hands out a warm server once" do
      server = pool_server
      pool_server(cloud_status: "warming")

      claimed = described_class.claim(docker_host)

      expect(claimed).to eq(server)
      expect(claimed.cloud_status).to eq("ssh_ready")
      expect(claimed.claimed_from_pool?).to be(true)
      expect(claimed.cloud_created_at).to be_within(5.seconds).of(Time.current)
      expect(described_class.claim(docker_host)).to be_nil
    end
  end

  describe ".start_cold" do
    it "replaces the warm container with a freshly provisioned one" do
      server = pool_server(cloud_status: "ssh_ready")
      reservation = create(:reservation, server: server, rcon: "reservationrcon")
      provider = instance_double(CloudProvider::RemoteDocker)
      allow(CloudProvider).to receive(:for).with("remote_docker").and_return(provider)
      expect(provider).to receive(:destroy_server).with("#{docker_host.id}:res-0-cloud-#{server.id}").and_return(true)
      expect(CloudServerProvisionWorker).to receive(:perform_async).with(server.id)

      described_class.start_cold(server, reservation)

      expect(server.reload).to have_attributes(cloud_provider_id: nil, cloud_status: "provisioning", rcon: "reservationrcon")
      expect(server.claimed_from_pool?).to be(false)
    end

    it "raises when the warm container cannot be removed, leaving the server claimed" do
      server = pool_server(cloud_status: "ssh_ready")
      reservation = create(:reservation, server: server)
      provider = instance_double(CloudProvider::RemoteDocker, destroy_server: false)
      allow(CloudProvider).to receive(:for).with("remote_docker").and_return(provider)
      expect(CloudServerProvisionWorker).not_to receive(:perform_async)

      expect { described_class.start_cold(server, reservation) }.to raise_error(/Could not remove/)
      expect(server.reload.claimed_from_pool?).to be(true)
    end
  end
end
