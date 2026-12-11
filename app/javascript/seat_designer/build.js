// Makes the things a chart is built from, out of the profile the Add modal
// fills in: a block of rows, a group of tables, a standing area, a stage or
// another label. Places come from the geometry modules; a plain block of
// straight rows or a plain grid of tables is laid out exactly as the charts
// drawn before the designer were.
//
// A profile is plain values ({ kind: "rows", name, rows, perRow, ... }). It
// is kept with the section (arrangement.profile), so Change opens on what
// was chosen. arrangement.free marks a section the chart's first page could
// not lay out again (curved, turned, on an arc, moved by hand).
//
// What can be selected and worked on: a "section" or a "label", and inside
// a section one "table" (with its chairs) or one "seat".

import { straightRows, curvedRows, grownCounts } from "seat_designer/geometry/rows"
import { aroundRows, aroundCounts } from "seat_designer/geometry/around"
import { arrangeTables, seatSides, usualSides, tableTop, chairsAround } from "seat_designer/geometry/tables"
import { nameAt, rowNames, byName } from "seat_designer/geometry/names"
import { turn, turnedBox, union, wrap, tidy as fix } from "seat_designer/geometry/transform"
import { SIDES, HEAD, GAP, PITCH } from "seat_designer/geometry/numbers"

export const SQUARE = 30 // one square of the grid: the room one seat takes
export const CAPTION = 18 // the strip over a standing area that carries its name
export const SEAT_PITCH = { close: 26, usual: 30, roomy: 36 }
export const ROW_PITCH = { close: 26, usual: 30, roomy: 40 }
export const TABLE_SHAPES = ["round", "square", "long", "half", "booth"]
export const ARRANGEMENTS = ["grid", "line", "arc", "half", "circle"]
export const TABLE_SALES = ["party", "table", "seats"]
// What of a profile is a fact about the thing, not where anything sits.
const FACTS = ["name", "text", "bestOrder", "capacity", "sale", "hasMinimum", "minimum", "reopen"]
export const LABEL_KINDS = ["stage", "bar", "entrance", "sound_booth", "dance_floor", "pillar", "wall", "words"]
// Kinds drawn with no words on them.
export const SILENT_KINDS = ["pillar", "wall"]
export const SNAP = 15 // half a square: what a moved or resized thing lands on
export const LABEL_SHAPES = ["", "rounded", "half", "circle"]

export const DEFAULTS = {
  rows: { name: "Seats", rows: 5, perRow: 10, ownCounts: false, counts: "", shape: "straight", sweep: 90, around: "", reach: "sides", grow: true, stagger: false,
    spacing: "usual", rowSpacing: "usual", firstRow: "A", skip: false, fromBack: false, firstNumber: 1, rightToLeft: false, bestOrder: "center" },
  tables: { name: "Tables", count: 6, seats: 4, shape: "round", sides: [...SIDES], arrangement: "grid", perRow: 3, stagger: false, sweep: 120, face: true,
    first: "T1", firstNumber: 1, sale: "party", hasMinimum: true, minimum: 2, reopen: false },
  standing: { name: "Standing room", capacity: 30, wide: 9, deep: 3 },
  stage: { text: "Stage", shape: "", wide: 12, deep: 3 },
  bar: { text: "Bar", shape: "", wide: 7, deep: 1 },
  entrance: { text: "Entrance", shape: "", wide: 5, deep: 1 },
  sound_booth: { text: "Sound booth", shape: "", wide: 3, deep: 2 },
  dance_floor: { text: "Dance floor", shape: "", wide: 8, deep: 6 },
  pillar: { text: "Pillar", shape: "circle", wide: 1, deep: 1 },
  wall: { text: "Wall", shape: "", wide: 10, deep: 0.5 },
  words: { text: "Restrooms", shape: "", wide: 5, deep: 1 }
}

export function newKey() {
  return crypto.randomUUID()
}

const whole = (value, low, high, otherwise) => {
  const number = parseInt(value, 10)
  return Number.isFinite(number) ? Math.min(Math.max(number, low), high) : otherwise
}
// To the half square: what resizing by hand lands on.
const halves = (value, low, high, otherwise) => {
  const number = Math.round(parseFloat(value) * 2) / 2
  return Number.isFinite(number) ? Math.min(Math.max(number, low), high) : otherwise
}
const among = (value, choices, otherwise) => (choices.includes(value) ? value : otherwise)
const yes = (value) => value === true || value === "true" || value === "1"
const rowName = (value, otherwise) => String(value ?? "").replace(/[^A-Za-z0-9]/g, "").toUpperCase().slice(0, 4) || otherwise

