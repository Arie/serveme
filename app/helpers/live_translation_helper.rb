# typed: false
# frozen_string_literal: true

# Text in partials that are broadcast with Turbo. A broadcast is rendered once,
# in the region's default language, for viewers in every language; the browser
# swaps in the translation (app/javascript/live_translations.js). Keys live
# under "live" in config/locales.
module LiveTranslationHelper
  def live_t(key, **values)
    tag.span(t(key, scope: :live, **values), data: { i18n: key, i18n_values: (values.to_json if values.any?) })
  end

  # Data attributes for an element whose own attributes need translating:
  #   %i.fa{title: t("live.server.locked"), data: live_attributes(title: "server.locked")}
  def live_attributes(values = {}, **keys)
    { i18n_attributes: keys.to_json, i18n_attribute_values: (values.to_json if values.any?) }.compact
  end

  def live_reservation_status(status)
    key, values = ReservationStatusText.match(status)
    key ? live_t("reservation_statuses.#{key}", **values) : status
  end
end
