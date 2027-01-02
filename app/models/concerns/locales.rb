# typed: strict
# frozen_string_literal: true

# The languages a visitor can pick. "en" stands for the region's own English
# (en-US on NA), the others are the same in every region.
module Locales
  extend T::Sig

  TRANSLATED = %i[de].freeze
  NAMES = T.let({ "en" => "English", "de" => "Deutsch" }.freeze, T::Hash[String, String])

  sig { params(code: T.nilable(String)).returns(T.nilable(Symbol)) }
  def self.resolve(code)
    return unless code && NAMES.key?(code)

    code == "en" ? I18n.default_locale : code.to_sym
  end

  sig { params(header: T.nilable(String)).returns(T.nilable(Symbol)) }
  def self.from_accept_language(header)
    weighted = header.to_s.split(",").filter_map do |entry|
      tag, *params = entry.split(";").map(&:strip)
      quality = params.find { |param| param.start_with?("q=") }&.delete_prefix("q=")&.to_f || 1.0
      [ tag.to_s.downcase.split("-").first, quality ] if quality.positive?
    end
    code = weighted.sort_by.with_index { |(_, quality), index| [ -quality, index ] }.map(&:first).find { |tag| NAMES.key?(tag) }
    resolve(code)
  end

  sig { returns(String) }
  def self.current
    translated? ? I18n.locale.to_s : "en"
  end

  sig { returns(T::Boolean) }
  def self.translated?
    TRANSLATED.include?(I18n.locale)
  end
end
