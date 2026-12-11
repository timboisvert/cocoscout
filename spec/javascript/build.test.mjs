// What the Add modal builds, and what Edit and Copy keep.
import test from "node:test"
import assert from "node:assert/strict"
import { build, profileOf, layoutOf, applyFacts, copy, freeName, nextTable, move, words, anchor } from "seat_designer/build"
import { Store } from "seat_designer/store"

const doc = () => ({ labels: [], sections: [] })

test("rows are built where Ruby would put them, named and numbered from the profile", () => {
  const section = build({ kind: "rows", name: "Orchestra", rows: 2, perRow: 3, firstRow: "c", firstNumber: 5 }, { x: 100, y: 200 })
  assert.equal(section.name, "Orchestra")
  assert.deepEqual(section.seats.map((seat) => `${seat.row} ${seat.number}`), ["C 5", "C 6", "C 7", "D 5", "D 6", "D 7"])
  // GUTTER 26 + an inner width of 120, centered: seats at 56, 86, 116 from the corner; HEAD 30 down.
  assert.deepEqual(section.seats.slice(0, 3).map((seat) => [seat.x, seat.y]), [[156, 230], [186, 230], [216, 230]])
  assert.deepEqual([section.width, section.height], [156, 78])
  assert.equal(words({ kind: "rows", rows: 2, perRow: 3 }), "6 seats in 2 rows")
})

test("tables carry a record for each top, with its seats named for it", () => {
  const section = build({ kind: "tables", count: 3, seats: 2, shape: "long", sides: ["bottom"], perRow: 2, first: "T4" })
  assert.deepEqual(section.tables.map((table) => table.label), ["T4", "T5", "T6"])
  assert.deepEqual([...new Set(section.seats.map((seat) => seat.row))], ["T4", "T5", "T6"])
  assert.ok(section.seats.every((seat) => seat.y > section.tables.find((table) => table.label === seat.row).y), "chairs only below")
  assert.deepEqual(section.table_sides, ["bottom"])
})

test("editing keeps the key and marks of each seat that stays, and reads its own profile back", () => {
  const first = build({ kind: "rows", name: "Orchestra", rows: 2, perRow: 3 }, { x: 60, y: 60 })
  first.seats[0].kind = "wheelchair"
  const profile = profileOf("section", first)
  assert.deepEqual({ rows: profile.rows, perRow: profile.perRow, firstRow: profile.firstRow, firstNumber: profile.firstNumber, shape: profile.shape }, { rows: 2, perRow: 3, firstRow: "A", firstNumber: 1, shape: "straight" })
  assert.equal(first.arrangement.free, undefined, "a plain block is one the chart's first page could lay out too")

  const wider = build({ ...profile, perRow: 4, firstRow: "B" }, { x: 60, y: 60, prior: first })
  assert.equal(wider.key, first.key)
  assert.equal(wider.seats[0].key, first.seats[0].key)
  assert.equal(wider.seats[0].kind, "wheelchair")
  assert.equal(wider.seats[0].row, "B")
  assert.equal(wider.seats.length, 8)
})

test("a copy has keys of its own, a name of its own, and tables named on from the last", () => {
  const chart = doc()
  const tables = build({ kind: "tables", count: 2, seats: 2 })
  chart.sections.push(tables)
  const twin = copy(chart, "section", tables)
  assert.equal(twin.name, "Tables 2")
  assert.notEqual(twin.key, tables.key)
  assert.deepEqual(twin.tables.map((table) => table.label), ["T3", "T4"])
  assert.deepEqual([...new Set(twin.seats.map((seat) => seat.row))], ["T3", "T4"])
  assert.equal(new Set([...tables.seats, ...twin.seats].map((seat) => seat.key)).size, 8)
  assert.equal(freeName(chart, "Seats"), "Seats")
  assert.equal(nextTable(chart), "T3")
})

test("moving a section takes its seats and tables along; the first table is what lands on the grid", () => {
  const tables = build({ kind: "tables", count: 1, seats: 4 }, { x: 0, y: 0 })
  const was = anchor("section", tables)
  move("section", tables, 15, 30)
  assert.deepEqual(anchor("section", tables), { x: was.x + 15, y: was.y + 30 })
  assert.deepEqual([tables.x, tables.y], [15, 30])
})