function clean(words, otherwise, most) {
  return String(words ?? "").replace(/\s+/g, " ").trim().slice(0, most) || otherwise
}

// "10, 12, 12" as numbers, each from 1 to 80, up to 60 rows.
function countList(text) {
  return String(text ?? "").split(/[^0-9]+/).filter(Boolean).slice(0, 60).map((one) => whole(one, 1, 80, 1))
}

// A profile with every value in bounds.
export function tidy(profile) {
  const base = { ...DEFAULTS[profile.kind], ...profile }
  if (profile.kind === "rows") {
    const counts = countList(base.counts)
    const ownCounts = yes(base.ownCounts) && counts.length > 0
    return { kind: "rows", name: clean(base.name, "Seats", 60), rows: ownCounts ? counts.length : whole(base.rows, 1, 60, 5), perRow: ownCounts ? counts[0] : whole(base.perRow, 1, 80, 10),
      ownCounts, counts: ownCounts ? counts.join(", ") : "", shape: among(base.shape, ["straight", "curved", "around"], "straight"), sweep: whole(base.sweep, 10, 360, 90),
      // Around a stage or another shape: which one (its key), and how far around it.
      around: String(base.around || "").slice(0, 40), reach: among(base.reach, ["sides", "front"], "sides"),
      grow: yes(base.grow), stagger: yes(base.stagger), spacing: among(base.spacing, Object.keys(SEAT_PITCH), "usual"), rowSpacing: among(base.rowSpacing, Object.keys(ROW_PITCH), "usual"),
      firstRow: rowName(base.firstRow, "A"), skip: yes(base.skip), fromBack: yes(base.fromBack), firstNumber: whole(base.firstNumber, 1, 9000, 1),
      rightToLeft: yes(base.rightToLeft), bestOrder: base.bestOrder === "front" ? "front" : "center" }
  }
  if (profile.kind === "tables") {
    const shape = among(base.shape, TABLE_SHAPES, "round")
    return { kind: "tables", name: clean(base.name, "Tables", 60), count: whole(base.count, 1, 60, 6), seats: whole(base.seats, 1, 20, 4), shape,
      sides: seatSides(shape, base.sides), arrangement: among(base.arrangement, ARRANGEMENTS, "grid"), perRow: whole(base.perRow, 1, 12, 3), stagger: yes(base.stagger),
      sweep: whole(base.sweep, 20, 300, 120), face: yes(base.face), first: rowName(base.first, "T1"), firstNumber: whole(base.firstNumber, 1, 9000, 1),
      sale: among(base.sale, TABLE_SALES, "seats"), hasMinimum: yes(base.hasMinimum), minimum: whole(base.minimum, 1, 60, 2), reopen: yes(base.reopen) }
  }
  if (profile.kind === "standing") {
    return { kind: "standing", name: clean(base.name, "Standing room", 60), capacity: whole(base.capacity, 1, 20000, 30), wide: halves(base.wide, 1, 100, 9), deep: halves(base.deep, 1, 100, 3) }
  }
  const kind = among(profile.kind, LABEL_KINDS, "bar")
  return { kind, text: clean(base.text, DEFAULTS[kind].text, 30), shape: among(base.shape || "", LABEL_SHAPES, ""), wide: halves(base.wide, 0.5, 100, 6), deep: halves(base.deep, 0.5, 100, 1) }
}

// The seats in each row a rows profile asks for, front row first.
// The stage or other shape a profile's rows go around, if it is on the chart.
export function aroundWhat(p, doc) {
  return p.shape === "around" ? (doc?.labels || []).find((label) => label.key === p.around) || null : null
}

export function rowCounts(p, doc = null) {
  if (p.ownCounts) return countList(p.counts)
  const stage = aroundWhat(p, doc)
  if (stage) return aroundCounts(p.perRow, p.rows, stage, { reach: p.reach, pitch: SEAT_PITCH[p.spacing], rowPitch: ROW_PITCH[p.rowSpacing], grow: p.grow })
  if (p.shape === "curved" && p.grow) return grownCounts(p.perRow, p.rows, { sweep: p.sweep, pitch: SEAT_PITCH[p.spacing], rowPitch: ROW_PITCH[p.rowSpacing] })
  return Array(p.rows).fill(p.perRow)
}

