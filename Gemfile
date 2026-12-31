# frozen_string_literal: true

source "https://rubygems.org", cooldown: 3

gem "american_date"
gem "aws-sigv4"
gem "aws-sdk-core", require: false
gem "aws-sdk-s3", require: false
gem "bcrypt_pbkdf"
gem "bootsnap", require: false
gem "bootstrap"
gem "carrierwave"
gem "cgi"
gem "connection_pool"
gem "devise"
gem "down"
gem "draper"
gem "ed25519"
gem "faraday"
gem "font-awesome-rails"
gem "geocoder"
gem "haml"
gem "importmap-rails"
gem "turbo-rails"
gem "stimulus-rails"
gem "jbuilder"
gem "jquery-rails"
gem "lograge"
gem "logs_tf"
gem "maxmind-geoip2"
gem "mini_racer"
gem "net-ftp"
gem "net-imap"
gem "net-pop"
gem "net-sftp"
gem "net-smtp"
gem "net-ssh"
gem "oily_png"
gem "omniauth"
gem "omniauth-rails_csrf_protection"
gem "omniauth-steam", git: "https://github.com/Arie/omniauth-steam.git"
gem "opentelemetry-exporter-otlp"
gem "opentelemetry-exporter-otlp-logs"
gem "opentelemetry-instrumentation-all"
gem "opentelemetry-logs-sdk"
gem "opentelemetry-sdk"
gem "pagy"
gem "paypal-sdk-rest"
gem "pg"
gem "puma"
gem "thruster", require: false
gem "rack-attack"
gem "rack-utf8_sanitizer"
gem "rails", "~> 8.1.0"
# json 3.0 dropped positional options; ActiveSupport::JSON.decode still passes them
gem "json", "< 4"
gem "rbzip2"
# Use Redis for Action Cable
gem "redis"
gem "remote_lock", git: "https://github.com/Arie/remote_lock.git"
# image_processing 2.0 made ruby-vips optional, but Active Storage still requires it at boot
gem "ruby-vips"
gem "ruby_parser", require: false
gem "rubyzip", require: "zip"
gem "sass"
gem "sassc"
gem "sass-rails"
# Scoped Tailwind v4 build for the opt-in redesign (vendors the standalone CLI, no Node).
gem "tailwindcss-ruby", "~> 4.0"
gem "sd_notify"
gem "sentry-rails"
gem "sentry-ruby"
gem "sentry-sidekiq"
gem "sidekiq"
gem "sidekiq-cron"
gem "simple_form"
gem "sorbet-static-and-runtime"
gem "sprockets"
gem "sprockets-rails"
gem "steam-condenser", git: "https://github.com/Arie/steam-condenser-ruby.git"
gem "stripe"
gem "terser"
gem "text"
gem "tf2_line_parser", "~> 0.9.1"
gem "unicode-name"
gem "uri"
gem "ruby-openai"
gem "rswag"
gem "rswag-ui"

group :development do
  gem "better_errors"
  gem "rubocop", require: false
  gem "rubocop-sorbet", require: false
  gem "rubocop-rails-omakase", require: false
  gem "bundler-audit", require: false
  gem "haml_lint", require: false
  gem "rubocop-performance", require: false
  gem "rubocop-rails", require: false
  gem "tapioca", git: "https://github.com/Shopify/tapioca.git", require: false
end

group :test, :development do
  gem "factory_bot_rails"
  gem "parallel_tests"
  gem "pry-nav"
  gem "rspec-activemodel-mocks"
  gem "rspec-collection_matchers"
  gem "rspec-rails"
  gem "rspec-sorbet"
  gem "zonebie"
end

group :test do
  gem "capybara"
  gem "cucumber", require: false
  gem "cucumber-rails", require: false
  gem "database_cleaner"
  gem "json_expressions"
  gem "launchy"
  gem "maxminddb"
  gem "mock_redis"
  gem "rails-controller-testing"
  gem "shoulda-matchers"
  gem "simplecov", "~> 1.0", require: false
  gem "vcr"
  gem "webmock"
end

group :development, :production do
  gem "rack-mini-profiler", "~> 5.0" # 6.0.0 trips a ZJIT miscompile (500s)
  # Companions to rack-mini-profiler — enable ?pp=flamegraph and
  # ?pp=profile-memory respectively. Dormant unless invoked.
  gem "stackprof"
  gem "memory_profiler"
end

# Discord bot dependencies
group :discord do
  gem "discordrb"
end

gem "brakeman", groups: %i[development test]
