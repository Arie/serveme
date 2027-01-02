# typed: false
# frozen_string_literal: true

module LocaleSelection
  extend ActiveSupport::Concern

  included do
    around_action :with_visitor_locale
  end

  private

  def with_visitor_locale(&)
    I18n.with_locale(visitor_locale, &)
  end

  def visitor_locale
    Locales.resolve(current_user&.locale) ||
      Locales.resolve(cookies[:locale]) ||
      Locales.from_accept_language(request.headers["Accept-Language"]) ||
      I18n.default_locale
  end
end