// "50 seats in 5 rows", for under the modal's picture.
export function words(profile, doc = null) {
  const p = tidy(profile)
  const count = (n, one, many) => `${n} ${n === 1 ? one : many}`
  if (p.kind === "rows") {
    const counts = rowCounts(p, doc)
    return `${count(counts.reduce((sum, n) => sum + n, 0), "seat", "seats")} in ${count(counts.length, "row", "rows")}`
  }
  if (p.kind === "tables") return `${count(p.count * p.seats, "seat", "seats")} at ${count(p.count, "table", "tables")}`
  if (p.kind === "standing") return `Standing room for ${p.capacity}`
  return `${p.wide} by ${p.deep} squares`
}

// "A gentle curve", "A half circle", "A whole ring": what a sweep looks like.
export function sweepWords(degrees) {
  if (degrees >= 355) return "A whole ring"
  if (degrees >= 175 && degrees <= 185) return "A half circle"
  if (degrees < 60) return "A gentle curve"
  if (degrees < 175) return "A deep curve"
  return "Most of a ring"
}

// The thing a profile describes, with its top left corner at (x, y).
// `prior` is the thing it replaces (Change): seats and tables in the same
// place in the order keep their keys, and so what is marked on them; a
// turned thing stays turned, about the same middle. Rows around a stage
// (`doc` is the chart, to find it on) sit where the stage is, whatever x
// and y say and however the rows were turned before.
export function build(profile, { x = 0, y = 0, prior = null, doc = null } = {}) {
  const p = tidy(profile)
  let kind = "section"
  let thing
  if (p.kind === "rows" && aroundWhat(p, doc)) return rowsAround(p, aroundWhat(p, doc), prior)
  if (p.kind === "rows") thing = rows(p, x, y, prior)
  else if (p.kind === "tables") thing = tables(p, x, y, prior)
  else if (p.kind === "standing") thing = standing(p, x, y, prior)
  else { kind = "label"; thing = label(p, x, y, prior) }
  if (prior?.rotation) {
    move(kind, thing, prior.x + prior.width / 2 - (thing.x + thing.width / 2), prior.y + prior.height / 2 - (thing.y + thing.height / 2))
    turnThing(kind, thing, prior.rotation)
  }
  return thing
}

// A section's seats by row, as they sit: rows from the front, seats from
// the left. (Names can run from the back, and numbers from the right.)
export function seatRows(section) {
  const byRow = new Map()
  for (const seat of section.seats || []) (byRow.get(seat.row) || byRow.set(seat.row, []).get(seat.row)).push(seat)
  const front = section.numbering?.front || []
  const place = (row) => (front.includes(row) ? front.indexOf(row) : front.length)
  const flip = section.arrangement?.profile?.rightToLeft ? -1 : 1
  return [...byRow].sort(([a], [b]) => place(a) - place(b) || byName(a, b)).map(([row, seats]) => [row, seats.sort((a, b) => flip * (a.number - b.number))])
}

function seat(old, values) {
  return { key: old?.key || newKey(), kind: old?.kind || "standard", killed: old?.killed || false, note: old?.note || null, sold: old?.sold || false, hand: false, ...values }
}

function section(prior, values) {
  return { key: prior?.key || newKey(), position: prior?.position || 0, rotation: 0, locked: prior?.locked || false, priced: prior?.priced || false,
    standing_capacity: 0, best_order: "center", numbering: {}, tables: [], seats: [], ...values }
}

// Rows around a stage's edge. The stage is not kept hold of: if it moves
// later, the rows stay where they were set out.
function rowsAround(p, stage, prior) {
  const old = prior ? seatRows(prior) : []
  const counts = rowCounts(p, { labels: [stage] })
  const names = rowNames(counts.length, { first: p.firstRow, skip: p.skip, fromBack: p.fromBack })
  const made = section(prior, {
    name: p.name, kind: "rows", x: 0, y: 0, width: 0, height: 0, best_order: p.bestOrder,
    numbering: p.fromBack ? { front: names } : {}, arrangement: { profile: p, free: true },
    seats: aroundRows(counts, stage, { reach: p.reach, pitch: SEAT_PITCH[p.spacing], rowPitch: ROW_PITCH[p.rowSpacing] }).map((place) => seat(old[place.row]?.[1][place.index], {
      row: names[place.row], number: p.firstNumber + (p.rightToLeft ? counts[place.row] - 1 - place.index : place.index), x: place.x, y: place.y
    }))
  })
  reframe(made)
  return made
}

