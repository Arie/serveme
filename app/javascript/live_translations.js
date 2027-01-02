import { translate } from "i18n"

// Broadcasts arrive in the region's default language. Pages in another language
// have a "live" dictionary, see LiveTranslationHelper.
export function translateLive(root) {
  root.querySelectorAll("[data-i18n]").forEach((element) => {
    const text = translate(`live.${element.dataset.i18n}`, JSON.parse(element.dataset.i18nValues || "{}"))
    if (text !== null) element.textContent = text
  })
  root.querySelectorAll("[data-i18n-attributes]").forEach((element) => {
    const values = JSON.parse(element.dataset.i18nAttributeValues || "{}")
    Object.entries(JSON.parse(element.dataset.i18nAttributes)).forEach(([attribute, key]) => {
      const text = translate(`live.${key}`, values)
      if (text !== null) element.setAttribute(attribute, text)
    })
  })
}
