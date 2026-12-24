import { Controller } from "@hotwired/stimulus"

// Only blink while the window has focus, so the lights never cost FPS behind a game.
export default class extends Controller {
  connect() {
    this.update()
  }

  update() {
    this.element.classList.toggle("is-blinking", document.hasFocus())
  }
}
