// Draws a seat chart as SVG from a payload (Ticketing::ChartPayload for the
// chart's workspace, Ticketing::Seating#payload for a date). One picture
// for every place a chart is shown: the workspace, a production's zones, a
// date's seat map, and a buyer's picker. Each place says how a seat looks
// and what happens when it is picked; the room itself (labels, sections,
// table tops, row letters, standing areas) is drawn the same way everywhere.
//
//   const drawn = drawChart(svg, payload, {
//     caption: (section) => "Orchestra · Premium",   // the line over a section; null for none
//     seatClass: (seat, section) => "fill-white stroke-gray-400 text-gray-700",
//     seatStyle: (seat, section) => "fill: #f472b6", // optional, for a zone's color
//     seatTitle: (seat, section) => "Orchestra A 1",
//     standingClass: (section) => "fill-pink-50 stroke-pink-300",
//     standingWords: (section) => "Standing room for 30",
//     onSeat: (seat, section, circle) => {},         // attach what a seat does
//     onTable: (top, section, shape) => {},
//     onRow: (row, section, letter) => {}
//   })
//
// drawn.labels, drawn.sections, and drawn.seats map ids to their elements.
//
// A section, a table, or a label can be turned (rotation, in degrees,
// clockwise about its middle). Seats are always drawn where they are stored:
// a turned section's seats were turned when it was. A chart with nothing
// turned draws exactly as it did before anything could be.

const NS = "http://www.w3.org/2000/svg"

export const SEAT_RADIUS = 11
export const SEAT_LETTERS = { wheelchair: "W", companion: "C", restricted_view: "R" }

export function make(tag, attrs = {}, parent = null, text = null) {
  const el = document.createElementNS(NS, tag)
  for (const [key, value] of Object.entries(attrs)) if (value != null) el.setAttribute(key, value)
  if (text != null) el.textContent = text
  if (parent) parent.appendChild(el)
  return el
}

const LABEL_LOOKS = {
  stage: { box: "fill-gray-300", text: "fill-gray-600", rx: 5 },
  bar: { box: "fill-gray-100 stroke-gray-400", text: "fill-gray-600", rx: 3 },
  entrance: { box: "fill-white stroke-gray-400", text: "fill-gray-500", rx: 3, dash: "4 3" },
  sound_booth: { box: "fill-gray-200 stroke-gray-400", text: "fill-gray-600", rx: 3 },
  dance_floor: { box: "fill-gray-50 stroke-gray-300", text: "fill-gray-500", rx: 3, dash: "2 3" },
  // A pillar and a wall carry no words: they are what they look like.
  pillar: { box: "fill-gray-500", rx: 3, silent: true },
  wall: { box: "fill-gray-500", rx: 1, silent: true },
  // Words alone: "Restrooms", "Coat check".
  words: { box: "fill-transparent", text: "fill-gray-600", rx: 3 }
}

export function drawChart(svg, payload, opts = {}) {
  svg.setAttribute("viewBox", `0 0 ${payload.width} ${payload.height}`)
  svg.replaceChildren()
  const drawn = { labels: new Map(), sections: new Map(), seats: new Map() }
  for (const label of payload.labels || []) drawn.labels.set(label.id, drawLabel(svg, label))
  for (const section of payload.sections || []) drawn.sections.set(section.id, drawSection(svg, section, opts, drawn))
  return drawn
}

// "rotate(30 cx cy)" for something turned; null when it is not.
function turned(rotation, cx, cy) {
  return rotation ? `rotate(${rotation} ${cx} ${cy})` : null
}

// Words on something turned stay the right way up.
function upright(rotation) {
  const turn = ((rotation || 0) % 360 + 360) % 360
  return turn > 90 && turn < 270 ? 180 : 0
}

// The box around a frame turned about its middle.
export function turnedBox(thing) {
  const turn = (thing.rotation || 0) * Math.PI / 180
  if (!turn) return { x: thing.x, y: thing.y, width: thing.width, height: thing.height }
  const cos = Math.abs(Math.cos(turn)), sin = Math.abs(Math.sin(turn))
  const width = thing.width * cos + thing.height * sin
  const height = thing.width * sin + thing.height * cos
  return { x: thing.x + thing.width / 2 - width / 2, y: thing.y + thing.height / 2 - height / 2, width, height }
}

