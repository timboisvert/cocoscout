// The Projections tab's maths (superadmin Finances): the last full month
// carried forward from what the inputs say. The figures are November 2026's
// as Month by month gave them: $797.61 earned, $544.95 to Stripe, $260.48
// building and running, $1,085.50 lost since we started.
import test from "node:test"
import assert from "node:assert/strict"
import { project, monthKey, monthName, usd } from "controllers/lib/cocoscout_projection"

const base = { earned: 79_761, stripe: 54_495, fixed: 26_048, behind: -108_550 }
const share = 68.32

test("as we have lately: the same dollars added each month, a straight line", () => {
  const { rows, breakEven, backToZero } = project({ base, horizon: 12, growth: { mode: "lately", dollars: 19_194 }, share, fixed: base.fixed })
  assert.equal(rows.length, 12)
  assert.deepEqual(rows.map((r) => r.earned).slice(0, 3), [ 98_955, 118_149, 137_343 ])
  assert.equal(rows[0].stripe, Math.round(98_955 * 0.6832))
  assert.equal(rows[0].building, 26_048)
  assert.equal(rows[0].profit, 98_955 - rows[0].stripe - 26_048)
  assert.equal(rows[11].earned, 79_761 + 19_194 * 12)
  assert.equal(breakEven, 1)
  // Behind $1,085.50 at the start; back by the sixth month (May 2027).
  assert.equal(backToZero, 6)
  assert.ok(rows[4].total < 0 && rows[5].total >= 0)
})

test("by a percentage: each month earns that much more than the one before", () => {
  const { rows } = project({ base, horizon: 3, growth: { mode: "percent", percent: 10 }, share, fixed: base.fixed })
  assert.deepEqual(rows.map((r) => r.earned), [ 87_737, 96_511, 106_162 ])
})

test("with no growth and today's costs, November's loss repeats", () => {
  const { rows, breakEven, backToZero, need } = project({ base, horizon: 12, growth: { mode: "lately", dollars: 0 }, share, fixed: base.fixed })
  assert.ok(rows.every((r) => r.profit < 0))
  assert.equal(breakEven, null)
  assert.equal(backToZero, null)
  // $260.48 against the 31.68% Stripe leaves us.
  assert.equal(need, Math.round(26_048 / (1 - 0.6832)))
})

test("new Pro members pay for Pro and sell tickets at our fee, and bring a server for every so many", () => {
  const members = { perMonth: 2, pro: 2_900, proShare: 0, tickets: 100, fee: 50, processingIn: 79, processingOut: 79 }
  const { rows } = project({ base, horizon: 12, growth: { mode: "lately", dollars: 0 }, share, members, every: 10, server: 1_854, fixed: base.fixed })
  // Month 5 has 10 new members and the first new server; month 10 has 20 and two.
  assert.deepEqual([ rows[3].members, rows[3].servers ], [ 8, 0 ])
  assert.deepEqual([ rows[4].members, rows[4].servers ], [ 10, 1 ])
  assert.deepEqual([ rows[9].members, rows[9].servers ], [ 20, 2 ])
  // Each earns $29 plus 100 tickets of 50¢ and 79¢ processing; Stripe takes the processing.
  assert.equal(rows[4].earned, 79_761 + 10 * (2_900 + 100 * 129))
  assert.equal(rows[4].stripe, Math.round(79_761 * 0.6832) + 10 * 100 * 79)
  assert.equal(rows[9].building, 26_048 + 2 * 1_854)
  // So each member leaves us $29 and $50 in fees per month, before servers.
  const without = project({ base, horizon: 12, growth: { mode: "lately", dollars: 0 }, share, fixed: base.fixed })
  assert.equal(rows[3].profit - without.rows[3].profit, 8 * (2_900 + 100 * 50))
})

test("Stripe's share of a Pro bill comes off what it brings in", () => {
  const members = { perMonth: 1, pro: 2_900, proShare: 0.03 }
  const { rows } = project({ base, horizon: 1, growth: { mode: "lately", dollars: 0 }, share, members, fixed: base.fixed })
  assert.equal(rows[0].stripe, Math.round(79_761 * 0.6832 + 87))
})

test("a server step of zero adds no servers, and earnings never fall below zero", () => {
  const { rows } = project({ base, horizon: 12, growth: { mode: "lately", dollars: -20_000 }, members: { perMonth: 5 }, share, every: 0, server: 1_854, fixed: base.fixed })
  assert.ok(rows.every((r) => r.servers === 0))
  assert.equal(rows[11].earned, 0)
})

test("ahead since we started: nothing to make back", () => {
  const { backToZero } = project({ base: { ...base, behind: 5_000 }, horizon: 12, growth: { mode: "lately", dollars: 19_194 }, share, fixed: base.fixed })
  assert.equal(backToZero, null)
})

test("months and money read as words", () => {
  assert.equal(monthKey("2026-12-01", 1), "2026-12-01")
  assert.equal(monthKey("2026-12-01", 2), "2027-01-01")
  assert.equal(monthKey("2026-12-01", 13), "2027-12-01")
  assert.equal(monthName("2027-05-01"), "May 2027")
  assert.equal(usd(108_550), "$1,085.50")
  assert.equal(usd(-782), "-$7.82")
  assert.equal(usd(0), "$0.00")
})
