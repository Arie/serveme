# typed: true
# frozen_string_literal: true

# Rails' own permissions_policy DSL still sends the obsolete Feature-Policy header.
# The YouTube embed on pages/ai and Stripe's wallets need the features left out here.
Rails.application.config.action_dispatch.default_headers["Permissions-Policy"] = %w[
  camera
  display-capture
  geolocation
  hid
  idle-detection
  magnetometer
  microphone
  midi
  screen-wake-lock
  serial
  usb
].map { |feature| "#{feature}=()" }.join(", ")
