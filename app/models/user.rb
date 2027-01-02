# typed: true
# frozen_string_literal: true

require "securerandom"

class User < ActiveRecord::Base
  extend T::Sig
  devise :omniauthable, :rememberable, :trackable

  STEAM_PROVIDER = "steam"

  attribute :provider, default: STEAM_PROVIDER

  has_many :reservations
  has_many :log_uploads, through: :reservations
  has_many :group_users, -> { where(expires_at: nil).or(where(expires_at: Time.current..)) }
  has_many :groups,   through: :group_users
  has_many :servers,  through: :groups
  has_many :orders
  has_many :paypal_orders
  has_many :stripe_orders
  has_many :reservation_players, primary_key: :uid, foreign_key: :steam_uid
  has_many :player_statistics,   primary_key: :uid, foreign_key: :steam_uid
  has_many :vouchers,            foreign_key: :created_by_id
  has_many :map_uploads
  has_one :file_upload_permission, dependent: :destroy
  geocoded_by :current_sign_in_ip
  validates :locale, inclusion: { in: Locales::NAMES.keys }, allow_nil: true
  normalizes :locale, with: ->(locale) { locale.presence }
  before_save :geocode, if: :current_sign_in_ip_changed_and_ipv4?

  sig { returns(T.nilable(String)) }
  def logs_tf_api_key
    super&.strip
  end

  sig { returns(T.nilable(String)) }
  def demos_tf_api_key
    super&.strip
  end

  sig { params(auth: T.untyped, _signed_in_resource: T.nilable(String)).returns(User) }
  def self.find_for_steam_auth(auth, _signed_in_resource = nil)
    user = User.where(provider: auth.provider, uid: auth.uid).first
    if user
      user.update(name: auth.info.name, nickname: auth.info.nickname)
    else
      user = User.create(name: auth.info.name,
                         nickname: auth.info.nickname,
                         provider: auth.provider,
                         uid: auth.uid)
    end
    user
  end

  sig { returns(String) }
  def steam_profile_url
    "https://steamcommunity.com/profiles/#{uid.to_i}"
  end

  sig { params(size: Symbol).returns(String) }
  def steam_avatar_url(size = :medium)
    steam_id = SteamCondenser::Community::SteamId.new(uid.to_i)
    case size
    when :full
      steam_id.full_avatar_url
    when :medium
      steam_id.medium_avatar_url
    else
      steam_id.medium_avatar_url
    end
  rescue SteamCondenser::Error::Timeout, Net::ReadTimeout, Faraday::TimeoutError => e
    Rails.logger.info "Steam API timeout when fetching avatar: #{e.message}"
    "https://avatars.steamstatic.com/fef49e7fa7e1997310d705b2a6158ff8dc1cdfeb_#{size}.jpg"
  rescue StandardError => e
    Rails.logger.error "Failed to fetch Steam avatar: #{e.message}"
    "https://avatars.steamstatic.com/fef49e7fa7e1997310d705b2a6158ff8dc1cdfeb_#{size}.jpg"
  end

  sig { returns(T::Boolean) }
  def donator?
    @donator ||= group_ids.include?(Group.donator_group.id)
  end

  sig { returns(T::Boolean) }
  def admin?
    @admin ||= group_ids.include?(Group.admin_group.id)
  end

  sig { returns(T::Boolean) }
  def league_admin?
    @league_admin ||= group_ids.include?(Group.league_admin_group.id)
  end

  sig { returns(T::Boolean) }
  def config_admin?
    @config_admin ||= admin? || league_admin? || group_ids.include?(Group.config_admin_group.id)
  end

  sig { returns(T::Boolean) }
  def streamer?
    @streamer ||= group_ids.include?(Group.streamer_group.id)
  end

  sig { returns(T::Boolean) }
  def language_reviewer?
    @language_reviewer ||= group_ids.include?(Group.language_reviewer_group.id)
  end

  sig { returns(T::Boolean) }
  def trusted_api?
    @trusted_api ||= group_ids.include?(Group.trusted_api_group.id)
  end

  sig { returns(T.nilable(T::Boolean)) }
  def banned?
    return false if ReservationPlayer.whitelisted_uid?(uid)

    !!(ReservationPlayer.banned_uid?(uid) || ReservationPlayer.banned_ip?(current_sign_in_ip))
  end

  sig { returns(T.nilable(String)) }
  def ban_reason
    return nil if ReservationPlayer.whitelisted_uid?(uid)

    uid_reason = ReservationPlayer.banned_uid?(uid)
    return uid_reason if uid_reason

    ip_reason = ReservationPlayer.banned_ip?(current_sign_in_ip)
    ip_reason.is_a?(String) ? ip_reason : nil
  end

  sig { returns(ActiveSupport::Duration) }
  def maximum_reservation_length
    if admin? || donator?
      10.hours
    else
      2.hours
    end
  end

  sig { returns(ActiveSupport::Duration) }
  def reservation_extension_time
    if donator?
      1.hour
    else
      20.minutes
    end
  end

  sig { returns(T.any(Integer, Float, BigDecimal)) }
  def total_reservation_seconds
    # Use counter cache if available, fallback to calculation
    if has_attribute?(:total_reservation_seconds) && read_attribute(:total_reservation_seconds)&.positive?
      read_attribute(:total_reservation_seconds)
    else
      reservations.sum(:duration)
    end
  end

  sig { returns(T::Boolean) }
  def can_use_cloud_servers?
    admin? || donator? || cloud_member?
  end

  sig { returns(T::Boolean) }
  def cloud_member?
    @cloud_member ||= group_ids.include?(Group.cloud_group.id)
  end

  sig { returns(T::Boolean) }
  def cloud_server_access?
    admin? || cloud_member?
  end

  sig { returns(T.nilable(Reservation)) }
  def active_cloud_reservation
    reservations.joins(:server).where(servers: { type: "CloudServer" }).where.not(servers: { cloud_status: "destroyed" }).where(ended: false).first
  end

  sig { returns(T::Boolean) }
  def top10?
    Statistic.top_10_users.key?(self)
  end

  sig { returns(T.nilable(ActiveSupport::TimeWithZone)) }
  def donator_until
    group_users.find_by(group_id: Group.donator_group)&.expires_at
  end

  sig { returns(T::Boolean) }
  def private_server_option?
    @private_server_option ||=
      groups.include?(Group.private_user(self))
  end

  sig { returns(T.nilable(Server)) }
  def private_server
    Group.private_user(self).servers.first
  end

  sig { params(server_id: String).void }
  def private_server_id=(server_id)
    return unless server_id.to_i.positive?

    group_server = Group.private_user(self).group_servers.first_or_initialize
    group_server.server_id = server_id.to_i
    group_server.save!
  end

  sig { returns(T.nilable(T::Boolean)) }
  def current_sign_in_ip_changed_and_ipv4?
    current_sign_in_ip_ipv4? && current_sign_in_ip_changed?
  end

  sig { returns(T.nilable(T::Boolean)) }
  def current_sign_in_ip_ipv4?
    self[:current_sign_in_ip] && IPAddr.new(self[:current_sign_in_ip]).ipv4?
  end

  sig { returns(T.nilable(Geocoder::Result::Base)) }
  def geocoded
    return unless current_sign_in_ip_ipv4?

    @geocoded ||= Geocoder.search(current_sign_in_ip).try(:first)
  end

  sig { returns(T::Boolean) }
  def from_na?
    na_timezone? || na_sign_in_ip?
  end

  sig { returns(T.nilable(T::Boolean)) }
  def banned_country?
    current_sign_in_ip_ipv4? && ReservationPlayer.banned_country?(current_sign_in_ip.to_s)
  end

  sig { returns(T::Boolean) }
  def na_timezone?
    return false unless time_zone

    [ "US & Canada", "Canada", "Chicago", "New_York", "Los_Angeles", "Denver", "Phoenix", "Halifax", "Goose_Bay", "St_Johns", "Anchorage" ].any? do |zone|
      time_zone&.match(/#{zone}/)
    end
  end

  sig { returns(T::Boolean) }
  def na_sign_in_ip?
    geocoded&.data&.[]("continent")&.[]("code") == "NA"
  end

  sig { params(path: String).returns(T::Boolean) }
  def can_upload_to?(path)
    return true if admin?
    return true if config_admin? && File.expand_path(path, "/").start_with?("/cfg/")
    file_upload_permission&.path_allowed?(path) || false
  end

  sig { returns(String) }
  def generate_api_key!
    self.api_key = SecureRandom.hex(16)
    save!
    T.must(api_key)
  end

  sig { returns(String) }
  def self.generate_api_key
    SecureRandom.hex(16)
  end
end
