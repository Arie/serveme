import "@hotwired/turbo-rails"
import "controllers"

import "popper"
import "bootstrap"

import "trix"

import "chart.js"

import "@rails/actiontext"

const cspNonce = () => document.querySelector("meta[name=csp-nonce]")?.content

document.addEventListener("turbo:before-fetch-request", (event) => {
  if (cspNonce()) event.detail.fetchOptions.headers["X-Turbo-Nonce"] = cspNonce()
})

// Turbo clones the template of a stream, which loses the nonce it put on the scripts.
document.addEventListener("turbo:before-stream-render", (event) => {
  event.target.templateElement.content.querySelectorAll("script").forEach((script) => {
    script.setAttribute("nonce", cspNonce())
  })
})
