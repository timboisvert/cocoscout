// Makes the things a chart is built from, out of the profile the Add modal
// fills in: a block of rows, a group of tables, a standing area, a stage or
// another label. Places come from the geometry modules, which lay out
// exactly as the charts drawn before the designer were laid out.
//
// A profile is plain values ({ kind: "rows", name, rows, perRow, ... });
// profileOf reads one back from a thing already on the chart, for Edit.

import { straightRows } from "seat_designer/geometry/rows"
import { tableGrid, seatSides, usualSides } from "seat_designer/geometry/tables"
import { nameAt, byName } from "seat_designer/geometry/names"
import { SIDES } from "seat_designer/geometry/numbers"

export const SQUARE = 30 // one square of the grid: the room one seat takes
export const CAPTION = 18 // the strip over a standing area that carries its name

export const DEFAULTS = {
  rows: { name: "Seats", rows: 5, perRow: 10, firstRow: "A", firstNumber: 1, bestOrder: "center" },
  tables: { name: "Tables", count: 6, seats: 4, shape: "round", sides: [...SIDES], perRow: 3, first: "T1", firstNumber: 1 },
  standing: { name: "Standing room", capacity: 30, wide: 9, deep: 3 },
  stage: { text: "Stage", wide: 12, deep: 3 },
  bar: { text: "Bar", wide: 7, deep: 1 },
  entrance: { text: "Entrance", wide: 5, deep: 1 }
}

export const LABEL_KINDS = ["stage", "bar", "entrance"]

export function newKey() {
  return crypto.randomUUID()
}

const whole = (value, low, high, otherwise) => {
  const number = parseInt(value, 10)
  return Number.isFinite(number) ? Math.min(Math.max(number, low), high) : otherwise
}

const rowName = (value, otherwise) => String(value ?? "").replace(/[^A-Za-z0-9]/g, "").toUpperCase().slice(0, 4) || otherwise

// A profile with every number in bounds.
export function tidy(profile) {
  const base = { ...DEFAULTS[profile.kind], ...profile }
  if (profile.kind === "rows") {
    return { ...base, name: clean(base.name, "Seats", 60), rows: whole(base.rows, 1, 60, 5), perRow: whole(base.perRow, 1, 80, 10),
      firstRow: rowName(base.firstRow, "A"), firstNumber: whole(base.firstNumber, 1, 9000, 1), bestOrder: base.bestOrder === "front" ? "front" : "center" }
  }
  if (profile.kind === "tables") {
    const shape = ["round", "square", "long"].includes(base.shape) ? base.shape : "round"
    return { ...base, name: clean(base.name, "Tables", 60), count: whole(base.count, 1, 60, 6), seats: whole(base.seats, 1, 20, 4), shape,
      sides: seatSides(shape, base.sides), perRow: whole(base.perRow, 1, 12, 3), first: rowName(base.first, "T1"), firstNumber: whole(base.firstNumber, 1, 9000, 1) }
  }
  if (profile.kind === "standing") {
    return { ...base, name: clean(base.name, "Standing room", 60), capacity: whole(base.capacity, 1, 20000, 30), wide: whole(base.wide, 2, 100, 9), deep: whole(base.deep, 1, 100, 3) }
  }
  return { ...base, text: clean(base.text, DEFAULTS[profile.kind].text, 30), wide: whole(base.wide, 1, 100, 6), deep: whole(base.deep, 1, 100, 1) }
}

function clean(words, otherwise, most) {
  return String(words ?? "").replace(/\s+/g, " ").trim().slice(0, most) || otherwise
}

// "50 seats in 5 rows", for under the modal's picture.
export function words(profile) {
  const p = tidy(profile)
  const count = (n, one, many) => `${n} ${n === 1 ? one : many}`
  if (p.kind === "rows") return `${count(p.rows * p.perRow, "seat", "seats")} in ${count(p.rows, "row", "rows")}`
  if (p.kind === "tables") return `${count(p.count * p.seats, "seat", "seats")} at ${count(p.count, "table", "tables")}`
  if (p.kind === "standing") return `Standing room for ${p.capacity}`
  return `${p.wide} by ${p.deep} squares`
}

// The thing a profile describes, with its top left corner at (x, y).
// `prior` is the thing it replaces (Edit): seats and tables in the same
// place in the order keep their keys, and so what is marked on them.
export function build(profile, { x = 0, y = 0, prior = null } = {}) {
  const p = tidy(profile)
  if (p.kind === "rows") return rows(p, x, y, prior)
  if (p.kind === "tables") return tables(p, x, y, prior)
  if (p.kind === "standing") return standing(p, x, y, prior)
  return label(p, x, y, prior)
}

// A section's seats by row, rows in name order, seats in number order.
export function seatRows(section) {
  const byRow = new Map()
  for (const seat of section.seats || []) (byRow.get(seat.row) || byRow.set(seat.row, []).get(seat.row)).push(seat)
  return [...byRow].sort(([a], [b]) => byName(a, b)).map(([row, seats]) => [row, seats.sort((a, b) => a.number - b.number)])
}

function seat(old, values) {
  return { key: old?.key || newKey(), kind: old?.kind || "standard", killed: old?.killed || false, note: old?.note || null, sold: old?.sold || false, hand: false, ...values }
}

