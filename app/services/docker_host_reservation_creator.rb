# typed: true
# frozen_string_literal: true

class DockerHostReservationCreator
  extend T::Sig

  sig { returns(User) }
  attr_reader :user

  sig { returns(Integer) }
  attr_reader :docker_host_id

  sig { returns(T.untyped) }
  attr_reader :reservation_params

  sig { params(user: User, docker_host_id: Integer, reservation_params: T.untyped).void }
  def initialize(user:, docker_host_id:, reservation_params:)
    @user = user
    @docker_host_id = docker_host_id
    @reservation_params = reservation_params
  end

  sig { params(docker_host_id: Integer).returns(String) }
  def self.lock_key(docker_host_id)
    "cloud-reservation-docker-host-#{docker_host_id}"
  end

  sig { returns(Reservation) }
  def create!
    $lock.synchronize(self.class.lock_key(docker_host_id), retries: 5, initial_wait: 0.1, expiry: 30) do
      docker_host = DockerHost.active.find(docker_host_id)
      starts_at = reservation_params[:starts_at].present? ? Time.zone.parse(reservation_params[:starts_at].to_s) : Time.current
      ends_at = reservation_params[:ends_at].present? ? Time.zone.parse(reservation_params[:ends_at].to_s) : 2.hours.from_now

      if docker_host.full_during?(starts_at, ends_at)
        raise CapacityError, "This location is at full capacity for the selected time. Please choose another server."
      end

      reservation = T.cast(user.reservations.build(reservation_params.except(:server_id)), Reservation)
      future_start = reservation_params[:starts_at].present? && Time.zone.parse(reservation_params[:starts_at].to_s)&.future?
      warm_server = WarmPool.claim(docker_host) unless future_start
      cloud_server = warm_server || build_cloud_server
      reservation.server = cloud_server
      reservation.starts_at = future_start ? reservation_params[:starts_at] : Time.current
      reservation.ends_at = ends_at

      if reservation.save
        cloud_server.update!(cloud_reservation_id: reservation.id)
        schedule_provisioning(cloud_server, reservation, future_start)
        WarmPool.trim(docker_host) unless warm_server
        reservation
      else
        warm_server ? WarmPool.release(warm_server) : cloud_server.destroy
        raise ValidationError.new("Reservation invalid", reservation)
      end
    end
  rescue RemoteLock::Error
    raise CapacityError, "Server is busy, please try again."
  end

  class CapacityError < StandardError; end

  class ValidationError < StandardError
    extend T::Sig

    sig { returns(Reservation) }
    attr_reader :reservation

    sig { params(message: String, reservation: Reservation).void }
    def initialize(message, reservation)
      @reservation = reservation
      super(message)
    end
  end

  private

  sig { returns(CloudServer) }
  def build_cloud_server
    rcon = reservation_params[:rcon].presence || SecureRandom.hex(8)
    CloudServer.build_for_location("remote_docker", docker_host_id.to_s, rcon: rcon).tap(&:save!)
  end

  sig { params(cloud_server: CloudServer, reservation: Reservation, future_start: T.nilable(T::Boolean)).void }
  def schedule_provisioning(cloud_server, reservation, future_start)
    if cloud_server.claimed_from_pool?
      ReservationWorker.perform_async(reservation.id, "start")
      WarmPoolWorker.perform_async("fill", docker_host_id)
    elsif !future_start
      CloudServerProvisionWorker.perform_async(cloud_server.id)
    end
  end
end
