# typed: false
# frozen_string_literal: true

require 'spec_helper'

describe 'locale initializer' do
  around do |example|
    original = Rails.application.config.i18n.default_locale
    example.run
  ensure
    Rails.application.config.i18n.default_locale = original
  end

  {
    "serveme.tf" => :en,
    "na.serveme.tf" => :"en-US",
    "au.serveme.tf" => :"en-AU",
    "sea.serveme.tf" => :"en-SG",
    "localhost" => :en
  }.each do |host, locale|
    it "defaults to #{locale} on #{host}" do
      stub_const("SITE_HOST", host)

      load Rails.root.join("config/initializers/locale.rb")

      expect(Rails.application.config.i18n.default_locale).to eq(locale)
    end
  end
end
