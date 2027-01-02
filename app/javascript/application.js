import "@hotwired/turbo-rails"
import "controllers"

import "popper"
import "bootstrap"

import "trix"

import "chart.js"

import "@rails/actiontext"

import { translateLive } from "live_translations"

const cspNonce = () => document.querySelector("meta[name=csp-nonce]")?.content

document.addEventListener("turbo:before-fetch-request", (event) => {
  if (cspNonce()) event.detail.fetchOptions.headers["X-Turbo-Nonce"] = cspNonce()
})

// Browsers empty the nonce attribute of a script in the page. Turbo would copy
// that over the nonce it sets, and Firefox then blocks the script.
const removeNonces = (element) => {
  element.querySelectorAll("script[nonce]").forEach((script) => script.removeAttribute("nonce"))
}

document.addEventListener("turbo:before-render", (event) => removeNonces(event.detail.newBody))
document.addEventListener("turbo:before-frame-render", (event) => {
  const { render } = event.detail
  event.detail.render = (currentFrame, newFrame) => {
    render(currentFrame, newFrame)
    removeNonces(currentFrame)
  }
})

// Turbo clones the template of a stream, which loses the nonce it put on the scripts.
document.addEventListener("turbo:before-stream-render", (event) => {
  translateLive(event.target.templateElement.content)
  event.target.templateElement.content.querySelectorAll("script").forEach((script) => {
    script.setAttribute("nonce", cspNonce())
  })
})