function rows(p, x, y, prior) {
  // The stage its rows went around is gone: straight rows.
  if (p.shape === "around") p = { ...p, shape: "straight" }
  const old = prior ? seatRows(prior) : []
  const counts = rowCounts(p)
  const pitch = SEAT_PITCH[p.spacing]
  const rowPitch = ROW_PITCH[p.rowSpacing]
  const layout = p.shape === "curved"
    ? curvedRows(counts, { sweep: p.sweep, bestOrder: p.bestOrder, pitch, rowPitch })
    : straightRows(counts, { bestOrder: p.bestOrder, pitch, rowPitch, stagger: p.stagger })
  const names = rowNames(counts.length, { first: p.firstRow, skip: p.skip, fromBack: p.fromBack })
  const free = p.shape === "curved" || p.stagger || pitch !== 30 || rowPitch !== 30 || p.ownCounts || p.skip || p.fromBack || p.rightToLeft
  return section(prior, {
    name: p.name, kind: "rows", x, y, width: layout.width, height: layout.height, best_order: p.bestOrder,
    numbering: p.fromBack ? { front: names } : {}, arrangement: { profile: p, ...(free ? { free: true } : {}) },
    seats: layout.seats.map((place) => seat(old[place.row]?.[1][place.index], {
      row: names[place.row], number: p.firstNumber + (p.rightToLeft ? counts[place.row] - 1 - place.index : place.index), x: fix(x + place.dx), y: fix(y + place.dy)
    }))
  })
}

function tables(p, x, y, prior) {
  const old = prior ? seatRows(prior) : []
  const oldTables = prior ? [...(prior.tables || [])].sort((a, b) => byName(a.label, b.label)) : []
  const layout = arrangeTables(Array(p.count).fill(p.seats), { shape: p.shape, sides: p.sides, arrangement: p.arrangement, perRow: p.perRow, stagger: p.stagger, sweep: p.sweep, face: p.face })
  const free = !(p.arrangement === "grid" && !p.stagger) || p.shape === "half" || p.shape === "booth"
  return section(prior, {
    name: p.name, kind: "tables", x, y, width: layout.width, height: layout.height,
    // The section keeps a shape the chart's first page knows; each table has its own.
    table_shape: { half: "round", booth: "long" }[p.shape] || p.shape, table_sides: p.sides, tables_per_row: p.arrangement === "line" ? Math.min(p.count, 12) : p.perRow,
    ...saleOf(p),
    arrangement: { profile: p, ...(free ? { free: true } : {}) },
    tables: layout.tops.map((top) => ({ key: oldTables[top.table]?.key || newKey(), label: nameAt(p.first, top.table), x: fix(x + top.cx), y: fix(y + top.cy),
      width: top.width, height: top.height, shape: p.shape, rotation: top.rotation || 0, sides: p.sides, hand: false })),
    seats: layout.seats.map((place) => seat(old[place.table]?.[1][place.index], { row: nameAt(p.first, place.table), number: p.firstNumber + place.index, x: fix(x + place.dx), y: fix(y + place.dy) }))
  })
}

function standing(p, x, y, prior) {
  return section(prior, { name: p.name, kind: "standing", x, y, width: p.wide * SQUARE, height: p.deep * SQUARE + CAPTION, standing_capacity: p.capacity, arrangement: { profile: p } })
}

function label(p, x, y, prior) {
  return { key: prior?.key || newKey(), kind: p.kind, text: p.text, x, y, width: p.wide * SQUARE, height: p.deep * SQUARE, rotation: 0, shape: p.shape || null }
}

