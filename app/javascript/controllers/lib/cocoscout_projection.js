// The maths of superadmin Finances' Projections tab. The starting point and
// every default come from CocoScoutProjection (app/services/cocoscout_projection.rb),
// which reads them off the Month by month rows; this carries them forward a
// month at a time, from whatever the inputs say. Money is in cents.
//
//   base      { earned, stripe, fixed, behind }: the last full month as it
//             ended, and the total since we started through it
//   growth    { mode: "lately", dollars } adds `dollars` again each month (a
//             straight line); { mode: "percent", percent } earns `percent`
//             more each month than the month before (compounded)
//   share     Stripe's share of what we earn today, in percent, as it grows
//   members   new Pro members: `perMonth` join each month, each paying `pro`
//             per month (Stripe takes `proShare` of it, 0 to 1) and selling
//             `tickets` per month at our `fee`; buyers pay `processingIn`
//             per ticket in card processing, and Stripe charges us
//             `processingOut` for it
//   every     one more server for every `every` new Pro members, at `server`
//             per month each; `fixed` is building and running today
export function project({ base, horizon, growth, share = 0, members = {}, every = 0, server = 0, fixed = 0 }) {
    const rows = []
    let total = base.behind
    let breakEven = null
    let backToZero = null
    const part = Math.min(Math.max(share, 0), 100) / 100
    const m = { perMonth: 0, pro: 0, proShare: 0, tickets: 0, fee: 0, processingIn: 0, processingOut: 0, ...members }
    const memberEarns = m.pro + m.tickets * (m.fee + m.processingIn)
    const memberStripe = m.pro * m.proShare + m.tickets * m.processingOut

    for (let t = 1; t <= horizon; t++) {
        const grown = growth.mode === "percent"
            ? base.earned * Math.pow(1 + growth.percent / 100, t)
            : base.earned + growth.dollars * t
        const today = Math.max(grown, 0)
        const joined = Math.max(m.perMonth, 0) * t
        const earned = Math.round(today + joined * memberEarns)
        const stripe = Math.round(today * part + joined * memberStripe)
        const servers = every > 0 ? Math.floor(joined / every) : 0
        const building = Math.round(fixed + servers * server)
        const profit = earned - stripe - building
        total += profit
        if (breakEven === null && profit >= 0) breakEven = t
        if (backToZero === null && base.behind < 0 && total >= 0) backToZero = t
        rows.push({ t, earned, stripe, building, servers, members: joined, profit, total })
    }

    // What we must earn per month to cover Stripe's share and building and
    // running as they are today; null when Stripe would take it all.
    const need = part < 1 ? Math.round(fixed / (1 - part)) : null
    return { rows, breakEven, backToZero, need }
}

// "2026-12-01" and t months on: t = 1 is the first month itself.
export function monthKey(first, t) {
    const [year, month] = first.split("-").map(Number)
    const index = year * 12 + (month - 1) + (t - 1)
    return `${Math.floor(index / 12)}-${String((index % 12) + 1).padStart(2, "0")}-01`
}

const MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]

// "December 2026".
export function monthName(key) {
    const [year, month] = key.split("-").map(Number)
    return `${MONTHS[month - 1]} ${year}`
}

// "$1,085.50", and "-$7.82" below zero (callers mostly say "lost" instead).
export function usd(cents) {
    const amount = (Math.abs(Math.round(cents)) / 100).toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 })
    return `${cents < 0 ? "-" : ""}$${amount}`
}
