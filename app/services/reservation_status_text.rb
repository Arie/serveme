# typed: strict
# frozen_string_literal: true

# Statuses are stored in English and the reservation's state is derived from
# that text, so they are only translated when shown. The English entries under
# live.reservation_statuses double as the patterns to recognise a stored status.
class ReservationStatusText
  extend T::Sig

  @patterns = T.let(nil, T.nilable(T::Array[[ Symbol, Regexp ]]))

  sig { params(status: T.nilable(String)).returns(T.nilable([ Symbol, T::Hash[Symbol, String] ])) }
  def self.match(status)
    patterns.each do |key, pattern|
      match = pattern.match(status.to_s)
      return [ key, match.named_captures.transform_keys(&:to_sym).compact ] if match
    end
    nil
  end

  sig { returns(T::Array[[ Symbol, Regexp ]]) }
  def self.patterns
    @patterns ||= I18n.t("live.reservation_statuses", locale: :en)
                      .sort_by { |_key, text| text.scan("%{").size }
                      .map { |key, text| [ key, /\A#{Regexp.escape(text).gsub(/%\\\{(\w+)\\\}/, '(?<\1>.+?)')}\z/m ] }
  end
end