// The profile of a thing already on the chart, for Change: the one it was
// made from, or for a chart drawn before the designer, read from its seats.
export function profileOf(kind, thing) {
  if (kind === "label") {
    return tidy({ kind: thing.kind, text: thing.text, shape: thing.shape || "", wide: thing.width / SQUARE, deep: thing.height / SQUARE })
  }
  if (thing.kind === "standing") {
    return tidy({ kind: "standing", name: thing.name, capacity: thing.standing_capacity, wide: thing.width / SQUARE, deep: (thing.height - CAPTION) / SQUARE })
  }
  const kept = thing.arrangement?.profile
  // How its tables sell is the section's own; a chart drawn before the
  // designer has it and no profile.
  const sale = thing.kind === "tables" ? { sale: thing.table_sale || "seats", hasMinimum: thing.party_minimum != null, minimum: thing.party_minimum ?? 2, reopen: !!thing.reopen_empty_seats } : {}
  if (kept?.kind === thing.kind) return tidy({ ...kept, ...sale, name: thing.name, ...(thing.kind === "rows" ? { bestOrder: thing.best_order || kept.bestOrder } : {}) })

  const all = seatRows(thing)
  const most = Math.max(...all.map(([, seats]) => seats.length), 1)
  const firstNumber = all.length ? Math.min(...thing.seats.map((one) => one.number)) : 1
  if (thing.kind === "tables") {
    const shape = thing.table_shape || "round"
    return tidy({ kind: "tables", name: thing.name, count: Math.max(all.length, 1), seats: most, shape, sides: thing.table_sides?.length ? thing.table_sides : usualSides(shape),
      perRow: thing.tables_per_row || 4, first: all[0]?.[0] || "T1", firstNumber, ...sale })
  }
  return tidy({ kind: "rows", name: thing.name, rows: Math.max(all.length, 1), perRow: most, firstRow: all[0]?.[0] || "A", firstNumber, bestOrder: thing.best_order || "center" })
}

// What of a profile decides where things sit (the name and the order best
// seats are offered in do not).
export function layoutOf(profile) {
  return JSON.stringify(Object.fromEntries(Object.entries(profile).filter(([name]) => !FACTS.includes(name))))
}

// How a group of tables sells, as the section keeps it.
function saleOf(p) {
  const party = p.sale === "party"
  return { table_sale: p.sale, party_minimum: party && p.hasMinimum ? Math.min(p.minimum, p.seats || 60) : null, reopen_empty_seats: party && p.reopen }
}

// A changed profile's facts put on the thing, nothing moved: its name, the
// order its best seats are offered in, how many it holds, how its tables sell.
export function applyFacts(kind, thing, profile) {
  if (kind === "label") return void (thing.text = profile.text)
  thing.name = profile.name
  if (thing.kind === "rows") thing.best_order = profile.bestOrder
  if (thing.kind === "standing") thing.standing_capacity = profile.capacity
  if (thing.kind === "tables") Object.assign(thing, saleOf(profile))
  const facts = Object.fromEntries(Object.entries(profile).filter(([name]) => FACTS.includes(name)))
  if (thing.arrangement?.profile) thing.arrangement = { ...thing.arrangement, profile: { ...thing.arrangement.profile, ...facts } }
}

// A table or a chair here was placed by hand, or a chair added or removed.
export function handWork(section) {
  return (section.seats || []).some((one) => one.hand) || (section.tables || []).some((one) => one.hand) || section.arrangement?.hand === true
}

// ---- Moving and turning ----

export function tableSeats(section, table) {
  return (section.seats || []).filter((one) => one.row === table.label)
}

// Move a thing. A table takes its chairs; a table or a chair moved by
// itself is from then on placed by hand.
export function move(kind, thing, dx, dy, owner = null) {
  if (!dx && !dy) return
  const shift = (one) => { one.x = fix(one.x + dx); one.y = fix(one.y + dy) }
  shift(thing)
  if (kind === "section") {
    for (const one of thing.seats || []) shift(one)
    for (const one of thing.tables || []) shift(one)
  } else if (kind === "table") {
    for (const one of tableSeats(owner, thing)) shift(one)
    byHand(owner, thing)
  } else if (kind === "seat") {
    byHand(owner, thing)
  }
}

// Turn a thing clockwise about its middle. A section takes its seats and
// tables around with it; a table takes its chairs.
export function turnThing(kind, thing, degrees, owner = null) {
  if (!degrees) return
  if (kind === "table") {
    for (const one of tableSeats(owner, thing)) [one.x, one.y] = turn(one.x, one.y, thing.x, thing.y, degrees)
    thing.rotation = wrap((thing.rotation || 0) + degrees)
    return byHand(owner, thing)
  }
  if (kind === "section") {
    const cx = thing.x + thing.width / 2
    const cy = thing.y + thing.height / 2
    for (const one of thing.seats || []) [one.x, one.y] = turn(one.x, one.y, cx, cy, degrees)
    for (const one of thing.tables || []) {
      [one.x, one.y] = turn(one.x, one.y, cx, cy, degrees)
      one.rotation = wrap((one.rotation || 0) + degrees)
    }
  }
  thing.rotation = wrap((thing.rotation || 0) + degrees)
}

