# typed: true
# frozen_string_literal: true

Rails.application.config.i18n.default_locale = {
  "na.serveme.tf" => :"en-US",
  "au.serveme.tf" => :"en-AU",
  "sea.serveme.tf" => :"en-SG"
}.fetch(SITE_HOST, :en)
