// The dictionary is rendered by shared/_javascript_translations.
function lookup(key) {
  const element = document.querySelector("meta[name=translations]")
  const translations = element ? JSON.parse(element.content) : {}
  return key.split(".").reduce((scope, part) => scope?.[part], translations)
}

// null when the dictionary doesn't have the key
export function translate(key, values = {}) {
  let text = lookup(key)
  if (text && typeof text === "object" && "count" in values) {
    text = text[new Intl.PluralRules(document.documentElement.lang).select(Number(values.count))] ?? text.other
  }
  if (typeof text !== "string") return null

  return text.replace(/%\{(\w+)\}/g, (match, name) => values[name] ?? match)
}

export function t(key, values = {}) {
  return translate(`javascript.${key}`, values) ?? key
}
