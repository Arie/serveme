# typed: false
# frozen_string_literal: true

require 'spec_helper'

describe CronWorker do
  let(:reservation) { build_stubbed :reservation }

  before do
    condenser = double.as_null_object
    server = double(:server, id: 1, rcon_auth: true, rcon_disconnect: true, condenser: condenser)
    reservation.stub(server: server)
    allow(ServerMetric).to receive(:new)
  end

  describe '#end_past_reservations' do
    it 'tells unended past reservations to end' do
      reservation = create :reservation, provisioned: true
      reservation.update_columns(ends_at: 1.minute.ago)
      ReservationWorker.should_receive(:perform_async).with(reservation.id, 'end')
      CronWorker.perform_async
    end
  end

  describe '#end_past_cloud_reservations' do
    it 'ends past unprovisioned cloud server reservations' do
      cloud_server = create(:cloud_server, cloud_status: 'ready')
      reservation = create(:reservation, server: cloud_server, provisioned: false)
      reservation.update_columns(ends_at: 1.minute.ago)

      ReservationWorker.should_receive(:perform_async).with(reservation.id, 'end')
      CronWorker.perform_async
    end

    it 'does not end past unprovisioned non-cloud reservations' do
      reservation = create(:reservation, provisioned: false)
      reservation.update_columns(ends_at: 1.minute.ago)

      ReservationWorker.should_not_receive(:perform_async).with(reservation.id, 'end')
      CronWorker.perform_async
    end

    it 'does not end cloud reservations where cloud_status is destroyed' do
      cloud_server = create(:cloud_server, cloud_status: 'destroyed')
      reservation = create(:reservation, server: cloud_server, provisioned: false)
      reservation.update_columns(ends_at: 1.minute.ago)

      ReservationWorker.should_not_receive(:perform_async).with(reservation.id, 'end')
      CronWorker.perform_async
    end
  end

  describe '#maintain_warm_pool' do
    it 'checks every pool server and fills active hosts when the pool is switched on' do
      docker_host = create(:docker_host)
      pooled = create(:cloud_server, cloud_status: 'warm')
      create(:cloud_server, cloud_status: 'ready')
      allow(WarmPool).to receive(:size).and_return(1)

      expect(WarmPoolWorker).to receive(:perform_async).with('check', pooled.id).once
      expect(WarmPoolWorker).to receive(:perform_async).with('fill', docker_host.id).once

      described_class.new.maintain_warm_pool
    end

    it 'does not fill when the pool is switched off' do
      create(:docker_host)
      allow(WarmPool).to receive(:size).and_return(0)

      expect(WarmPoolWorker).not_to receive(:perform_async)

      described_class.new.maintain_warm_pool
    end
  end

  describe '#start_active_reservations' do
    it 'tells unstarted active reservations to start' do
      reservation = create :reservation, starts_at: 1.minute.ago, provisioned: false
      ReservationWorker.should_receive(:perform_async).with(reservation.id, 'start')
      CronWorker.perform_async
    end
  end

  describe 'async fan-out of reservation transitions' do
    it 'bulk-enqueues an end job per due reservation instead of ending them inline' do
      reservation = create :reservation, provisioned: true
      reservation.update_columns(ends_at: 1.minute.ago)

      expect(ReservationTransitionWorker).to receive(:perform_bulk).with([ [ reservation.id, 'end' ] ])
      CronWorker.new.end_past_reservations
    end

    it 'bulk-enqueues a start job per due reservation instead of starting them inline' do
      reservation = create :reservation, starts_at: 1.minute.ago, provisioned: false

      expect(ReservationTransitionWorker).to receive(:perform_bulk).with([ [ reservation.id, 'start' ] ])
      CronWorker.new.start_active_reservations
    end
  end

  describe '#check_active_reservations' do
    it 'triggers the active reservation checker worker for active reservations' do
      reservation = create :reservation, provisioned: true, ended: false
      ActiveReservationsCheckerWorker.should_receive(:perform_async).with([ reservation.id ])
      CronWorker.perform_async
    end
  end

  describe '#broadcast_players_update' do
    let(:worker) { CronWorker.new }
    let(:servers_with_players) { [] }

    before do
      allow(CurrentPlayersService).to receive(:expire_cache)
      allow(CurrentPlayersService).to receive(:all_servers_with_current_players).and_return(servers_with_players)
      allow(CurrentPlayersService).to receive(:distance_unit_for_region).and_return('km')
    end

    it 'broadcasts to both regular and admin streams (classic + v2 variant)' do
      expect(Turbo::StreamsChannel).to receive(:broadcast_replace_to).with(
        "players",
        target: "players-content",
        partial: "players/players_content",
        locals: {
          servers_with_players: servers_with_players,
          distance_unit: 'km'
        }
      )
      expect(Turbo::StreamsChannel).to receive(:broadcast_replace_to).with(
        "players", :v2,
        target: "players-content",
        html: kind_of(String)
      )

      expect(Turbo::StreamsChannel).to receive(:broadcast_replace_to).with(
        "admin-players",
        target: "admin-players-content",
        partial: "players/admin_players_content",
        locals: {
          servers_with_players: servers_with_players,
          distance_unit: 'km'
        }
      )
      expect(Turbo::StreamsChannel).to receive(:broadcast_replace_to).with(
        "admin-players", :v2,
        target: "admin-players-content",
        html: kind_of(String)
      )

      worker.broadcast_players_update
    end

    it 'expires the current players cache before broadcasting' do
      allow(Turbo::StreamsChannel).to receive(:broadcast_replace_to)

      expect(CurrentPlayersService).to receive(:expire_cache)

      worker.broadcast_players_update
    end
  end
end
