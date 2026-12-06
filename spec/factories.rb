# typed: false
# frozen_string_literal: true

FactoryBot.define do
  factory :file_upload_permission do
    user
    allowed_paths { [ 'addons/sourcemod/configs/' ] }
  end

  factory :server, class: 'LocalServer' do
    name { 'TF2 1' }
    path { '/tmp' }
    ip { '176.9.138.143' }
    port { '27015' }
    rcon { 'secret' }
    location
    latitude { 51 }
    longitude { 9 }
  end

  factory :cloud_server, class: 'CloudServer' do
    name { 'Cloud Server 1' }
    path { '/home/tf2/hlserver/tf2' }
    ip { '1.2.3.4' }
    port { '27015' }
    rcon { 'cloudsecret' }
    location
    cloud_provider { 'hetzner' }
    cloud_provider_id { 'hetzner-123' }
    cloud_status { 'ready' }
    cloud_location { 'fsn1' }
    cloud_created_at { 5.minutes.ago }
  end

  factory :user do
    uid { '123456789' }
    nickname { 'Terminator' }
    name { 'Joe Sixpack' }
    provider { 'steam' }
    latitude { 52.5 }
    longitude { 5.75 }

    trait :admin do
      after(:create) do |user|
        user.groups << Group.admin_group
      end
    end

    trait :config_admin do
      after(:create) do |user|
        user.groups << Group.config_admin_group
      end
    end
  end

  factory :admin, class: 'User' do
    uid { '1337' }
    nickname { 'Admin' }
    name { 'Admin Abuse' }
    provider { 'steam' }
    groups { [ Group.admin_group ] }
  end

  factory :reservation do
    association :server
    association :user
    association :server_config
    password { 'secret' }
    rcon { 'supersecret' }
    starts_at { 1.minute.ago }
    ends_at { starts_at + 1.hour }

    trait :old do
      after(:create) do |reservation|
        reservation.update_columns(starts_at: 33.days.ago, ends_at: 32.days.ago)
      end
    end

    trait :with_zipfile do
      after(:create) do |reservation|
        blob = ActiveStorage::Blob.create!(
          key: SecureRandom.hex,
          filename: 'foo.zip',
          content_type: 'application/zip',
          byte_size: 100,
          checksum: SecureRandom.hex,
          service_name: 'seaweedfs'
        )
        ActiveStorage::Attachment.create!(
          name: 'zipfile',
          record_type: 'Reservation',
          record_id: reservation.id,
          blob_id: blob.id
        )
      end
    end
  end

  factory :server_config do
    file { 'etf2l_6v6.cfg' }
  end

  factory :group do
    name { 'Super Secret Servers' }
  end

  factory :group_user do
    association :group
    association :user
  end

  factory :group_server do
    association :group
    association :server
  end

  factory :product do
    name { '1 year' }
    days { 366 }
    price { 9.00 }
    currency { 'EUR' }
  end

  factory :paypal_order do
    association :product
    association :user
  end

  factory :stripe_order do
    association :product
    association :user
  end

  factory :server_notification do
    message { 'This is the notification' }
    notification_type { 'public' }
  end

  factory :map_upload do
    association :user
    file do
      temp = Tempfile.new([ 'map', '.bsp' ], MAPS_DIR)
      temp.write('VBSP foobar')
      temp.close
      temp
    end

    trait :legacy do
      name { 'cp_badlands.bsp' }
      file { nil }
    end
  end

  factory :file_upload do
    association :user
    file do
      temp = Tempfile.new([ 'upload', '.zip' ])
      temp.binmode
      temp.write(File.binread(Rails.root.join('spec', 'fixtures', 'files', 'cfg.zip')))
      temp.close
      temp
    end
  end

  factory :server_upload do
    association :server
    association :file_upload
  end

  factory :docker_host do
    association :location
    city { 'Amsterdam' }
    ip { '10.0.0.1' }
    sequence(:hostname) { |n| "ams#{n}.serveme.tf" }
    ssh_host_key { 'ssh-rsa AAAAB3NzaC1yc2E=' }
    start_port { 27015 }
    max_containers { 4 }
    active { true }
    latitude { 52.3676 }
    longitude { 4.9041 }
  end

  factory :location do
    name { 'Netherlands' }
    flag { 'nl' }
  end

  factory :reservation_player do
    association :reservation
    association :user
    name { 'reservation player' }
    ip { '127.0.0.1' }
  end

  factory :rating do
    association :reservation
    association :user
    nickname { 'my nickname' }
    opinion { 'good' }
    reason { 'this server is aimaaiizing' }
  end

  factory :player_statistic do
    association :reservation_player
    ping { 100 }
    loss { 0 }
    minutes_connected { 11 }
  end

  factory :server_statistic do
    association :reservation
    association :server
    cpu_usage { 10 }
    fps { 66 }
    traffic_in { 51 }
    traffic_out { 241 }
  end

  factory :voucher do
    association :product
    association :order
    association :created_by,    factory: :user
    association :claimed_by,    factory: :user
    code { 'foobar' }
  end

  factory :reservation_status do
    reservation_id { 1 }
    status { 'this is the status' }
  end

  factory :whitelist_tf do
    tf_whitelist_id { rand(1000) }
    content { 'whitelist content' }
  end

  factory :whitelist do
    sequence(:file) { |n| "whitelist_#{n}.txt" }
    hidden { false }
  end

  factory :order do
    association :product
    association :user
  end

  factory :stac_log do
    association :reservation
    filename { 'stac_log.log' }
    contents { 'log content' }
    filesize { 1024 }
  end

  factory :stac_detection do
    association :reservation
    steam_uid { 76561198307874162 }
    player_name { 'TestPlayer' }
    steam_id { 'STEAM_0:0:173804217' }
    detection_type { 'SilentAim' }
    count { 1 }
  end

  factory :cloud_image_build do
    version { "1234567" }
    force_pull { false }
    no_cache { false }
    status { "queued" }
  end
end