function byHand(owner, thing) {
  thing.hand = true
  owner.arrangement = { ...(owner.arrangement || {}), free: true, hand: true }
  reframe(owner)
}

// A section's frame again, around what is in it now (after a table or a
// chair is moved, added, or removed). Nothing in it moves.
export function reframe(section) {
  if (section.kind === "standing" || !(section.seats || []).length) return
  const cx = section.x + section.width / 2
  const cy = section.y + section.height / 2
  const back = (x, y) => turn(x, y, cx, cy, -(section.rotation || 0))
  const xs = [], ys = []
  for (const one of section.seats) { const [x, y] = back(one.x, one.y); xs.push(x - 11, x + 11); ys.push(y - 11, y + 11) }
  for (const one of section.tables || []) {
    const [x, y] = back(one.x, one.y)
    const reach = Math.hypot(one.width, one.height) / 2
    xs.push(x - reach, x + reach); ys.push(y - reach, y + reach)
  }
  const tables = section.kind === "tables"
  // Rows around a stage have their letters over their first seats: the
  // section's name sits clear above them.
  const around = section.arrangement?.profile?.shape === "around"
  const left = Math.min(...xs) - (tables ? GAP / 2 : 29)
  const top = Math.min(...ys) - (tables ? HEAD : around ? HEAD + 7 : HEAD - 7)
  const width = Math.max(...xs) - left + (tables ? GAP / 2 : 29)
  const height = Math.max(...ys) - top + (tables ? GAP / 2 : 11)
  // The new frame's middle, back where the chart is drawn.
  const [mx, my] = turn(left + width / 2, top + height / 2, cx, cy, section.rotation || 0)
  Object.assign(section, { x: fix(mx - width / 2), y: fix(my - height / 2), width: fix(width), height: fix(height) })
}

// ---- Sizing by hand ----

// What has handles to size it by: a stage or another shape, and a standing area.
export function sizable(kind, thing) {
  return kind === "label" || (kind === "section" && thing.kind === "standing")
}

// One edge or corner of a thing dragged to a point on the chart. `edge` is
// "n", "e", "s", "w" or a corner ("ne"); the opposite edge stays where it
// is on the chart, turned or not. `from` is the thing as it was when the
// drag began; `step` is what the edge lands on (0 for anywhere).
export function resize(kind, thing, from, edge, point, step = SNAP, grab = { x: 0, y: 0 }) {
  const cx = from.x + from.width / 2
  const cy = from.y + from.height / 2
  // The point in the thing's own frame, before turning.
  const [tx, ty] = turn(point.x, point.y, cx, cy, -(from.rotation || 0))
  const px = tx - grab.x
  const py = ty - grab.y
  // A standing area's floor starts under its name.
  const head = kind === "section" ? CAPTION : 0
  const least = SNAP
  let left = from.x, right = from.x + from.width, top = from.y + head, bottom = from.y + from.height
  // On the grid when it is not turned; by whole steps from where it was when it is.
  const land = (value, was) => (!step ? value : from.rotation ? was + Math.round((value - was) / step) * step : Math.round(value / step) * step)
  if (edge.includes("w")) left = Math.min(land(px, left), right - least)
  if (edge.includes("e")) right = Math.max(land(px, right), left + least)
  if (edge.includes("n")) top = Math.min(land(py, top), bottom - least)
  if (edge.includes("s")) bottom = Math.max(land(py, bottom), top + least)
  const width = right - left
  const height = bottom - top + head
  // The new frame's middle, back where the chart is drawn.
  const [mx, my] = turn(left + width / 2, top - head + height / 2, cx, cy, from.rotation || 0)
  Object.assign(thing, { x: fix(mx - width / 2), y: fix(my - height / 2), width: fix(width), height: fix(height) })
}

