# typed: strict
# frozen_string_literal: true

class DockerHost < ActiveRecord::Base
  extend T::Sig

  VIRTUAL_ID_OFFSET = 1_000_000_000

  SETUP_STATUSES = %w[pending vm_created dns_configured ssh_verified provisioned ssl_verified ready].freeze
  PROVIDERS = %w[hetzner vultr].freeze

  belongs_to :location
  has_many :setup_logs, class_name: "DockerHostSetupLog", dependent: :destroy

  geocoded_by :ip do |host, results|
    if (result = results.first)
      host.latitude = result.latitude if result.latitude
      host.longitude = result.longitude if result.longitude
    end
  end
  after_validation :geocode, if: :should_geocode?

  validates :city, :hostname, presence: true
  validates :ip, presence: true, unless: :provider?
  validates :hostname, uniqueness: true
  # Both end up in root shell scripts and the Caddyfile during setup
  validates :hostname, format: { with: /\A[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+\z/i }
  validates :ssh_user, format: { with: /\A[a-z_][a-z0-9_-]{0,31}\z/ }, allow_nil: true
  validates :start_port, numericality: { greater_than_or_equal_to: 27015 }
  validates :setup_status, inclusion: { in: SETUP_STATUSES }
  normalizes :provider, with: ->(v) { v.presence }
  validates :provider, inclusion: { in: PROVIDERS }, allow_nil: true
  validates :provider_location, presence: true, if: :provider?
  scope :active, -> { where(active: true) }
  scope :ordered, -> { eager_load(:location).order("locations.name", :city, :hostname) }

  sig { returns(Integer) }
  def port_range_end
    span = ((max_containers || 4) + 1) * 10
    T.must(start_port) + [ span, 100 ].max
  end

  sig { returns(T::Boolean) }
  def provider?
    provider.present?
  end

  sig { returns(T::Boolean) }
  def hetzner?
    provider == "hetzner"
  end

  sig { returns(T::Boolean) }
  def serveme_hostname?
    hostname.to_s.end_with?(".serveme.tf")
  end

  sig { params(block: T.proc.params(ssh: T.untyped).returns(T.untyped)).returns(T.untyped) }
  def with_ssh(&block)
    opts = { timeout: 5, keepalive: true, keepalive_interval: 5, keepalive_maxcount: 2, bind_address: "0.0.0.0", port: ssh_port }

    if provider?
      key_data = CloudServer.ssh_private_keys
      if key_data.any?
        opts[:key_data] = key_data
        opts[:keys_only] = true
      end
      opts[:verify_host_key] = :never
    end

    Net::SSH.start(hostname, ssh_user, **opts, &block)
  end

  sig { returns(Integer) }
  def virtual_server_id
    VIRTUAL_ID_OFFSET + id
  end

  sig { params(server_id: T.any(String, Integer)).returns(T::Boolean) }
  def self.docker_host_id?(server_id)
    server_id.to_i >= VIRTUAL_ID_OFFSET
  end

  sig { params(server_id: T.any(String, Integer)).returns(DockerHost) }
  def self.find_by_virtual_id(server_id)
    find(server_id.to_i - VIRTUAL_ID_OFFSET)
  end

  sig { params(starts_at: T.any(Time, ActiveSupport::TimeWithZone), ends_at: T.any(Time, ActiveSupport::TimeWithZone)).returns(T::Hash[String, Integer]) }
  def self.container_counts_during(starts_at, ends_at)
    Reservation.joins(:server)
      .where(servers: { type: "CloudServer", cloud_provider: "remote_docker" })
      .where.not(servers: { cloud_status: "destroyed" })
      .where("reservations.starts_at < ? AND reservations.ends_at > ?", ends_at, starts_at)
      .group("servers.cloud_location").count
  end

  sig { params(starts_at: T.any(Time, ActiveSupport::TimeWithZone), ends_at: T.any(Time, ActiveSupport::TimeWithZone)).returns(T::Array[DockerHost]) }
  def self.available_during(starts_at, ends_at)
    return [] if DockerImageReadiness.stale?

    counts = container_counts_during(starts_at, ends_at)
    active.ordered.reject { |dh| counts.fetch(dh.id.to_s, 0) >= (dh.max_containers || 4) }
  end

  sig { params(starts_at: T.any(Time, ActiveSupport::TimeWithZone), ends_at: T.any(Time, ActiveSupport::TimeWithZone)).returns(Integer) }
  def container_count_during(starts_at, ends_at)
    Reservation.joins(:server)
      .where(servers: { type: "CloudServer", cloud_provider: "remote_docker", cloud_location: id.to_s })
      .where.not(servers: { cloud_status: "destroyed" })
      .where("reservations.starts_at < ? AND reservations.ends_at > ?", ends_at, starts_at)
      .count
  end

  sig { params(starts_at: T.any(Time, ActiveSupport::TimeWithZone), ends_at: T.any(Time, ActiveSupport::TimeWithZone)).returns(T::Boolean) }
  def full_during?(starts_at, ends_at)
    container_count_during(starts_at, ends_at) >= (max_containers || 4)
  end

  sig { returns(Integer) }
  def current_container_count
    container_count_during(Time.current, Time.current)
  end

  sig { returns(T::Boolean) }
  def full?
    full_during?(Time.current, Time.current)
  end

  private

  sig { returns(T::Boolean) }
  def should_geocode?
    ip.present? && ip_changed?
  end
end
