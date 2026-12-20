# typed: false
# frozen_string_literal: true

require "spec_helper"

describe DockerHostReservationCreator do
  let(:user) { create(:user) }
  let(:location) { create(:location) }
  let(:docker_host) { create(:docker_host, location: location) }

  let(:reservation_params) do
    ActionController::Parameters.new(
      password: "testpass",
      rcon: "testrcon",
      server_id: "dh-#{docker_host.id}",
      enable_plugins: "1",
      auto_end: "1",
      starts_at: Time.current.to_s,
      ends_at: 2.hours.from_now.to_s
    ).permit!
  end

  subject do
    described_class.new(
      user: user,
      docker_host_id: docker_host.id,
      reservation_params: reservation_params
    )
  end

  it "refuses inactive docker hosts" do
    docker_host.update!(active: false)

    expect { subject.create! }.to raise_error(ActiveRecord::RecordNotFound)
    expect(CloudServer.count).to eq(0)
  end

  describe "#create!" do
    it "creates a CloudServer and Reservation" do
      expect(CloudServerProvisionWorker).to receive(:perform_async)

      reservation = subject.create!

      expect(reservation).to be_persisted
      expect(reservation.server).to be_a(CloudServer)
      expect(reservation.server.cloud_provider).to eq("remote_docker")
      expect(reservation.server.cloud_location).to eq(docker_host.id.to_s)
      expect(reservation.server.ip).to eq(docker_host.ip)
      expect(reservation.user).to eq(user)
      expect(reservation.password).to eq("testpass")
    end

    it "does not provision immediately for future reservations" do
      future_time = 1.hour.from_now
      params = reservation_params.merge(starts_at: future_time.iso8601)
      creator = described_class.new(user: user, docker_host_id: docker_host.id, reservation_params: params)

      expect(CloudServerProvisionWorker).not_to receive(:perform_async)

      creator.create!
    end

    it "raises CapacityError when docker host is full" do
      allow_any_instance_of(DockerHost).to receive(:full_during?).and_return(true)

      expect { subject.create! }.to raise_error(DockerHostReservationCreator::CapacityError)
    end

    it "destroys the cloud server if reservation save fails" do
      allow_any_instance_of(Reservation).to receive(:save).and_return(false)

      expect { subject.create! }.to raise_error(DockerHostReservationCreator::ValidationError)
      expect(CloudServer.count).to eq(0)
    end

    it "acquires distributed lock on docker host" do
      expect($lock).to receive(:synchronize).with("cloud-reservation-docker-host-#{docker_host.id}", retries: 5, initial_wait: 0.1, expiry: 30).and_call_original
      expect(CloudServerProvisionWorker).to receive(:perform_async)

      subject.create!
    end

    it "raises CapacityError when lock cannot be acquired" do
      allow($lock).to receive(:synchronize).and_raise(RemoteLock::Error)

      expect { subject.create! }.to raise_error(DockerHostReservationCreator::CapacityError, "Server is busy, please try again.")
    end

    context "with a warm pool server" do
      let!(:warm_server) do
        server = create(:cloud_server, cloud_provider: "remote_docker", cloud_location: docker_host.id.to_s, cloud_status: "warm", active: false, rcon: "poolrcon")
        server.update_columns(cloud_provider_id: "#{docker_host.id}:res-0-cloud-#{server.id}")
        server
      end

      before do
        SiteSetting.set("warm_pool_size", "1")
        allow(WarmPoolWorker).to receive(:perform_async)
      end

      it "claims it and starts the reservation without provisioning" do
        expect(CloudServerProvisionWorker).not_to receive(:perform_async)
        expect(ReservationWorker).to receive(:perform_async).with(kind_of(Integer), "start")
        expect(WarmPoolWorker).to receive(:perform_async).with("fill", docker_host.id)

        reservation = subject.create!

        expect(reservation.server).to eq(warm_server)
        expect(warm_server.reload).to have_attributes(cloud_status: "ssh_ready", cloud_reservation_id: reservation.id)
      end

      it "boots a fresh container for a future start and leaves the pool alone" do
        expect(CloudServerProvisionWorker).not_to receive(:perform_async)
        expect(ReservationWorker).not_to receive(:perform_async)

        described_class.new(user: user, docker_host_id: docker_host.id, reservation_params: reservation_params.merge(starts_at: 1.hour.from_now.iso8601, ends_at: 3.hours.from_now.iso8601)).create!

        expect(warm_server.reload.cloud_status).to eq("warm")
      end

      it "gives up the pool's slot when a fresh container fills the host" do
        docker_host.update!(max_containers: 1)
        warm_server.update_columns(cloud_status: "warming")
        allow(CloudServerProvisionWorker).to receive(:perform_async)
        expect(CloudServerDestroyWorker).to receive(:perform_async).with(warm_server.id)

        reservation = subject.create!

        expect(reservation.server).not_to eq(warm_server)
        expect(warm_server.reload.cloud_status).to eq("destroyed")
      end

      it "returns it to the pool if the reservation is invalid" do
        allow_any_instance_of(Reservation).to receive(:save).and_return(false)

        expect { subject.create! }.to raise_error(DockerHostReservationCreator::ValidationError)
        expect(warm_server.reload).to have_attributes(cloud_status: "warm", cloud_reservation_id: nil)
      end
    end
  end
end