// How far from the edge a handle was taken hold of, in the thing's own
// frame, so the edge does not jump to the pointer when the drag begins.
export function grabOf(kind, from, edge, point) {
  const [px, py] = turn(point.x, point.y, from.x + from.width / 2, from.y + from.height / 2, -(from.rotation || 0))
  const head = kind === "section" ? CAPTION : 0
  return { x: edge.includes("w") ? px - from.x : edge.includes("e") ? px - (from.x + from.width) : 0,
    y: edge.includes("n") ? py - (from.y + head) : edge.includes("s") ? py - (from.y + from.height) : 0 }
}

// ---- A table's chairs ----

// One more chair at a table: its chairs are set around it again (the top
// grows if it has to), and the new one takes the first free number.
export function addChair(section, table) {
  const chairs = tableSeats(section, table).sort((a, b) => a.number - b.number)
  const count = chairs.length + 1
  const sides = seatSides(table.shape, table.sides)
  const top = tableTop(count, table.shape, sides)
  table.width = Math.max(table.width, top.width)
  table.height = table.shape === "half" ? table.width / 2 : Math.max(table.height, top.height)
  const taken = new Set(chairs.map((one) => one.number))
  let number = chairs.length ? chairs[0].number : 1
  while (taken.has(number)) number += 1
  const added = seat(null, { row: table.label, number, x: table.x, y: table.y })
  section.seats.push(added)
  const all = [...chairs, added].sort((a, b) => a.number - b.number)
  chairsAround(count, table.shape, sides, table.width, table.height, table.rotation || 0).forEach(([dx, dy], i) => {
    Object.assign(all[i], { x: fix(table.x + dx), y: fix(table.y + dy), hand: false })
  })
  byHand(section, table)
  return added
}

// One more seat at the end of a row of seats: the next number, one seat's
// room past the last seat, the way the row is going (a curved row carries
// on round its curve).
export function addSeat(section, row) {
  const seats = (section.seats || []).filter((one) => one.row === row).sort((a, b) => a.number - b.number)
  if (!seats.length) return null
  const [last, before, earlier] = [...seats].reverse()
  const usual = () => { const [x, y] = turn(PITCH, 0, 0, 0, section.rotation || 0); return { x, y } }
  const reach = (step) => Math.hypot(step.x, step.y)
  let step = before ? { x: last.x - before.x, y: last.y - before.y } : usual()
  // Seats that were pulled apart or onto each other by hand say nothing about the row's way.
  if (reach(step) < PITCH / 2 || reach(step) > PITCH * 2) step = usual()
  else if (earlier) {
    const was = { x: before.x - earlier.x, y: before.y - earlier.y }
    let bend = (Math.atan2(step.y, step.x) - Math.atan2(was.y, was.x)) * 180 / Math.PI
    bend = ((bend + 540) % 360) - 180
    if (reach(was) >= PITCH / 2 && Math.abs(bend) <= 45) { const [x, y] = turn(step.x, step.y, 0, 0, bend); step = { x, y } }
  }
  const taken = new Set(seats.map((one) => one.number))
  let number = last.number + 1
  while (taken.has(number)) number += 1
  const added = seat(null, { row, number, x: fix(last.x + step.x), y: fix(last.y + step.y) })
  section.seats.push(added)
  byHand(section, added)
  return added
}

// ---- Lining up and spacing several things ----

// Each found thing ({ kind, thing }) moved so that one side of every one is
// on one line: "left", "center", or "right" (across), "top", "middle", or
// "bottom" (down). The line is the group's own edge or middle, so the group
// stays where it is.
export function lineUp(found, to) {
  const boxes = found.map(({ kind, thing }) => box(kind, thing))
  const all = union(boxes)
  found.forEach(({ kind, thing }, i) => {
    const own = boxes[i]
    const dx = { left: all.x - own.x, center: all.x + all.width / 2 - (own.x + own.width / 2), right: all.x + all.width - (own.x + own.width) }[to] || 0
    const dy = { top: all.y - own.y, middle: all.y + all.height / 2 - (own.y + own.height / 2), bottom: all.y + all.height - (own.y + own.height) }[to] || 0
    move(kind, thing, fix(dx), fix(dy))
  })
}