// A label's outline: a box, a box with a rounded front (its lower edge, as
// drawn before turning), a half circle with its flat side up, or a circle.
export function labelPath(label) {
  const { x, y, width: w, height: h } = label
  if (label.shape === "circle") return `M ${x} ${y + h / 2} a ${w / 2} ${h / 2} 0 1 0 ${w} 0 a ${w / 2} ${h / 2} 0 1 0 ${-w} 0 Z`
  if (label.shape === "half") return `M ${x} ${y} H ${x + w} A ${w / 2} ${h} 0 0 1 ${x} ${y} Z`
  if (label.shape === "rounded") {
    const deep = Math.min(h, w / 2)
    return `M ${x} ${y} H ${x + w} V ${y + h - deep} A ${w / 2} ${deep} 0 0 1 ${x} ${y + h - deep} Z`
  }
  return null
}

function drawLabel(svg, label) {
  const look = LABEL_LOOKS[label.kind] || LABEL_LOOKS.bar
  const g = make("g", { "data-label-id": label.id }, svg)
  const cx = label.x + label.width / 2
  const cy = label.y + label.height / 2
  const path = labelPath(label)
  const shape = path
    ? make("path", { d: path, "stroke-dasharray": look.dash, class: look.box }, g)
    : make("rect", { x: label.x, y: label.y, width: label.width, height: label.height, rx: look.rx, "stroke-dasharray": look.dash, class: look.box }, g)
  if (label.rotation) shape.setAttribute("transform", turned(label.rotation, cx, cy))
  if (look.silent) return g
  // A half circle's words sit in its thick part, up by its flat side.
  const wordsY = label.shape === "half" ? label.y + label.height * 0.4 : cy
  const words = make("text", { x: cx, y: wordsY + 3.5, "text-anchor": "middle",
    class: `${look.text} text-[10px] font-semibold uppercase tracking-wide select-none pointer-events-none` }, g, label.text)
  if (label.rotation) words.setAttribute("transform", `${turned(label.rotation, cx, cy)} ${turned(upright(label.rotation), cx, wordsY) || ""}`.trim())
  return g
}

// A section's seats by row (or table), in the order they came.
export function rowsOf(section) {
  const rows = new Map()
  for (const seat of section.seats || []) (rows.get(seat.row) || rows.set(seat.row, []).get(seat.row)).push(seat)
  return rows
}

// Each table's top. A payload without them (an older one) gets a round top
// in the middle of the table's seats.
function tableTops(section) {
  if (section.tables?.length) return section.tables
  return [...rowsOf(section)].map(([label, seats]) => ({
    label, shape: "round", width: 52, height: 52,
    cx: seats.reduce((sum, seat) => sum + seat.x, 0) / seats.length,
    cy: seats.reduce((sum, seat) => sum + seat.y, 0) / seats.length
  }))
}

// How far a seat's middle is from the edge of its table, and a bench
// behind it at a booth.
const REACH = 15
const SIDE_VECTORS = { top: [0, -1], right: [1, 0], bottom: [0, 1], left: [-1, 0] }

// A table's top: a circle, a box, a half circle (flat side up, as drawn
// before turning), or a booth (a box, with a bench behind each side that
// has seats).
function drawTop(g, top, look) {
  const { cx, cy, width: w, height: h } = top
  let shape
  if (top.shape === "round") shape = make("circle", { cx, cy, r: w / 2, ...look }, g)
  else if (top.shape === "half") shape = make("path", { d: `M ${cx - w / 2} ${cy - h / 2} H ${cx + w / 2} A ${w / 2} ${h} 0 0 1 ${cx - w / 2} ${cy - h / 2} Z`, ...look }, g)
  else shape = make("rect", { x: cx - w / 2, y: cy - h / 2, width: w, height: h, rx: 6, ...look }, g)
  if (top.rotation) shape.setAttribute("transform", turned(top.rotation, cx, cy))
  if (top.shape === "booth") {
    for (const side of top.sides || []) {
      const [ax, ay] = SIDE_VECTORS[side] || [0, 0]
      const out = REACH + 16
      const bench = ax === 0
        ? { x: cx - w / 2 - (top.sides.includes("left") ? out : 0), y: cy + ay * (h / 2 + out) - 3, width: w + (top.sides.includes("left") ? out : 0) + (top.sides.includes("right") ? out : 0), height: 6 }
        : { x: cx + ax * (w / 2 + out) - 3, y: cy - h / 2 - (top.sides.includes("top") ? out : 0), width: 6, height: h + (top.sides.includes("top") ? out : 0) + (top.sides.includes("bottom") ? out : 0) }
      make("rect", { ...bench, rx: 3, class: "fill-gray-300 pointer-events-none", transform: turned(top.rotation, cx, cy) }, g)
    }
  }
  return shape
}

