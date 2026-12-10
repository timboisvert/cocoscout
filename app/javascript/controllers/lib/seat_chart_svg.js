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
  entrance: { box: "fill-white stroke-gray-400", text: "fill-gray-500", rx: 3, dash: "4 3" }
}

export function drawChart(svg, payload, opts = {}) {
  svg.setAttribute("viewBox", `0 0 ${payload.width} ${payload.height}`)
  svg.replaceChildren()
  const drawn = { labels: new Map(), sections: new Map(), seats: new Map() }
  for (const label of payload.labels || []) drawn.labels.set(label.id, drawLabel(svg, label))
  for (const section of payload.sections || []) drawn.sections.set(section.id, drawSection(svg, section, opts, drawn))
  return drawn
}

function drawLabel(svg, label) {
  const look = LABEL_LOOKS[label.kind] || LABEL_LOOKS.bar
  const g = make("g", { "data-label-id": label.id }, svg)
  make("rect", { x: label.x, y: label.y, width: label.width, height: label.height, rx: look.rx, "stroke-dasharray": look.dash, class: look.box }, g)
  make("text", { x: label.x + label.width / 2, y: label.y + label.height / 2 + 3.5, "text-anchor": "middle",
    class: `${look.text} text-[10px] font-semibold uppercase tracking-wide select-none pointer-events-none` }, g, label.text)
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

function drawSection(svg, section, opts, drawn) {
  const g = make("g", { "data-section-id": section.id }, svg)
  const caption = opts.caption ? opts.caption(section) : section.name
  if (caption) make("text", { x: section.x, y: section.y + 12, class: "fill-gray-500 text-[11px] font-semibold select-none" }, g, caption)

  if (section.kind === "standing") {
    const box = make("rect", { x: section.x, y: section.y + 18, width: section.width, height: section.height - 18, rx: 8,
      "data-standing": section.id, class: opts.standingClass ? opts.standingClass(section) : "fill-pink-50 stroke-pink-300" }, g)
    make("text", { x: section.x + section.width / 2, y: section.y + 18 + (section.height - 18) / 2 + 4, "text-anchor": "middle",
      class: "fill-gray-700 text-[12px] select-none pointer-events-none" }, g,
      opts.standingWords ? opts.standingWords(section) : `Standing room for ${section.standing_capacity}`)
    if (opts.onStanding) opts.onStanding(section, box)
    return g
  }

  if (section.kind === "tables") {
    for (const top of tableTops(section)) {
      const look = { "data-table": top.label, class: "fill-gray-100 stroke-gray-300" }
      const shape = top.shape === "round"
        ? make("circle", { cx: top.cx, cy: top.cy, r: top.width / 2, ...look }, g)
        : make("rect", { x: top.cx - top.width / 2, y: top.cy - top.height / 2, width: top.width, height: top.height, rx: 6, ...look }, g)
      make("text", { x: top.cx, y: top.cy + 3.5, "text-anchor": "middle", class: "fill-gray-500 text-[10px] font-semibold select-none pointer-events-none" }, g, top.label)
      if (opts.onTable) opts.onTable(top, section, shape)
    }
  } else {
    for (const [row, seats] of rowsOf(section)) {
      const letter = make("text", { x: section.x + 10, y: seats[0].y + 3.5, "text-anchor": "middle", "data-row": row,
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
