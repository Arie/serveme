# typed: strict
# frozen_string_literal: true

Serveme::Application.configure do
  # Each region has its own credentials file and key, so one region's key opens nothing of the others.
  if (region = ENV["SERVEME_REGION"].presence)
    config.credentials.content_path = Rails.root.join("config/credentials/production.#{region}.yml.enc")
  end

  # Settings specified here will take precedence over those in config/application.rb

  # Code is not reloaded between requests
  config.cache_classes = true

  # Full error reports are disabled and caching is turned on
  config.consider_all_requests_local       = false
  config.action_controller.perform_caching = true

  # Rails serves public/ files; Thruster caches the responses in front of
  # puma. (Thruster doesn't read disk directly — it proxies to Rails first
  # and only caches what Rails returns.)
  config.public_file_server.enabled = true

  # Compress JavaScripts and CSS
  config.assets.compress = true

  # Don't fallback to assets pipeline if a precompiled asset is missed
  config.assets.compile = false

  # Generate digests for assets URLs
  config.assets.digest = true

  config.assets.js_compressor = :terser

  # Fixed name: Kamal's asset bridging copies the previous release's manifest
  # alongside ours, and Sprockets would otherwise pick one alphabetically.
  config.assets.manifest = Rails.root.join("public/assets/.sprockets-manifest.json").to_s

  # Thruster sends the file, so a zip download doesn't hold a puma thread
  config.action_dispatch.x_sendfile_header = "X-Sendfile"

  # Force all access to the app over SSL, use Strict-Transport-Security, and use secure cookies.
  config.force_ssl = false

  # See everything in the log (default is :info)
  # config.log_level = :debug

  # Prepend all log lines with the following tags
  # config.log_tags = [ :subdomain, :uuid ]

  # Use a different logger for distributed setups
  # config.logger = ActiveSupport::TaggedLogging.new(SyslogLogger.new)

  # Use a different cache store in production
  config.cache_store = :redis_cache_store, { db: 0, expires_in: 1.hour }

  # Enable serving of images, stylesheets, and JavaScripts from an asset server
  # config.action_controller.asset_host = "http://assets.example.com"

  # Disable delivery errors, bad email addresses will be ignored
  # config.action_mailer.raise_delivery_errors = false

  # Send deprecation notices to registered listeners
  config.active_support.deprecation = :notify

  config.action_cable.allow_same_origin_as_host = true

  config.eager_load = true
  config.log_level = :info
  config.lograge.enabled = true
  config.lograge.custom_options = lambda do |event|
    {
      ip: event.payload[:ip],
      user_id: event.payload[:user_id],
      request_id: event.payload[:request_id]
    }
  end

  config.active_storage.service = ENV.fetch("ACTIVE_STORAGE_SERVICE", "cloudflare").to_sym
end