// Where a row's letter goes: in the gutter down the section's left, as it
// always has; beside the row's first seat when the section is turned or its
// rows are not straight lines down the page.
function letterPlace(section, seats) {
  if (!section.rotation && !section.free) return { x: section.x + 10, y: seats[0].y }
  const first = seats[0]
  const next = seats[1]
  const turn = (section.rotation || 0) * Math.PI / 180
  let dx = next ? next.x - first.x : Math.cos(turn)
  let dy = next ? next.y - first.y : Math.sin(turn)
  const length = Math.hypot(dx, dy) || 1
  return { x: first.x - dx / length * 22, y: first.y - dy / length * 22 }
}

function drawSection(svg, section, opts, drawn) {
  const g = make("g", { "data-section-id": section.id }, svg)
  const caption = opts.caption ? opts.caption(section) : section.name
  const cx = section.x + section.width / 2
  const cy = section.y + section.height / 2
  // A turned section's name sits over the top left of the room it takes.
  const box = turnedBox(section)
  if (caption) make("text", { x: box.x, y: section.rotation ? box.y - 4 : section.y + 12, class: "fill-gray-500 text-[11px] font-semibold select-none" }, g, caption)

  if (section.kind === "standing") {
    const area = make("rect", { x: section.x, y: section.y + 18, width: section.width, height: section.height - 18, rx: 8,
      "data-standing": section.id, transform: turned(section.rotation, cx, cy), class: opts.standingClass ? opts.standingClass(section) : "fill-pink-50 stroke-pink-300" }, g)
    const words = make("text", { x: cx, y: section.y + 18 + (section.height - 18) / 2 + 4, "text-anchor": "middle",
      class: "fill-gray-700 text-[12px] select-none pointer-events-none" }, g,
      opts.standingWords ? opts.standingWords(section) : `Standing room for ${section.standing_capacity}`)
    if (section.rotation) words.setAttribute("transform", `${turned(section.rotation, cx, cy)} ${turned(upright(section.rotation), cx, section.y + 18 + (section.height - 18) / 2) || ""}`.trim())
    if (opts.onStanding) opts.onStanding(section, area)
    return g
  }

  if (section.kind === "tables") {
    for (const top of tableTops(section)) {
      const shape = drawTop(g, top, { "data-table": top.label, class: "fill-gray-100 stroke-gray-300" })
      make("text", { x: top.cx, y: top.cy + 3.5, "text-anchor": "middle", class: "fill-gray-500 text-[10px] font-semibold select-none pointer-events-none" }, g, top.label)
      if (opts.onTable) opts.onTable(top, section, shape)
    }
  } else {
    for (const [row, seats] of rowsOf(section)) {
      const at = letterPlace(section, seats)
      const letter = make("text", { x: at.x, y: at.y + 3.5, "text-anchor": "middle", "data-row": row,
        class: "fill-gray-400 text-[10px] font-semibold select-none" }, g, row)
      if (opts.onRow) opts.onRow(row, section, letter, seats)
    }
  }

  for (const seat of section.seats || []) {
    const circle = make("circle", { cx: seat.x, cy: seat.y, r: SEAT_RADIUS, "data-seat-id": seat.id, "data-status": seat.status, "data-kind": seat.kind,
      class: opts.seatClass ? opts.seatClass(seat, section) : "fill-white stroke-gray-400 text-gray-700",
      style: opts.seatStyle ? opts.seatStyle(seat, section) : null }, g)
    if (opts.seatTitle) make("title", {}, circle, opts.seatTitle(seat, section))
    const letter = SEAT_LETTERS[seat.kind]
    if (letter) {
      // The letter takes the seat's own text color (fill-current reads it).
      const mark = make("text", { x: seat.x, y: seat.y + 3.5, "text-anchor": "middle", class: `fill-current text-[9px] font-semibold select-none pointer-events-none ${textColor(circle)}` }, g, letter)
      mark.dataset.seatMark = seat.id
    }
    drawn.seats.set(seat.id, circle)
    if (opts.onSeat) opts.onSeat(seat, section, circle)
  }
  return g
}

// The text-* class a seat's look carries, for its letter.
function textColor(circle) {
  return (circle.getAttribute("class") || "").split(/\s+/).filter((name) => name.startsWith("text-")).join(" ")
}