test("the store undoes and redoes a change, and forgets a selected thing that is gone", () => {
  const store = new Store(doc())
  const section = build({ kind: "standing" })
  store.change((chart) => chart.sections.push(section))
  store.select([`section:${section.key}`])
  assert.equal(store.selected.length, 1)
  store.undo()
  assert.equal(store.doc.sections.length, 0)
  assert.equal(store.selected.length, 0)
  store.redo()
  assert.equal(store.doc.sections[0].standing_capacity, 30)
  assert.equal(store.change(() => {}), false, "a change that changes nothing is no step")
})

test("new tables go to one party of two or more; how they sell is changed without moving a table", () => {
  const tables = build({ kind: "tables", count: 3, seats: 4 }, { x: 0, y: 0 })
  assert.deepEqual([tables.table_sale, tables.party_minimum, tables.reopen_empty_seats], ["party", 2, false])
  const places = JSON.stringify(tables.seats.map((seat) => [seat.x, seat.y]))

  // The same layout: a change to how they sell is a fact, not a layout.
  const whole = { ...profileOf("section", tables), sale: "table" }
  assert.equal(layoutOf(whole), layoutOf(profileOf("section", tables)))
  applyFacts("section", tables, whole)
  assert.deepEqual([tables.table_sale, tables.party_minimum, tables.reopen_empty_seats], ["table", null, false])
  assert.equal(profileOf("section", tables).sale, "table")

  // A party is never asked to be larger than the table.
  applyFacts("section", tables, { ...whole, sale: "party", hasMinimum: true, minimum: 9, reopen: true })
  assert.deepEqual([tables.table_sale, tables.party_minimum, tables.reopen_empty_seats], ["party", 4, true])
  applyFacts("section", tables, { ...whole, sale: "party", hasMinimum: false, minimum: 9 })
  assert.equal(tables.party_minimum, null)
  assert.equal(JSON.stringify(tables.seats.map((seat) => [seat.x, seat.y])), places)

  // A chart drawn before the designer: the section's own columns are read.
  const old = { ...tables, arrangement: {}, table_sale: "seats", party_minimum: null }
  assert.deepEqual([profileOf("section", old).sale, profileOf("section", old).hasMinimum], ["seats", false])
})

test("something put above or left of the chart stays put, and the whole chart moves over by whole squares to make the room", () => {
  const store = new Store(doc())
  const stage = build({ kind: "stage" }, { x: 300, y: 0 })
  const rows = build({ kind: "rows", rows: 2, perRow: 4 }, { x: 300, y: 120 })
  store.change((chart) => { chart.labels.push(stage); chart.sections.push(rows) })
  assert.equal(store.doc.origin, undefined)
  const gap = () => store.doc.sections[0].seats[0].y - store.doc.labels[0].y

  // The stage goes 100 up and 320 left: the chart moves over by whole squares, a square to spare, and the rows come along.
  const was = gap()
  store.change((chart) => move("label", chart.labels[0], -320, -100))
  assert.deepEqual(store.doc.origin, { x: 60, y: 150 })
  assert.deepEqual([store.doc.labels[0].x, store.doc.labels[0].y], [40, 50])
  assert.equal(store.doc.sections[0].x, 360)
  assert.equal(gap(), was + 100)
  assert.ok(store.doc.sections[0].seats.every((seat) => seat.hand === false))

  // Undo: the places and the count of how far it moved over go back together.
  store.undo()
  assert.deepEqual([store.doc.labels[0].x, store.doc.labels[0].y, store.doc.origin.x, store.doc.origin.y], [300, 0, 0, 0])
  store.redo()
  assert.deepEqual([store.doc.labels[0].x, store.doc.origin.x], [40, 60])

  // A drag that follows the pointer makes the room once, when it is let go.
  store.live((chart) => move("label", chart.labels[0], -60, 0))
  assert.equal(store.doc.labels[0].x, -20)
  store.live((chart) => move("label", chart.labels[0], -45, 0))
  assert.equal(store.doc.labels[0].x, -5)
  store.settle()
  assert.deepEqual([store.doc.labels[0].x, store.doc.origin.x], [55, 120])
  // What is sent to be saved has no place below zero, and no count.
  assert.deepEqual(Object.keys(store.content()), ["labels", "sections"])

  // The chart as the server has it carries the count on.
  store.replace({ labels: [], sections: [] })
  assert.deepEqual(store.doc.origin, { x: 120, y: 150 })
})
