# typed: false
# frozen_string_literal: true

# Pin npm packages by running ./bin/importmap

pin "application", preload: true
pin "i18n", preload: true
pin "live_translations", preload: true
pin "@hotwired/turbo-rails", to: "turbo.min.js", preload: true
pin "@hotwired/stimulus", to: "stimulus.min.js", preload: true
pin "@hotwired/stimulus-loading", to: "stimulus-loading.js", preload: true
pin_all_from "app/javascript/controllers", under: "controllers", preload: true
pin "trix"
pin "@rails/actiontext", to: "actiontext.js"
pin "popper", to: "popper.js", preload: true

# The /_/ pins resolve the relative imports of the package above them.
# script/repin_javascript downloads the vendored files and writes those pins.
pin "chart.js" # @4.6.4
pin "/_/lnv3G1Je.js", to: "chart.js--lnv3G1Je.js"
pin "@kurkle/color", to: "@kurkle--color.js" # @0.6.6
# Only imported on the player globe.
pin "globe.gl", preload: false # @2.46.2

pin "bootstrap", to: "bootstrap.min.js", preload: true
