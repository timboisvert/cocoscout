import { Controller } from "@hotwired/stimulus"

// The "My shows this month" post (profile/_post): a picture for Instagram of
// a performer's dates this month, in five styles, as a post (1080 by 1440)
// or a story (1080 by 1920).
//
// How the picture is made: the post is laid out as ordinary HTML at its real
// size, off the screen (the stage), so the browser does the type, the
// wrapping, and the spacing. This script then reads where every box and
// every letter landed and draws the same onto a <canvas>, which becomes the
// PNG that is shown, shared, and saved. Nothing goes to the server.
//
// What a performer chooses (style, shape, picture, the line of their own,
// dates they add, dates they untick) is kept in this browser's storage.
const INK = "#111827"
const PINK = "#be185d"
const BLUSH = "#f9a8d4"
const GREY = "#374151"
const SANS = "Inter, system-ui, sans-serif"
const SERIF = "Coustard, serif"
const WEEKDAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
const TAKES_A_PICTURE = ["night", "photo"]
const FONTS = ["400 40px Coustard", "900 40px Coustard", "400 40px Inter", "600 40px Inter", "700 40px Inter", "800 40px Inter", "900 40px Inter"]
const CHECKBOX = "flex-none h-5 w-5 text-pink-600 border-gray-300 rounded focus:ring-pink-500 accent-pink-500"

const esc = (words) => String(words ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]))
// Under a date's name: where and when. Never the role they are cast in (Tim, 2026-12-14).
const detail = (date) => [date.venue, date.time].filter(Boolean).map(esc).join(" · ")

export default class extends Controller {
  static targets = ["style", "styleName", "shape", "full", "pictureSwatch", "pictureWords", "pictureChange", "pictures", "file",
    "dates", "none", "line", "share", "save", "said", "preview", "stage", "ownDay", "ownTitle", "ownVenue", "ownTime"]
  static values = { data: Object }

  connect() {
    this.post = this.dataValue
    this.kept = this.read()
    this.images = {}
    this.turn = 0
    this.lineTarget.value = this.kept.line || ""
    this.drawRows()
    this.reflect()
    this.render()
  }

  disconnect() {
    this.turn += 1
    clearTimeout(this.typing)
    if (this.address) URL.revokeObjectURL(this.address)
  }

  // ---- What was chosen ----

  read() {
    let kept = {}
    try { kept = JSON.parse(localStorage.getItem(`cocoscout:post:${this.post.person}`)) || {} } catch { kept = {} }
    return { style: "night", shape: "post", picture: null, line: "", own: {}, off: {}, ...kept }
  }

  keep() {
    try { localStorage.setItem(`cocoscout:post:${this.post.person}`, JSON.stringify(this.kept)) } catch { /* private browsing: the choices last for this visit */ }
  }

  get story() { return this.kept.shape === "story" }

  get takesPicture() { return this.story || TAKES_A_PICTURE.includes(this.kept.style) }

  // The picture chosen: one of their headshots, a photo from this device, or none.
  get pictureKey() {
    const key = this.kept.picture
    if (key === "none") return "none"
    if (key === "own" && this.ownImage) return "own"
    if (this.post.pictures.some((picture) => picture.key === key)) return key
    return this.post.pictures[0]?.key || "none"
  }

  get own() { return (this.kept.own[this.post.month_key] || []).filter((date) => date.day >= this.post.first_day) }

  get off() { return this.kept.off[this.post.month_key] || [] }

  get allDates() {
    return [...this.post.dates, ...this.own].map((date, index) => ({ ...date, index })).sort((a, b) => a.day - b.day || a.index - b.index)
  }

  get chosen() { return this.allDates.filter((date) => !this.off.includes(date.key)) }

  // ---- The choices on the page ----

