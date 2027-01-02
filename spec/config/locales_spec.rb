# typed: false
# frozen_string_literal: true

require "spec_helper"

describe "translations" do
  define_method(:flatten) do |hash, prefix = nil|
    hash.each_with_object({}) do |(key, value), flat|
      path = [ prefix, key ].compact.join(".")
      value.is_a?(Hash) ? flat.merge!(flatten(value, path)) : flat[path] = value
    end
  end

  define_method(:load_locale) do |locale|
    Rails.root.glob("config/locales/{#{locale}/**/*,*.#{locale}}.yml").map { |file| flatten(YAML.load_file(file).fetch(locale)) }.reduce({}, :merge)
  end

  # Only used by Devise features we don't have, or regional on purpose
  let(:untranslated) { /\A(devise\.(passwords|confirmations|registrations|unlocks|mailer|failure\.(unconfirmed|invalid_token))|errors\.messages\.(expired|not_found|already_confirmed|not_locked|not_saved)|number\.currency)\b/ }
  let(:english) { load_locale("en").reject { |key, _| key.match?(untranslated) } }

  Locales::TRANSLATED.each do |locale|
    describe locale.to_s do
      let(:translated) { load_locale(locale.to_s) }

      it "has every English key" do
        expect(english.keys - translated.keys).to eq([])
      end

      it "uses the same variables as the English text" do
        variables = ->(text) { text.to_s.scan(/%\{\w+\}/).uniq.sort }
        different = english.keys.select { |key| translated.key?(key) && variables.call(english[key]) != variables.call(translated[key]) }
        expect(different).to eq([])
      end

      it "has the same HTML tags and links as the English text" do
        tags = ->(text) { text.to_s.scan(/<[^>]+>/).sort }
        different = english.keys.select { |key| translated.key?(key) && tags.call(english[key]) != tags.call(translated[key]) }
        expect(different).to eq([])
      end
    end
  end
end