// Three or more things with the same room between each and the next,
// "across" or "down". The two at the ends stay where they are.
export function spaceEvenly(found, way) {
  if (found.length < 3) return
  const [at, size] = way === "down" ? ["y", "height"] : ["x", "width"]
  const order = found.map((one) => ({ ...one, box: box(one.kind, one.thing) })).sort((a, b) => a.box[at] + a.box[size] / 2 - (b.box[at] + b.box[size] / 2))
  const first = order[0].box
  const last = order[order.length - 1].box
  const gap = (last[at] + last[size] - first[at] - order.reduce((sum, one) => sum + one.box[size], 0)) / (order.length - 1)
  let next = first[at]
  for (const one of order) {
    const by = fix(next - one.box[at])
    move(one.kind, one.thing, way === "down" ? 0 : by, way === "down" ? by : 0)
    next += one.box[size] + gap
  }
}

// ---- Copying and naming ----

// "Tables", then "Tables 2": a name no other section on the chart has.
export function freeName(doc, base) {
  const names = new Set(doc.sections.map((one) => one.name))
  const stem = base.replace(/ \d+$/, "")
  if (!names.has(base)) return base
  for (let n = 2; ; n++) if (!names.has(`${stem} ${n}`)) return `${stem} ${n}`
}

// The first table name no table on the chart has: "T7" after "T6".
export function nextTable(doc) {
  const numbers = doc.sections.flatMap((one) => (one.tables || []).map((table) => table.label.match(/^T(\d+)$/)?.[1])).filter(Boolean).map(Number)
  return `T${Math.max(0, ...numbers) + 1}`
}

// A copy of a thing, with keys of its own, nothing sold or priced, and
// tables named on from the chart's last.
export function copy(doc, kind, thing) {
  const twin = JSON.parse(JSON.stringify(thing))
  twin.key = newKey()
  if (kind === "label") return twin
  Object.assign(twin, { name: freeName(doc, thing.name), locked: false, priced: false, position: 0 })
  for (const one of twin.seats || []) Object.assign(one, { key: newKey(), sold: false })
  if (twin.kind === "tables") {
    const first = nextTable(doc)
    const order = [...twin.tables].sort((a, b) => byName(a.label, b.label))
    const renamed = new Map(order.map((table, i) => [table.label, nameAt(first, i)]))
    for (const table of twin.tables) Object.assign(table, { key: newKey(), label: renamed.get(table.label) })
    for (const one of twin.seats) one.row = renamed.get(one.row) || one.row
    if (twin.arrangement?.profile) twin.arrangement = { ...twin.arrangement, profile: { ...twin.arrangement.profile, first, name: twin.name } }
  }
  return twin
}

// ---- Frames and the grid ----

// The frame a thing is drawn selected in: for a section or a label its own
// (turned with it, `rotation`); for a table, around its top and chairs; for
// a seat, around the seat.
export function frame(kind, thing, owner = null) {
  if (kind === "seat") return { x: thing.x - 14, y: thing.y - 14, width: 28, height: 28, rotation: 0 }
  if (kind === "table") {
    const reach = Math.hypot(thing.width, thing.height) / 2
    const boxes = [{ x: thing.x - reach, y: thing.y - reach, width: 2 * reach, height: 2 * reach }, ...tableSeats(owner, thing).map((one) => ({ x: one.x - 13, y: one.y - 13, width: 26, height: 26 }))]
    return { ...union(boxes), rotation: 0 }
  }
  return { x: thing.x, y: thing.y, width: thing.width, height: thing.height, rotation: thing.rotation || 0 }
}

// The room a thing takes on the chart, turned or not.
export function box(kind, thing, owner = null) {
  const own = frame(kind, thing, owner)
  return turnedBox(own, own.rotation)
}

// The middle a thing turns about.
export function middle(kind, thing) {
  if (kind === "table" || kind === "seat") return { x: thing.x, y: thing.y }
  return { x: thing.x + thing.width / 2, y: thing.y + thing.height / 2 }
}

// The point of a thing that lands on the grid: its first seat, its first
// table, or its corner, so that blocks line up seat for seat.
export function anchor(kind, thing) {
  if (kind === "table" || kind === "seat") return { x: thing.x, y: thing.y }
  if (kind === "section" && thing.kind === "tables" && thing.tables?.length) return { x: thing.tables[0].x, y: thing.tables[0].y }
  if (kind === "section" && thing.kind === "rows" && thing.seats?.length) return { x: thing.seats[0].x, y: thing.seats[0].y }
  if (kind === "section" && thing.kind === "standing" && !thing.rotation) return { x: thing.x, y: thing.y + CAPTION }
  return { x: thing.x, y: thing.y }
}