  drawRows() {
    const dates = this.allDates
    this.datesTarget.innerHTML = dates.map((date) => `
      <div class="flex items-center gap-3 min-h-11 px-3.5 py-1" data-post-date="${esc(date.key)}">
        <label class="flex-1 min-w-0 flex items-center gap-3 cursor-pointer">
          <input type="checkbox" class="${CHECKBOX}" value="${esc(date.key)}" ${this.off.includes(date.key) ? "" : "checked"} data-action="change->profile-post#toggleDate">
          <span class="flex-none w-14 whitespace-nowrap text-sm font-semibold text-gray-600">${esc(date.weekday)} ${date.day}</span>
          <span class="flex-1 min-w-0 flex flex-col">
            <span class="text-[15px] font-semibold text-gray-900 truncate">${esc(date.title)}</span>
            <span class="text-[13px] text-gray-600 truncate">${esc(date.from)}</span>
          </span>
        </label>
        ${date.own ? `<button type="button" class="flex-none w-9 h-9 -mr-2 inline-flex items-center justify-center rounded-md text-gray-500 hover:text-gray-900 hover:bg-gray-100 cursor-pointer" aria-label="Remove ${esc(date.title)}" data-key="${esc(date.key)}" data-action="click->profile-post#removeOwn"><svg class="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24" aria-hidden="true"><path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M6 18L18 6M6 6l12 12"/></svg></button>` : ""}
      </div>`).join("")
    this.noneTarget.classList.toggle("hidden", dates.length > 0)
  }

  reflect() {
    const style = this.styleTargets.find((button) => button.dataset.style === this.kept.style) || this.styleTargets[0]
    this.styleTargets.forEach((button) => {
      button.setAttribute("aria-pressed", String(button === style && !this.story))
      button.disabled = this.story
    })
    this.styleNameTarget.textContent = this.story ? "A story has one style." : `Style: ${style.dataset.name}`
    this.shapeTargets.forEach((button) => button.setAttribute("aria-pressed", String(button.dataset.shape === this.kept.shape)))

    const key = this.pictureKey
    const picture = this.post.pictures.find((one) => one.key === key)
    this.pictureChangeTarget.classList.toggle("hidden", !this.takesPicture)
    this.pictureSwatchTarget.style.backgroundImage = this.takesPicture && key !== "none" ? `url("${key === "own" ? this.ownAddress : picture.thumb}")` : ""
    this.pictureWordsTarget.textContent = !this.takesPicture
      ? `${style.dataset.name} is type only. Night, Photo, and every story take a picture.`
      : key === "none" ? "No picture" : key === "own" ? "A photo from this device" : picture.name
    this.picturesTarget.querySelectorAll("button[data-picture]").forEach((button) => button.setAttribute("aria-pressed", String(button.dataset.picture === key)))

    const any = this.chosen.length > 0
    this.shareTarget.disabled = !any
    this.saveTarget.disabled = !any
  }

  pickStyle(event) {
    this.kept.style = event.currentTarget.dataset.style
    this.changed()
  }

  pickShape(event) {
    this.kept.shape = event.currentTarget.dataset.shape
    this.changed()
  }

  pickPicture(event) {
    this.kept.picture = event.currentTarget.dataset.picture
    this.closeSheet("post-picture")
    this.changed()
  }

  // A photo from this device is drawn from where it is: it is never uploaded.
  ownPicture(event) {
    const file = event.currentTarget.files[0]
    if (!file) return
    if (this.ownAddress) URL.revokeObjectURL(this.ownAddress)
    this.ownAddress = URL.createObjectURL(file)
    const image = new Image()
    image.onload = () => {
      this.ownImage = image
      this.kept.picture = "own"
      this.closeSheet("post-picture")
      this.changed()
    }
    image.onerror = () => { this.saidTarget.textContent = "That file is not a picture this browser can open." }
    image.src = this.ownAddress
    event.currentTarget.value = ""
  }

  toggleDate(event) {
    const key = event.currentTarget.value
    const off = this.off.filter((one) => one !== key)
    if (!event.currentTarget.checked) off.push(key)
    this.kept.off[this.post.month_key] = off
    this.changed({ rows: false })
  }

  addOwn(event) {
    event.preventDefault()
    const [year, month, day] = this.ownDayTarget.value.split("-").map(Number)
    const title = this.ownTitleTarget.value.trim()
    if (!day || !title || year !== this.post.year || month !== this.post.month_number) return
    const date = {
      key: `own-${Date.now()}`, day, weekday: WEEKDAYS[new Date(year, month - 1, day).getDay()], title, own: true, from: "Added by you",
      venue: this.ownVenueTarget.value.trim() || null, time: this.ownTimeTarget.value.trim() || null
    }
    this.kept.own[this.post.month_key] = [...(this.kept.own[this.post.month_key] || []), date]
    this.ownTitleTarget.value = this.ownVenueTarget.value = this.ownTimeTarget.value = ""
    this.closeSheet("post-own-date")
    this.changed()
  }

  removeOwn(event) {
    const key = event.currentTarget.dataset.key
    this.kept.own[this.post.month_key] = (this.kept.own[this.post.month_key] || []).filter((date) => date.key !== key)
    this.changed()
  }

  lineChanged() {
    this.kept.line = this.lineTarget.value
    clearTimeout(this.typing)
    this.typing = setTimeout(() => this.changed({ rows: false }), 250)
  }

  changed({ rows = true } = {}) {
    this.keep()
    if (rows) this.drawRows()
    this.reflect()
    this.render()
  }

  closeSheet(id) { document.getElementById(id)?.classList.add("hidden") }

  // ---- The picture ----

  async render() {
    const turn = ++this.turn
    const dates = this.chosen
    if (dates.length === 0) return this.show(null)

    const [image] = await Promise.all([this.takesPicture ? this.picture() : null, this.fonts()])
    if (turn !== this.turn) return
    const root = this.layOut(dates, image)
    const canvas = this.paint(root, image)
    this.stageTarget.replaceChildren()
    canvas.toBlob((blob) => { if (turn === this.turn) this.show(blob) }, "image/png")
  }

  show(blob) {
    this.blob = blob
    if (this.address) URL.revokeObjectURL(this.address)
    this.address = blob ? URL.createObjectURL(blob) : null
    this.previewTarget.classList.toggle("hidden", !blob)
    this.fullTarget.classList.toggle("invisible", !blob)
    if (blob) {
      this.previewTarget.src = this.address
      this.fullTarget.href = this.address
    }
    this.element.dataset.postDrawn = blob ? `${this.kept.shape}:${this.kept.style}:${this.pictureKey}:${this.left}` : ""
  }

  fonts() {
    this.fontsLoaded ||= Promise.all(FONTS.map((font) => document.fonts.load(font).catch(() => null)))
    return this.fontsLoaded
  }

  picture() {
    const key = this.pictureKey
    if (key === "none") return null
    if (key === "own") return this.ownImage
    this.images[key] ||= new Promise((resolve) => {
      const image = new Image()
      image.onload = () => resolve(image)
      image.onerror = () => resolve(null)
      image.src = this.post.pictures.find((picture) => picture.key === key).url
    })
    return this.images[key]
  }

  // Lays the post out on the stage. When the dates do not fit, the rows are
  // made smaller, down to three fifths; past that the last dates are left
  // off and the picture says how many more there are.
  layOut(dates, image) {
    let shown = dates
    this.left = 0
    for (;;) {
      for (let k = 1; k > 0.59; k -= 0.05) {
        this.stageTarget.innerHTML = this.template(shown, this.left, k, Boolean(image))
        const root = this.stageTarget.firstElementChild
        this.shrink(root)
        if (!this.spills(root) || (k <= 0.64 && shown.length <= 1)) return root
      }
      shown = shown.slice(0, -1)
      this.left += 1
    }
  }

  // A name or a month too long for its line is set smaller until it fits.
  shrink(root) {
    root.querySelectorAll("[data-shrink]").forEach((words) => {
      let size = parseFloat(words.style.fontSize)
      const least = size * 0.4
      while (words.scrollWidth > words.clientWidth + 1 && size > least) {
        size -= 2
        words.style.fontSize = `${size}px`
      }
    })
  }

  spills(root) {
    return [root, ...root.querySelectorAll("[data-box]")].some((box) => {
      const last = box.lastElementChild
      if (!last) return false
      const inside = box.getBoundingClientRect().bottom - (parseFloat(getComputedStyle(box).paddingBottom) || 0)
      return last.getBoundingClientRect().bottom > inside + 0.5
    })
  }

  template(dates, left, k, picture) {
    const post = this.post
    const view = {
      dates, k, picture, px: (size) => Math.round(size * k),
      month: esc(post.month), name: esc(post.name), headline: esc(post.headline), address: esc(post.address),
      own: esc((this.kept.line || "").trim()),
      more: left ? `And ${left} more ${left === 1 ? "date" : "dates"}.` : ""
    }
    return this.story ? this.storyPost(view) : this[`${this.kept.style}Post`](view)
  }

  // The line of their own, and how many dates did not fit.
  words(view, style) {
    return [view.more, view.own].filter(Boolean).map((words) => `<p style="${style}">${words}</p>`).join("")
  }

  nightPost(v) {
    const rows = v.dates.map((date) => `
      <div style="display:flex;align-items:center;gap:32px;min-height:${v.px(104)}px;border-top:2px solid #374151">
        <div style="flex:none;width:${v.px(142)}px;display:flex;align-items:baseline;gap:12px;white-space:nowrap">
          <span style="font-family:${SERIF};font-size:${v.px(60)}px;line-height:1">${date.day}</span>
          <span style="font-size:${v.px(22)}px;font-weight:700;letter-spacing:2px;color:${BLUSH};text-transform:uppercase">${esc(date.weekday)}</span>
        </div>
        <div style="flex:1;min-width:0;display:flex;flex-direction:column;gap:4px;padding:6px 0">
          <p style="font-size:${v.px(34)}px;font-weight:600;line-height:1.15">${esc(date.title)}</p>
          <p style="font-size:${v.px(24)}px;color:#d1d5db">${detail(date)}</p>
        </div>
      </div>`).join("")
    return `<div style="width:1080px;height:1440px;box-sizing:border-box;padding:72px;background:${INK};color:#ffffff;display:flex;flex-direction:column;gap:36px;font-family:${SANS};line-height:normal">
      <header style="display:flex;gap:40px;align-items:flex-end;justify-content:space-between">
        <div style="flex:1;min-width:0;display:flex;flex-direction:column;gap:14px">
          <p style="font-size:30px;font-weight:700;letter-spacing:6px;text-transform:uppercase;color:${BLUSH}">On stage in</p>
          <h1 data-shrink style="font-family:${SERIF};font-weight:900;font-size:120px;line-height:0.95;white-space:nowrap">${v.month}</h1>
          <p style="font-size:40px;font-weight:600">${v.name}${v.headline ? ` <span style="font-weight:400;color:#d1d5db">· ${v.headline}</span>` : ""}</p>
        </div>
        ${v.picture ? `<div data-picture style="flex:none;width:250px;height:312px;border-radius:16px;background:${BLUSH}"></div>` : ""}
      </header>
      <div style="display:flex;flex-direction:column">${rows}</div>
      ${this.words(v, "font-size:30px;line-height:1.35;color:#f3f4f6")}
      ${v.address ? `<footer style="margin-top:auto;display:flex;align-items:center;justify-content:space-between;gap:24px;padding:28px 36px;border-radius:16px;background:${BLUSH};color:${INK}">
        <span style="flex:none;font-size:30px;font-weight:700">Find out more</span>
        <span data-shrink style="min-width:0;font-family:${SERIF};font-size:36px;white-space:nowrap">${v.address}</span>
      </footer>` : ""}
    </div>`
  }

  posterPost(v) {
    const rows = v.dates.map((date) => `
      <div style="display:flex;align-items:center;gap:28px">
        <div style="flex:none;width:${v.px(124)}px;height:${v.px(92)}px;border-radius:12px;background:${INK};color:#ffffff;display:flex;flex-direction:column;align-items:center;justify-content:center">
          <span style="font-size:${v.px(20)}px;font-weight:800;letter-spacing:3px;color:${BLUSH};text-transform:uppercase">${esc(date.weekday)}</span>
          <span style="font-size:${v.px(52)}px;font-weight:900;line-height:1">${date.day}</span>
        </div>
        <div style="flex:1;min-width:0;display:flex;flex-direction:column;gap:2px">
          <p style="font-size:${v.px(40)}px;font-weight:900;line-height:1.1;letter-spacing:-1px">${esc(date.title)}</p>
          <p style="font-size:${v.px(25)}px;font-weight:600">${detail(date)}</p>
        </div>
      </div>`).join("")
    return `<div style="width:1080px;height:1440px;box-sizing:border-box;padding:72px;background:#f472b6;color:${INK};display:flex;flex-direction:column;gap:32px;font-family:${SANS};line-height:normal">
      <header style="display:flex;flex-direction:column;gap:4px">
        <p data-shrink style="font-size:40px;font-weight:900;letter-spacing:4px;text-transform:uppercase;white-space:nowrap">${v.name} live</p>
        <h1 data-shrink style="font-size:164px;font-weight:900;line-height:0.9;letter-spacing:-8px;text-transform:uppercase;white-space:nowrap">${v.month}</h1>
      </header>
      <div style="display:flex;flex-direction:column;gap:${v.px(16)}px">${rows}</div>
      ${this.words(v, "font-size:30px;font-weight:600;line-height:1.3")}
      ${v.address ? `<footer style="margin-top:auto;display:flex;align-items:center;justify-content:space-between;gap:24px;padding:26px 34px;border-radius:12px;background:${INK};color:#ffffff">
        <span style="flex:none;font-size:30px;font-weight:800;text-transform:uppercase;letter-spacing:2px;color:${BLUSH}">More at</span>
        <span data-shrink style="min-width:0;font-size:36px;font-weight:800;white-space:nowrap">${v.address}</span>
      </footer>` : ""}
    </div>`
  }

  // The Photo post and the story are one layout at two sizes.
  photoPost(v) { return this.pictureOnTop(v, { height: 1440, picture: 500, band: "26px 72px", name: 60, month: 28, body: "36px 72px 56px", gap: 22, row: 86, when: [150, 28], title: 32, detail: 23, line: 27, foot: [30, 34] }) }

  // A story keeps clear of Instagram's own controls: 250 at the top, 290 at the bottom.
  storyPost(v) { return this.pictureOnTop(v, { height: 1920, picture: 700, clear: 250, band: "28px 72px", name: 64, month: 30, body: "32px 72px 290px", gap: 24, row: 92, when: [160, 30], title: 34, detail: 24, line: 28, foot: [30, 36] }) }

  pictureOnTop(v, s) {
    const rows = v.dates.map((date) => `
      <div style="display:flex;align-items:center;gap:28px;min-height:${v.px(s.row)}px;border-bottom:2px solid #e5e7eb">
        <span style="flex:none;width:${v.px(s.when[0])}px;font-size:${v.px(s.when[1])}px;font-weight:700;color:${PINK}">${esc(date.weekday)} ${date.day}</span>
        <div style="flex:1;min-width:0;display:flex;flex-direction:column;gap:2px;padding:6px 0">
          <p style="font-size:${v.px(s.title)}px;font-weight:700;line-height:1.15">${esc(date.title)}</p>
          <p style="font-size:${v.px(s.detail)}px;color:${GREY}">${detail(date)}</p>
        </div>
      </div>`).join("")
    const top = v.picture
      ? `<div data-picture style="flex:none;width:100%;height:${s.picture}px;background:#fbcfe8"></div>`
      : (s.clear ? `<div style="flex:none;height:${s.clear}px;background:${INK}"></div>` : "")
    return `<div style="width:1080px;height:${s.height}px;box-sizing:border-box;background:#ffffff;color:${INK};display:flex;flex-direction:column;font-family:${SANS};line-height:normal">
      ${top}
      <header style="flex:none;display:flex;align-items:baseline;justify-content:space-between;gap:24px;padding:${s.band};background:${INK};color:#ffffff">
        <h1 data-shrink style="flex:1;min-width:0;font-family:${SERIF};font-weight:400;font-size:${s.name}px;line-height:1;white-space:nowrap">${v.name}</h1>
        <p style="flex:none;font-size:${s.month}px;font-weight:700;letter-spacing:4px;text-transform:uppercase;color:${BLUSH}">${v.month}</p>
      </header>
      <div data-box style="flex:1;padding:${s.body};display:flex;flex-direction:column;gap:${s.gap}px">
        <div style="display:flex;flex-direction:column">${rows}</div>
        ${this.words(v, `font-size:${s.line}px;line-height:1.35;color:${GREY}`)}
        ${v.address ? `<footer style="margin-top:auto;display:flex;align-items:center;justify-content:space-between;gap:24px">
          <span style="flex:none;font-size:${s.foot[0]}px;font-weight:700">Find out more</span>
          <span data-shrink style="min-width:0;font-family:${SERIF};font-size:${s.foot[1]}px;color:${PINK};white-space:nowrap">${v.address}</span>
        </footer>` : ""}
      </div>
    </div>`
  }

  tourPost(v) {
    const month = String(this.post.month_number)
    const rows = v.dates.map((date) => `
      <div style="display:grid;grid-template-columns:${v.px(150)}px 1fr auto;align-items:center;gap:24px;min-height:${v.px(112)}px;border-bottom:2px solid ${INK}">
        <span style="font-size:${v.px(44)}px;font-weight:900;letter-spacing:1px">${month}.${date.day}</span>
        <span style="font-size:${v.px(30)}px;font-weight:800;line-height:1.15;text-transform:uppercase;letter-spacing:1px;padding:6px 0">${esc(date.title)}</span>
        <span style="max-width:340px;font-size:${v.px(22)}px;font-weight:600;text-align:right;text-transform:uppercase;letter-spacing:2px;color:${GREY}">${esc(date.venue)}</span>
      </div>`).join("")
    return `<div style="width:1080px;height:1440px;box-sizing:border-box;padding:80px 72px 72px;background:#ffffff;color:${INK};display:flex;flex-direction:column;gap:34px;font-family:${SANS};line-height:normal">
      <header style="display:flex;flex-direction:column;gap:14px;text-align:center">
        <h1 data-shrink style="font-size:92px;font-weight:900;line-height:1;letter-spacing:10px;text-transform:uppercase;white-space:nowrap">${v.name}</h1>
        <p style="font-size:28px;font-weight:800;letter-spacing:12px;text-transform:uppercase">The ${v.month} dates</p>
      </header>
      <div style="display:flex;flex-direction:column;border-top:6px solid ${INK}">${rows}</div>
      ${this.words(v, `font-size:27px;line-height:1.35;text-align:center;color:${GREY}`)}
      ${v.address ? `<footer style="margin-top:auto;display:flex;flex-direction:column;gap:8px;padding:26px 34px;background:${INK};color:#ffffff;text-align:center">
        <span style="font-size:22px;font-weight:800;letter-spacing:8px;text-transform:uppercase">Find out more</span>
        <span data-shrink style="font-size:38px;font-weight:800;white-space:nowrap">${v.address}</span>
      </footer>` : ""}
    </div>`
  }

  calendarPost(v) {
    const post = this.post
    const on = new Set(v.dates.map((date) => date.day))
    const cell = (day) => `<span style="height:${v.px(82)}px;display:flex;align-items:center;justify-content:center">${day ? `<span style="width:${v.px(72)}px;height:${v.px(72)}px;border-radius:9999px;${on.has(day) ? `background:${PINK};color:#ffffff;font-weight:700` : "color:#4b5563;font-weight:500"};display:flex;align-items:center;justify-content:center;font-size:${v.px(34)}px">${day}</span>` : ""}</span>`
    const cells = [...Array(post.first_weekday).fill(0), ...Array.from({ length: post.days }, (_, index) => index + 1)]
    const rows = v.dates.map((date) => `
      <div style="display:flex;align-items:center;gap:20px;min-height:${v.px(58)}px;border-bottom:2px solid #fbcfe8">
        <span style="flex:none;width:${v.px(56)}px;font-size:${v.px(30)}px;font-weight:700;color:${PINK}">${date.day}</span>
        <span style="flex:1;min-width:0;font-size:${v.px(28)}px;font-weight:700;padding:4px 0">${esc(date.title)}</span>
        <span style="flex:none;max-width:45%;text-align:right;font-size:${v.px(22)}px;color:${GREY}">${detail(date)}</span>
      </div>`).join("")
    return `<div style="width:1080px;height:1440px;box-sizing:border-box;padding:64px;background:#fdf2f8;color:${INK};display:flex;flex-direction:column;gap:26px;font-family:${SANS};line-height:normal">
      <header style="display:flex;flex-direction:column;gap:8px">
        <p data-shrink style="font-size:30px;font-weight:700;letter-spacing:4px;text-transform:uppercase;color:${PINK};white-space:nowrap">${v.name} · on stage</p>
        <h1 style="font-family:${SERIF};font-weight:400;font-size:112px;line-height:1">${v.month}</h1>
      </header>
      <div style="display:grid;grid-template-columns:repeat(7,minmax(0,1fr));row-gap:4px">
        ${["S", "M", "T", "W", "T", "F", "S"].map((day) => `<span style="height:36px;text-align:center;font-size:22px;font-weight:700;letter-spacing:2px;color:#4b5563">${day}</span>`).join("")}
        ${cells.map(cell).join("")}
      </div>
      <div style="display:flex;flex-direction:column;border-top:3px solid ${INK}">${rows}</div>
      ${this.words(v, `font-size:26px;line-height:1.35;color:${GREY}`)}
      ${v.address ? `<footer style="margin-top:auto;display:flex;align-items:center;justify-content:space-between;gap:24px;padding:24px 32px;border-radius:16px;background:${INK};color:#ffffff">
        <span style="flex:none;font-size:28px;font-weight:700">Find out more</span>
        <span data-shrink style="min-width:0;font-family:${SERIF};font-size:34px;color:${BLUSH};white-space:nowrap">${v.address}</span>
      </footer>` : ""}
    </div>`
  }

  // Draws the laid-out post onto a canvas: every box's fill and rules, the
  // picture where its place is marked, and every letter where the browser put it.
  paint(root, image) {
    const canvas = document.createElement("canvas")
    canvas.width = root.offsetWidth
    canvas.height = root.offsetHeight
    const ctx = canvas.getContext("2d")
    const origin = root.getBoundingClientRect()
    const range = document.createRange()

    const outline = (box, radius) => {
      const r = Math.min(radius, box.w / 2, box.h / 2)
      ctx.beginPath()
      ctx.moveTo(box.x + r, box.y)
      ctx.arcTo(box.x + box.w, box.y, box.x + box.w, box.y + box.h, r)
      ctx.arcTo(box.x + box.w, box.y + box.h, box.x, box.y + box.h, r)
      ctx.arcTo(box.x, box.y + box.h, box.x, box.y, r)
      ctx.arcTo(box.x, box.y, box.x + box.w, box.y, r)
      ctx.closePath()
    }

    const letters = (node, style) => {
      if (!node.nodeValue.trim()) return
      const upper = style.textTransform === "uppercase"
      const spaced = (parseFloat(style.letterSpacing) || 0) !== 0
      ctx.font = `${style.fontStyle} ${style.fontWeight} ${style.fontSize} ${style.fontFamily}`
      ctx.fillStyle = style.color
      ctx.textBaseline = "alphabetic"
      const measure = ctx.measureText("Hg")
      const rise = measure.fontBoundingBoxAscent / (measure.fontBoundingBoxAscent + measure.fontBoundingBoxDescent)
      let run = null
      const draw = () => { if (run) ctx.fillText(run.words, run.x, run.y); run = null }
      let at = 0
      for (const letter of node.nodeValue) {
        range.setStart(node, at)
        range.setEnd(node, at + letter.length)
        at += letter.length
        const spot = range.getClientRects()[0]
        if (!spot || spot.width === 0) continue
        const shown = upper ? letter.toUpperCase() : letter
        // A line with ordinary spacing is drawn whole, so its letters sit
        // together as the browser set them; spaced letters go one at a time.
        if (run && !spaced && Math.abs(run.top - spot.top) < 1) run.words += shown
        else {
          draw()
          run = { words: shown, x: spot.left - origin.left, y: spot.top - origin.top + spot.height * rise, top: spot.top }
        }
      }
      draw()
    }

    const walk = (element) => {
      const style = getComputedStyle(element)
      const rect = element.getBoundingClientRect()
      const box = { x: rect.left - origin.left, y: rect.top - origin.top, w: rect.width, h: rect.height }
      const radius = parseFloat(style.borderTopLeftRadius) || 0
      if (style.backgroundColor !== "rgba(0, 0, 0, 0)" && style.backgroundColor !== "transparent") {
        outline(box, radius)
        ctx.fillStyle = style.backgroundColor
        ctx.fill()
      }
      if (element.hasAttribute("data-picture") && image) {
        ctx.save()
        outline(box, radius)
        ctx.clip()
        // Fills its place and keeps the top third, where a face is.
        const scale = Math.max(box.w / image.naturalWidth, box.h / image.naturalHeight)
        const [w, h] = [image.naturalWidth * scale, image.naturalHeight * scale]
        ctx.drawImage(image, box.x + (box.w - w) / 2, box.y + (box.h - h) * 0.3, w, h)
        ctx.restore()
      }
      for (const side of ["Top", "Bottom"]) {
        const width = parseFloat(style[`border${side}Width`]) || 0
        if (width > 0 && style[`border${side}Style`] !== "none") {
          ctx.fillStyle = style[`border${side}Color`]
          ctx.fillRect(box.x, side === "Top" ? box.y : box.y + box.h - width, box.w, width)
        }
      }
      element.childNodes.forEach((node) => {
        if (node.nodeType === Node.TEXT_NODE) letters(node, style)
        else if (node.nodeType === Node.ELEMENT_NODE) walk(node)
      })
    }
    walk(root)
    return canvas
  }

  // ---- Sharing and saving ----

  get fileName() { return `my-shows-${this.post.month.toLowerCase()}${this.story ? "-story" : ""}.png` }

  get caption() {
    const lines = this.chosen.map((date) => [`${date.weekday} ${date.day}`, date.title, date.venue, date.time].filter(Boolean).join(" · "))
    return [`My shows in ${this.post.month}`, ...lines, (this.kept.line || "").trim(), this.post.link ? `Find out more: ${this.post.link}` : ""].filter(Boolean).join("\n")
  }

  copyCaption() {
    if (!navigator.clipboard?.writeText) return Promise.resolve(false)
    return navigator.clipboard.writeText(this.caption).then(() => true, () => false)
  }

  download() {
    const link = document.createElement("a")
    link.href = this.address
    link.download = this.fileName
    document.body.appendChild(link)
    link.click()
    link.remove()
  }

  // On a phone this opens the share sheet with the picture, for Instagram;
  // where a browser cannot share a file, the picture is saved.
  async share() {
    if (!this.blob) return
    const file = new File([this.blob], this.fileName, { type: "image/png" })
    const copying = this.copyCaption()
    let saved = false
    if (navigator.canShare?.({ files: [file] })) {
      try { await navigator.share({ files: [file] }) } catch (error) {
        if (error.name === "AbortError") return
        this.download()
        saved = true
      }
    } else {
      this.download()
      saved = true
    }
    this.say(saved, await copying)
  }

  save() {
    if (!this.blob) return
    this.download()
    this.say(true, false)
  }

  say(saved, copied) {
    const caption = this.post.link ? "a caption with your link is copied, ready to paste" : "a caption is copied, ready to paste"
    const words = saved && copied ? `The picture is saved, and ${caption}.` : saved ? "The picture is saved." : copied ? `${caption.charAt(0).toUpperCase()}${caption.slice(1)}.` : ""
    if (words) this.saidTarget.textContent = words
  }
}