function section(prior, values) {
  return { key: prior?.key || newKey(), position: prior?.position || 0, rotation: 0, locked: prior?.locked || false, priced: prior?.priced || false,
    standing_capacity: 0, best_order: "center", tables: [], seats: [], ...values }
}

function rows(p, x, y, prior) {
  const old = prior ? seatRows(prior) : []
  const layout = straightRows(Array(p.rows).fill(p.perRow), { bestOrder: p.bestOrder })
  return section(prior, {
    name: p.name, kind: "rows", x, y, width: layout.width, height: layout.height, best_order: p.bestOrder,
    arrangement: { rows: p.rows, per_row: p.perRow, first_row: p.firstRow, first_number: p.firstNumber },
    seats: layout.seats.map((place) => seat(old[place.row]?.[1][place.index], { row: nameAt(p.firstRow, place.row), number: p.firstNumber + place.index, x: x + place.dx, y: y + place.dy }))
  })
}

function tables(p, x, y, prior) {
  const old = prior ? seatRows(prior) : []
  const oldTables = prior ? [...(prior.tables || [])].sort((a, b) => byName(a.label, b.label)) : []
  const layout = tableGrid(Array(p.count).fill(p.seats), { shape: p.shape, sides: p.sides, perRow: p.perRow })
  return section(prior, {
    name: p.name, kind: "tables", x, y, width: layout.width, height: layout.height,
    table_shape: p.shape, table_sides: p.sides, tables_per_row: p.perRow,
    table_sale: prior?.table_sale || "seats", party_minimum: prior?.party_minimum ?? null, reopen_empty_seats: prior?.reopen_empty_seats || false,
    arrangement: { count: p.count, seats: p.seats, per_row: p.perRow, first: p.first, first_number: p.firstNumber },
    tables: layout.tops.map((top) => ({ key: oldTables[top.table]?.key || newKey(), label: nameAt(p.first, top.table), x: x + top.cx, y: y + top.cy,
      width: top.width, height: top.height, shape: p.shape, rotation: 0, sides: p.sides, hand: false })),
    seats: layout.seats.map((place) => seat(old[place.table]?.[1][place.index], { row: nameAt(p.first, place.table), number: p.firstNumber + place.index, x: x + place.dx, y: y + place.dy }))
  })
}

function standing(p, x, y, prior) {
  return section(prior, { name: p.name, kind: "standing", x, y, width: p.wide * SQUARE, height: p.deep * SQUARE + CAPTION, standing_capacity: p.capacity, arrangement: {} })
}

function label(p, x, y, prior) {
  return { key: prior?.key || newKey(), kind: p.kind, text: p.text, x, y, width: p.wide * SQUARE, height: p.deep * SQUARE, rotation: 0, shape: prior?.shape || null }
}

// The profile of a thing already on the chart, for Edit.
export function profileOf(kind, thing) {
  if (kind === "label") {
    return { kind: thing.kind, text: thing.text, wide: Math.max(Math.round(thing.width / SQUARE), 1), deep: Math.max(Math.round(thing.height / SQUARE), 1) }
  }
  if (thing.kind === "standing") {
    return { kind: "standing", name: thing.name, capacity: thing.standing_capacity, wide: Math.max(Math.round(thing.width / SQUARE), 2), deep: Math.max(Math.round((thing.height - CAPTION) / SQUARE), 1) }
  }
  const all = seatRows(thing)
  const most = Math.max(...all.map(([, seats]) => seats.length), 1)
  const firstNumber = Math.min(...(thing.seats || []).map((one) => one.number), 9000)
  if (thing.kind === "tables") {
    const shape = thing.table_shape || "round"
    return { kind: "tables", name: thing.name, count: Math.max(all.length, 1), seats: most, shape, sides: thing.table_sides?.length ? thing.table_sides : usualSides(shape),
      perRow: thing.tables_per_row || 4, first: all[0]?.[0] || "T1", firstNumber: all.length ? firstNumber : 1 }
  }
  return { kind: "rows", name: thing.name, rows: Math.max(all.length, 1), perRow: most, firstRow: all[0]?.[0] || "A", firstNumber: all.length ? firstNumber : 1, bestOrder: thing.best_order || "center" }
}

// ---- Moving, copying, naming ----

export function move(kind, thing, dx, dy) {
  thing.x += dx
  thing.y += dy
  if (kind === "label") return
  for (const one of thing.seats || []) { one.x += dx; one.y += dy }
  for (const one of thing.tables || []) { one.x += dx; one.y += dy }
}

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
  }
  return twin
}

// ---- Frames and the grid ----

// The box a thing is picked up by and drawn selected in.
export function frame(thing) {
  return { x: thing.x, y: thing.y, width: thing.width, height: thing.height }
}

// The point of a thing that lands on the grid: its first seat, its first
// table, or its corner, so that blocks line up seat for seat.
export function anchor(kind, thing) {
  if (kind === "section" && thing.kind === "tables" && thing.tables?.length) return { x: thing.tables[0].x, y: thing.tables[0].y }
  if (kind === "section" && thing.kind === "rows" && thing.seats?.length) return { x: thing.seats[0].x, y: thing.seats[0].y }
  if (kind === "section" && thing.kind === "standing") return { x: thing.x, y: thing.y + CAPTION }
  return { x: thing.x, y: thing.y }
}
