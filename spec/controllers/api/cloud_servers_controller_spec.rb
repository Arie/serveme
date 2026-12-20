# typed: false
# frozen_string_literal: true

require 'spec_helper'

describe Api::CloudServersController do
  let(:reservation) { create(:reservation) }
  let(:callback_token) { SecureRandom.hex(32) }
  let(:cloud_server) { create(:cloud_server, cloud_status: 'provisioning', cloud_reservation_id: reservation.id, cloud_callback_token: callback_token) }

  describe 'POST #ready' do
    context 'with ssh_ready status' do
      it 'sets cloud_status to ssh_ready and enqueues ReservationWorker' do
        ReservationWorker.should_receive(:perform_async).with(reservation.id, 'start')
        request.headers['X-Callback-Token'] = callback_token
        post :ready, params: { id: cloud_server.id, status: 'ssh_ready' }

        expect(response).to have_http_status(:ok)
        expect(cloud_server.reload.cloud_status).to eq('ssh_ready')
      end

      it 'stores the reported ssh host key' do
        allow(ReservationWorker).to receive(:perform_async)
        request.headers['X-Callback-Token'] = callback_token
        post :ready, params: { id: cloud_server.id, status: 'ssh_ready', ssh_host_key: 'ssh-rsa AAAAB3Nza+/x==' }

        expect(cloud_server.reload.cloud_ssh_host_key).to eq('ssh-rsa AAAAB3Nza+/x==')
      end

      it 'ignores a host key that is not an RSA public key' do
        allow(ReservationWorker).to receive(:perform_async)
        request.headers['X-Callback-Token'] = callback_token
        post :ready, params: { id: cloud_server.id, status: 'ssh_ready', ssh_host_key: "ssh-ed25519 AAAA\n1.2.3.4 ssh-rsa AAAA" }

        expect(cloud_server.reload.cloud_status).to eq('ssh_ready')
        expect(cloud_server.cloud_ssh_host_key).to be_nil
      end

      it 'does not replace the host key on a repeated callback' do
        cloud_server.update_columns(cloud_status: 'ssh_ready', cloud_ssh_host_key: 'ssh-rsa AAAAfirst')
        request.headers['X-Callback-Token'] = callback_token
        post :ready, params: { id: cloud_server.id, status: 'ssh_ready', ssh_host_key: 'ssh-rsa AAAAsecond' }

        expect(cloud_server.reload.cloud_ssh_host_key).to eq('ssh-rsa AAAAfirst')
      end
    end

    context 'with tf2_ready status' do
      it 'marks the cloud server ready and starts rcon polling' do
        expect(CloudServerRconPollWorker).to receive(:perform_async).with(reservation.id)
        request.headers['X-Callback-Token'] = callback_token
        post :ready, params: { id: cloud_server.id, status: 'tf2_ready' }

        expect(response).to have_http_status(:ok)
        expect(cloud_server.reload.cloud_status).to eq('ready')
        expect(reservation.reload.provisioned).to eq(false)
      end

      it 'does not start rcon polling if reservation is already provisioned' do
        reservation.update_columns(provisioned: true)
        expect(CloudServerRconPollWorker).not_to receive(:perform_async)
        request.headers['X-Callback-Token'] = callback_token
        post :ready, params: { id: cloud_server.id, status: 'tf2_ready' }

        expect(response).to have_http_status(:ok)
      end
    end

    context 'when reservation has already ended (e.g. cancelled mid-provision)' do
      before { reservation.update_columns(ended: true) }

      it 'does not flip the cloud server back to ready/active on tf2_ready' do
        cloud_server.update_columns(cloud_status: 'ssh_ready', active: false)
        expect(CloudServerRconPollWorker).not_to receive(:perform_async)

        request.headers['X-Callback-Token'] = callback_token
        post :ready, params: { id: cloud_server.id, status: 'tf2_ready' }

        expect(response).to have_http_status(:ok)
        cloud_server.reload
        expect(cloud_server.cloud_status).to eq('ssh_ready')
        expect(cloud_server.active).to eq(false)
      end

      it 'does not transition cloud server to ssh_ready on ssh_ready' do
        cloud_server.update_columns(cloud_status: 'provisioning')
        expect(ReservationWorker).not_to receive(:perform_async)

        request.headers['X-Callback-Token'] = callback_token
        post :ready, params: { id: cloud_server.id, status: 'ssh_ready' }

        expect(response).to have_http_status(:ok)
        expect(cloud_server.reload.cloud_status).to eq('provisioning')
      end
    end

    it 'returns unauthorized with missing token' do
      post :ready, params: { id: cloud_server.id }

      expect(response).to have_http_status(:unauthorized)
    end

    it 'returns unauthorized with wrong token' do
      request.headers['X-Callback-Token'] = 'wrong-token'
      post :ready, params: { id: cloud_server.id }

      expect(response).to have_http_status(:unauthorized)
    end

    context 'for a warm pool server' do
      let(:cloud_server) { create(:cloud_server, cloud_status: 'warming', cloud_reservation_id: nil, cloud_callback_token: callback_token) }

      before { request.headers['X-Callback-Token'] = callback_token }

      it 'stores the host key and prepares the idle config on ssh_ready, once' do
        expect(WarmPoolWorker).to receive(:perform_async).with('prepare', cloud_server.id).once
        expect(ReservationWorker).not_to receive(:perform_async)

        2.times { post :ready, params: { id: cloud_server.id, status: 'ssh_ready', ssh_host_key: 'ssh-rsa AAAAB3Nza+/x==' } }

        expect(response).to have_http_status(:ok)
        expect(cloud_server.reload).to have_attributes(cloud_status: 'warming', cloud_ssh_host_key: 'ssh-rsa AAAAB3Nza+/x==')
      end

      it 'schedules a health check on tf2_ready' do
        expect(WarmPoolWorker).to receive(:perform_in).with(5.seconds, 'check', cloud_server.id)

        post :ready, params: { id: cloud_server.id, status: 'tf2_ready' }

        expect(cloud_server.reload.cloud_status).to eq('warming')
      end
    end

    it 'ignores callbacks from a destroyed warm pool server' do
      cloud_server.update_columns(cloud_status: 'destroyed', cloud_reservation_id: nil)
      request.headers['X-Callback-Token'] = callback_token
      expect(WarmPoolWorker).not_to receive(:perform_async)

      post :ready, params: { id: cloud_server.id, status: 'ssh_ready' }

      expect(response).to have_http_status(:ok)
    end

    it 'returns not found for non-existent server' do
      request.headers['X-Callback-Token'] = callback_token
      post :ready, params: { id: 999999 }

      expect(response).to have_http_status(:not_found)
    end
  end
end
