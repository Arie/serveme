# typed: true
# frozen_string_literal: true

if Rails.env.production? && !LAN_MODE
  Rails.application.config.hosts = [ SITE_HOST, DIRECT_HOST ]
  # kamal-proxy health checks use the container's own hostname
  Rails.application.config.host_authorization = { exclude: ->(request) { request.path == "/up" } }
end
