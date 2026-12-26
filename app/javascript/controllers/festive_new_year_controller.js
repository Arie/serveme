import { Controller } from "@hotwired/stimulus"

const REACH = 215
const COMPACT_REACH = 60

// In the visitor's own time: the rockets launch at midnight on New Year's Eve, and from 3:00 only empty bottles are left.
export default class extends Controller {
  connect() {
    this.element.classList.remove("is-last-minute", "is-launching")
    this.place()
    document.fonts.ready.then(() => this.place())
    this.tick()
  }

  disconnect() {
    clearTimeout(this.timer)
  }

  // Centre on the widest gap between the menu items, and shift the string so it has a tape there.
  place() {
    const nav = this.element.parentElement.getBoundingClientRect()
    const items = [...this.element.parentElement.querySelectorAll("a, button")]
      .map((item) => item.getBoundingClientRect())
      .filter((box) => box.width)
      .sort((a, b) => a.left - b.left)
    let gap = { left: 0, right: 0 }
    let left = nav.left
    for (const box of [...items, { left: nav.right, right: nav.right }]) {
      if (box.left - left > gap.right - gap.left) gap = { left, right: box.left }
      left = Math.max(left, box.right)
    }
    const room = (gap.right - gap.left) / 2
    this.element.parentElement.style.setProperty("--festive-x", `${Math.round(gap.left + room - nav.left)}px`)
    this.element.classList.toggle("is-placed", room >= COMPACT_REACH)
    this.element.classList.toggle("is-compact", room < REACH)
  }

  tick() {
    const now = new Date()
    const january = now.getMonth() === 0
    const classes = this.element.classList

    if (classes.contains("is-last-minute") && january && document.hasFocus()) this.launch()
    classes.toggle("is-last-minute", now.getMonth() === 11 && now.getDate() === 31 && now.getHours() === 23 && now.getMinutes() === 59)
    classes.toggle("is-aftermath", january && (now.getDate() > 1 || now.getHours() >= 3))

    this.timer = setTimeout(() => this.tick(), 60000 - (Date.now() % 60000))
  }

  launch() {
    if (!matchMedia("(prefers-reduced-motion: reduce)").matches) this.element.classList.add("is-launching")
  }
}
