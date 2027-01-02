# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2027_01_02_130000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "btree_gist"
  enable_extension "pg_catalog.plpgsql"
  enable_extension "pg_trgm"

  create_table "action_text_rich_texts", force: :cascade do |t|
    t.text "body"
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.bigint "record_id", null: false
    t.string "record_type", null: false
    t.datetime "updated_at", null: false
    t.index ["record_type", "record_id", "name"], name: "index_action_text_rich_texts_uniqueness", unique: true
  end

  create_table "active_storage_attachments", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.bigint "record_id", null: false
    t.string "record_type", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.string "content_type"
    t.datetime "created_at", null: false
    t.string "filename", null: false
    t.string "key", null: false
    t.text "metadata"
    t.string "service_name", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "cloud_image_builds", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "current_phase"
    t.string "digest"
    t.datetime "finished_at"
    t.boolean "force_pull", default: false, null: false
    t.boolean "no_cache", default: false, null: false
    t.text "output", default: "", null: false
    t.datetime "started_at"
    t.string "status", default: "queued", null: false
    t.bigint "triggered_by_user_id"
    t.datetime "updated_at", null: false
    t.string "version", null: false
    t.index ["created_at"], name: "index_cloud_image_builds_on_created_at"
    t.index ["triggered_by_user_id"], name: "index_cloud_image_builds_on_triggered_by_user_id"
  end

  create_table "docker_host_setup_logs", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "docker_host_id", null: false
    t.integer "exit_status"
    t.text "output"
    t.string "step", null: false
    t.boolean "success", default: false, null: false
    t.datetime "updated_at", null: false
    t.index ["docker_host_id", "created_at"], name: "index_docker_host_setup_logs_on_docker_host_id_and_created_at"
    t.index ["docker_host_id"], name: "index_docker_host_setup_logs_on_docker_host_id"
  end

  create_table "docker_hosts", force: :cascade do |t|
    t.boolean "active", default: true
    t.boolean "build_host", default: false, null: false
    t.string "city", null: false
    t.datetime "created_at", null: false
    t.string "hostname", null: false
    t.string "ip"
    t.float "latitude"
    t.bigint "location_id", null: false
    t.float "longitude"
    t.integer "max_containers", default: 4
    t.string "provider"
    t.string "provider_location"
    t.string "provider_server_id"
    t.boolean "runs_caddy", default: true, null: false
    t.string "setup_status", default: "pending", null: false
    t.text "ssh_host_key"
    t.integer "ssh_port", default: 22
    t.string "ssh_user", default: "tf2"
    t.integer "start_port", default: 27015
    t.datetime "updated_at", null: false
    t.index ["active"], name: "index_docker_hosts_on_active"
    t.index ["hostname"], name: "index_docker_hosts_on_hostname", unique: true
    t.index ["location_id"], name: "index_docker_hosts_on_location_id"
  end

  create_table "file_upload_permissions", force: :cascade do |t|
    t.string "allowed_paths", default: [], array: true
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["user_id"], name: "index_file_upload_permissions_on_user_id"
  end

  create_table "file_uploads", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "file"
    t.datetime "updated_at", null: false
    t.integer "user_id"
  end

  create_table "group_servers", force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.bigint "group_id"
    t.bigint "server_id"
    t.datetime "updated_at", precision: nil, null: false
    t.index ["group_id"], name: "idx_17095_index_group_servers_on_group_id"
    t.index ["server_id"], name: "idx_17095_index_group_servers_on_server_id"
  end

  create_table "group_users", force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.datetime "expires_at", precision: nil
    t.bigint "group_id"
    t.datetime "updated_at", precision: nil, null: false
    t.bigint "user_id"
    t.index ["expires_at"], name: "idx_17101_index_group_users_on_expires_at"
    t.index ["group_id"], name: "idx_17101_index_group_users_on_group_id"
    t.index ["user_id"], name: "idx_17101_index_group_users_on_user_id"
  end

  create_table "groups", force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.text "name"
    t.datetime "updated_at", precision: nil, null: false
    t.index ["name"], name: "idx_17086_index_groups_on_name"
  end

  create_table "hiperz_server_informations", force: :cascade do |t|
    t.bigint "hiperz_id"
    t.bigint "server_id"
    t.index ["hiperz_id"], name: "idx_17107_index_hiperz_server_informations_on_hiperz_id"
    t.index ["server_id"], name: "idx_17107_index_hiperz_server_informations_on_server_id"
  end

  create_table "ip_lookups", force: :cascade do |t|
    t.string "ban_reason"
    t.string "connection_type"
    t.string "country_code"
    t.datetime "created_at", null: false
    t.boolean "false_positive", default: false
    t.integer "fraud_score"
    t.string "ip", null: false
    t.boolean "is_banned", default: false
    t.boolean "is_proxy", default: false
    t.boolean "is_residential_proxy", default: false
    t.string "isp"
    t.jsonb "raw_response"
    t.boolean "shared_ip", default: false, null: false
    t.datetime "updated_at", null: false
    t.index ["ip"], name: "index_ip_lookups_on_ip", unique: true
    t.index ["is_residential_proxy"], name: "index_ip_lookups_on_is_residential_proxy"
  end

  create_table "locations", force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.text "flag"
    t.text "name"
    t.datetime "updated_at", precision: nil, null: false
  end

  create_table "log_uploads", force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.text "file_name"
    t.text "map_name"
    t.bigint "reservation_id"
    t.text "status"
    t.text "title"
    t.datetime "updated_at", precision: nil, null: false
    t.text "url"
    t.index ["reservation_id"], name: "idx_17122_index_log_uploads_on_reservation_id"
  end

  create_table "map_uploads", force: :cascade do |t|
    t.datetime "created_at", precision: nil
    t.text "file"
    t.text "name"
    t.datetime "updated_at", precision: nil
    t.bigint "user_id", null: false
  end

  create_table "match_players", force: :cascade do |t|
    t.integer "airshots", default: 0, null: false
    t.integer "assists", default: 0, null: false
    t.integer "caps", default: 0, null: false
    t.datetime "created_at", null: false
    t.integer "damage", default: 0, null: false
    t.integer "damage_taken", default: 0, null: false
    t.integer "deaths", default: 0, null: false
    t.integer "drops", default: 0, null: false
    t.integer "healing", default: 0, null: false
    t.integer "heals_received", default: 0, null: false
    t.integer "kills", default: 0, null: false
    t.bigint "reservation_match_id", null: false
    t.bigint "steam_uid", null: false
    t.string "team", null: false
    t.string "tf2_class", null: false
    t.integer "ubers", default: 0, null: false
    t.datetime "updated_at", null: false
    t.boolean "won", null: false
    t.index ["reservation_match_id", "steam_uid"], name: "index_match_players_on_reservation_match_id_and_steam_uid", unique: true
    t.index ["reservation_match_id"], name: "index_match_players_on_reservation_match_id"
    t.index ["steam_uid"], name: "index_match_players_on_steam_uid"
  end

  create_table "mtr_runs", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "error"
    t.datetime "finished_at"
    t.jsonb "hops", default: [], null: false
    t.bigint "mtr_trace_id", null: false
    t.text "raw_output", default: "", null: false
    t.string "source_detail"
    t.string "source_flag"
    t.string "source_key", null: false
    t.string "source_label", null: false
    t.string "source_type", null: false
    t.datetime "started_at"
    t.string "status", default: "queued", null: false
    t.datetime "updated_at", null: false
    t.index ["mtr_trace_id"], name: "index_mtr_runs_on_mtr_trace_id"
  end

  create_table "mtr_traces", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "cycles", default: 10, null: false
    t.string "target", null: false
    t.string "target_ip", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["created_at"], name: "index_mtr_traces_on_created_at"
    t.index ["user_id"], name: "index_mtr_traces_on_user_id"
  end

  create_table "paypal_orders", force: :cascade do |t|
    t.datetime "created_at", precision: nil
    t.boolean "gift", default: false
    t.text "payer_id"
    t.text "payment_id"
    t.bigint "product_id"
    t.text "status"
    t.string "type"
    t.datetime "updated_at", precision: nil
    t.bigint "user_id"
    t.index ["payer_id"], name: "idx_17140_index_paypal_orders_on_payer_id"
    t.index ["payment_id"], name: "idx_17140_index_paypal_orders_on_payment_id"
    t.index ["product_id"], name: "idx_17140_index_paypal_orders_on_product_id"
    t.index ["user_id"], name: "idx_17140_index_paypal_orders_on_user_id"
  end

  create_table "player_statistics", force: :cascade do |t|
    t.datetime "created_at", precision: nil
    t.bigint "loss"
    t.bigint "minutes_connected"
    t.bigint "ping"
    t.bigint "reservation_player_id"
    t.datetime "updated_at", precision: nil
    t.index ["created_at"], name: "idx_17149_index_player_statistics_on_created_at"
    t.index ["loss"], name: "idx_17149_index_player_statistics_on_loss"
    t.index ["ping"], name: "idx_17149_index_player_statistics_on_ping"
    t.index ["reservation_player_id"], name: "idx_17149_index_player_statistics_on_reservation_player_id"
  end

  create_table "products", force: :cascade do |t|
    t.boolean "active", default: true
    t.text "currency"
    t.bigint "days"
    t.boolean "grants_private_server"
    t.text "name"
    t.decimal "price", precision: 15, scale: 6, null: false
    t.index ["grants_private_server"], name: "idx_17155_index_products_on_grants_private_server"
  end

  create_table "reservation_matches", force: :cascade do |t|
    t.integer "blue_score"
    t.datetime "created_at", null: false
    t.integer "match_number", default: 1, null: false
    t.integer "red_score"
    t.bigint "reservation_id", null: false
    t.float "total_duration_seconds", default: 0.0, null: false
    t.datetime "updated_at", null: false
    t.index ["reservation_id", "match_number"], name: "index_reservation_matches_on_reservation_id_and_match_number", unique: true
    t.index ["reservation_id"], name: "index_reservation_matches_on_reservation_id"
  end

  create_table "reservation_players", force: :cascade do |t|
    t.string "asn_network"
    t.integer "asn_number"
    t.string "asn_organization"
    t.text "ip"
    t.float "latitude"
    t.float "longitude"
    t.text "name"
    t.bigint "reservation_id"
    t.text "steam_uid"
    t.boolean "whitelisted"
    t.index ["asn_number"], name: "index_reservation_players_on_asn_number"
    t.index ["ip"], name: "index_reservation_players_on_ip"
    t.index ["latitude", "longitude"], name: "idx_17193_index_reservation_players_on_latitude_and_longitude"
    t.index ["reservation_id"], name: "idx_17193_index_reservation_players_on_reservation_id"
    t.index ["steam_uid", "ip"], name: "index_reservation_players_on_steam_uid_ip_no_sdr", where: "(ip !~~ '169.254.%'::text)"
    t.index ["steam_uid", "reservation_id"], name: "index_reservation_players_on_steam_uid_and_reservation_id"
    t.index ["steam_uid"], name: "idx_17193_index_reservation_players_on_steam_uid"
  end

  create_table "reservation_statuses", force: :cascade do |t|
    t.datetime "created_at", precision: nil
    t.bigint "reservation_id"
    t.text "status"
    t.datetime "updated_at", precision: nil
    t.index ["created_at"], name: "idx_17202_index_reservation_statuses_on_created_at"
    t.index ["reservation_id"], name: "idx_17202_index_reservation_statuses_on_reservation_id"
  end

  create_table "reservations", force: :cascade do |t|
    t.boolean "auto_end", default: true
    t.datetime "created_at", precision: nil
    t.string "custom_whitelist_id"
    t.string "democheck_mode", default: "kick", null: false
    t.string "discord_channel_id"
    t.string "discord_message_id"
    t.bigint "duration"
    t.boolean "enable_arena_respawn", default: false
    t.boolean "enable_demos_tf", default: false
    t.boolean "enable_plugins", default: false
    t.boolean "end_instantly", default: false
    t.boolean "ended", default: false
    t.datetime "ends_at", precision: nil
    t.text "first_map"
    t.string "gameye_location"
    t.bigint "inactive_minute_counter", default: 0
    t.bigint "last_number_of_players", default: 0
    t.datetime "locked_at"
    t.text "logsecret"
    t.text "original_password"
    t.text "password"
    t.boolean "provisioned", default: false
    t.text "rcon"
    t.datetime "ready_at"
    t.string "sdr_ip"
    t.string "sdr_port"
    t.string "sdr_tv_port"
    t.bigint "server_config_id"
    t.bigint "server_id"
    t.boolean "start_instantly", default: false
    t.datetime "starts_at", precision: nil
    t.text "tv_password"
    t.text "tv_relaypassword"
    t.datetime "updated_at", precision: nil
    t.bigint "user_id"
    t.bigint "whitelist_id"
    t.index ["auto_end"], name: "idx_17175_index_reservations_on_auto_end"
    t.index ["created_at"], name: "index_reservations_on_created_at"
    t.index ["custom_whitelist_id"], name: "idx_17175_index_reservations_on_custom_whitelist_id"
    t.index ["end_instantly"], name: "idx_17175_index_reservations_on_end_instantly"
    t.index ["ended", "provisioned", "ends_at"], name: "index_reservations_on_ended_provisioned_ends_at"
    t.index ["ends_at"], name: "idx_17175_index_reservations_on_ends_at"
    t.index ["logsecret"], name: "idx_17175_index_reservations_on_logsecret"
    t.index ["server_config_id"], name: "idx_17175_index_reservations_on_server_config_id"
    t.index ["server_id", "starts_at"], name: "idx_17175_index_reservations_on_server_id_and_starts_at", unique: true
    t.index ["server_id"], name: "idx_17175_index_reservations_on_server_id"
    t.index ["start_instantly"], name: "idx_17175_index_reservations_on_start_instantly"
    t.index ["starts_at", "duration"], name: "index_reservations_on_starts_at_and_duration"
    t.index ["starts_at"], name: "idx_17175_index_reservations_on_starts_at"
    t.index ["updated_at"], name: "idx_17175_index_reservations_on_updated_at"
    t.index ["user_id"], name: "idx_17175_index_reservations_on_user_id"
    t.index ["whitelist_id"], name: "idx_17175_index_reservations_on_whitelist_id"
    t.exclusion_constraint "server_id WITH =, tsrange(starts_at, GREATEST(starts_at, ends_at)) WITH &&", where: "ended = false", using: :gist, name: "no_overlapping_reservations"
  end

  create_table "server_configs", force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.text "file"
    t.boolean "hidden", default: false
    t.datetime "updated_at", precision: nil, null: false
    t.index ["hidden"], name: "index_server_configs_on_hidden"
  end

  create_table "server_notifications", force: :cascade do |t|
    t.text "message"
    t.text "notification_type"
  end

  create_table "server_statistics", force: :cascade do |t|
    t.bigint "cpu_usage"
    t.datetime "created_at", precision: nil
    t.bigint "fps"
    t.text "map_name"
    t.bigint "number_of_players"
    t.bigint "reservation_id", null: false
    t.bigint "server_id", null: false
    t.bigint "traffic_in"
    t.bigint "traffic_out"
    t.datetime "updated_at", precision: nil
    t.index ["cpu_usage"], name: "idx_17248_index_server_statistics_on_cpu_usage"
    t.index ["created_at"], name: "idx_17248_index_server_statistics_on_created_at"
    t.index ["fps"], name: "idx_17248_index_server_statistics_on_fps"
    t.index ["number_of_players"], name: "idx_17248_index_server_statistics_on_number_of_players"
    t.index ["reservation_id"], name: "idx_17248_index_server_statistics_on_reservation_id"
    t.index ["server_id"], name: "idx_17248_index_server_statistics_on_server_id"
  end

  create_table "server_uploads", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "file_upload_id"
    t.integer "server_id"
    t.datetime "started_at", precision: nil
    t.datetime "updated_at", null: false
    t.datetime "uploaded_at", precision: nil
    t.index ["file_upload_id"], name: "index_server_uploads_on_file_upload_id"
    t.index ["server_id", "file_upload_id"], name: "index_server_uploads_on_server_id_and_file_upload_id", unique: true
    t.index ["server_id"], name: "index_server_uploads_on_server_id"
    t.index ["uploaded_at"], name: "index_server_uploads_on_uploaded_at"
  end

  create_table "servers", force: :cascade do |t|
    t.boolean "active", default: true
    t.string "billing_id"
    t.string "cloud_callback_token"
    t.datetime "cloud_created_at"
    t.datetime "cloud_destroyed_at"
    t.string "cloud_location"
    t.string "cloud_provider"
    t.string "cloud_provider_id"
    t.bigint "cloud_reservation_id"
    t.text "cloud_ssh_host_key"
    t.text "cloud_ssh_key"
    t.integer "cloud_ssh_port", default: 22
    t.datetime "cloud_ssh_ready_at"
    t.string "cloud_status"
    t.integer "cloud_vm_progress"
    t.datetime "cloud_vm_running_at"
    t.datetime "created_at", precision: nil
    t.text "ftp_password"
    t.bigint "ftp_port", default: 21
    t.text "ftp_username"
    t.text "ip"
    t.integer "last_known_version"
    t.string "last_sdr_ip"
    t.string "last_sdr_port"
    t.string "last_sdr_tv_port"
    t.float "latitude"
    t.bigint "location_id"
    t.float "longitude"
    t.text "name"
    t.text "path"
    t.text "port"
    t.bigint "position", default: 1000
    t.text "rcon"
    t.integer "reservations_count", default: 0, null: false
    t.string "resolved_ip"
    t.boolean "sdr", default: false
    t.string "tv_port"
    t.text "type", default: "LocalServer"
    t.datetime "update_started_at"
    t.string "update_status"
    t.datetime "updated_at", precision: nil
    t.index ["active"], name: "idx_17217_index_servers_on_active"
    t.index ["cloud_reservation_id"], name: "index_servers_on_cloud_reservation_id"
    t.index ["cloud_status"], name: "index_servers_on_cloud_status"
    t.index ["ip"], name: "index_servers_on_ip"
    t.index ["latitude", "longitude"], name: "idx_17217_index_servers_on_latitude_and_longitude"
    t.index ["location_id"], name: "idx_17217_index_servers_on_location_id"
    t.index ["reservations_count"], name: "index_servers_on_reservations_count"
    t.index ["resolved_ip"], name: "index_servers_on_resolved_ip"
    t.index ["type"], name: "index_servers_on_type"
  end

  create_table "site_settings", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "key", null: false
    t.datetime "updated_at", null: false
    t.string "value"
    t.index ["key"], name: "index_site_settings_on_key", unique: true
  end

  create_table "stac_detections", force: :cascade do |t|
    t.integer "count", default: 1, null: false
    t.datetime "created_at", null: false
    t.string "detection_type", null: false
    t.string "player_name", null: false
    t.integer "reservation_id", null: false
    t.integer "stac_log_id"
    t.string "steam_id"
    t.bigint "steam_uid", null: false
    t.datetime "updated_at", null: false
    t.index ["reservation_id"], name: "index_stac_detections_on_reservation_id"
    t.index ["steam_uid"], name: "index_stac_detections_on_steam_uid"
  end

  create_table "stac_logs", force: :cascade do |t|
    t.binary "contents"
    t.datetime "created_at", null: false
    t.string "filename"
    t.integer "filesize"
    t.integer "reservation_id"
    t.datetime "updated_at", null: false
    t.index ["reservation_id"], name: "index_stac_logs_on_reservation_id"
  end

  create_table "tf_items", force: :cascade do |t|
    t.string "classes", default: [], null: false, array: true
    t.string "classname", null: false
    t.integer "defindex", null: false
    t.string "item_type"
    t.string "kind", null: false
    t.string "name", null: false
    t.string "search_name", null: false
    t.integer "slot"
    t.index ["defindex"], name: "index_tf_items_on_defindex", unique: true
    t.index ["search_name"], name: "index_tf_items_on_search_name", opclass: :gist_trgm_ops, using: :gist
  end

  create_table "translation_edits", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "key", null: false
    t.string "locale", null: false
    t.text "original", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.text "value", null: false
    t.index ["locale", "key"], name: "index_translation_edits_on_locale_and_key"
    t.index ["user_id"], name: "index_translation_edits_on_user_id"
  end

  create_table "users", force: :cascade do |t|
    t.text "api_key"
    t.datetime "created_at", precision: nil
    t.datetime "current_sign_in_at", precision: nil
    t.text "current_sign_in_ip"
    t.string "demos_tf_api_key"
    t.string "discord_uid"
    t.text "email"
    t.text "encrypted_password", default: "", null: false
    t.bigint "expired_reservations", default: 0
    t.datetime "last_sign_in_at", precision: nil
    t.text "last_sign_in_ip"
    t.float "latitude"
    t.string "locale"
    t.text "logs_tf_api_key"
    t.float "longitude"
    t.text "name"
    t.text "nickname"
    t.text "provider"
    t.datetime "remember_created_at", precision: nil
    t.text "remember_token"
    t.integer "reservations_count", default: 0, null: false
    t.datetime "reset_password_sent_at", precision: nil
    t.text "reset_password_token"
    t.bigint "sign_in_count", default: 0
    t.text "time_zone"
    t.bigint "total_reservation_seconds", default: 0, null: false
    t.text "uid"
    t.datetime "updated_at", precision: nil
    t.index ["api_key"], name: "idx_17257_index_users_on_api_key", unique: true
    t.index ["discord_uid"], name: "index_users_on_discord_uid", unique: true
    t.index ["latitude", "longitude"], name: "idx_17257_index_users_on_latitude_and_longitude"
    t.index ["reservations_count"], name: "index_users_on_reservations_count"
    t.index ["reset_password_token"], name: "idx_17257_index_users_on_reset_password_token", unique: true
    t.index ["total_reservation_seconds"], name: "index_users_on_total_reservation_seconds"
    t.index ["uid"], name: "idx_17257_index_users_on_uid"
  end

  create_table "vouchers", id: :serial, force: :cascade do |t|
    t.datetime "claimed_at", precision: nil
    t.integer "claimed_by_id"
    t.string "code"
    t.datetime "created_at", precision: nil
    t.integer "created_by_id"
    t.integer "order_id"
    t.integer "product_id"
    t.datetime "updated_at", precision: nil
    t.index ["claimed_by_id"], name: "index_vouchers_on_claimed_by_id"
    t.index ["code"], name: "index_vouchers_on_code"
    t.index ["product_id"], name: "index_vouchers_on_product_id"
  end

  create_table "whitelist_tfs", id: :serial, force: :cascade do |t|
    t.text "content"
    t.datetime "created_at", precision: nil, null: false
    t.string "tf_whitelist_id"
    t.datetime "updated_at", precision: nil, null: false
    t.index ["tf_whitelist_id"], name: "index_whitelist_tfs_on_tf_whitelist_id"
  end

  create_table "whitelists", force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.text "file"
    t.boolean "hidden", default: false
    t.datetime "updated_at", precision: nil, null: false
    t.index ["hidden"], name: "index_whitelists_on_hidden"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "cloud_image_builds", "users", column: "triggered_by_user_id"
  add_foreign_key "docker_host_setup_logs", "docker_hosts"
  add_foreign_key "docker_hosts", "locations"
  add_foreign_key "file_upload_permissions", "users"
  add_foreign_key "mtr_runs", "mtr_traces"
  add_foreign_key "mtr_traces", "users"
  add_foreign_key "translation_edits", "users"
end
