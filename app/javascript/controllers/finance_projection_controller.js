import { Controller } from "@hotwired/stimulus"
import { project, monthKey, monthName, usd } from "controllers/lib/cocoscout_projection"

// Superadmin Finances' Projections tab: every input carries the last full
// month forward (controllers/lib/cocoscout_projection.js) and the tiles,
// the chart and the table follow at once. The starting numbers come from
// the page (CocoScoutProjection#to_config). Nothing is saved.
export default class extends Controller {
    static targets = ["field", "out", "profitTile", "rows", "chart"]
    static values = { config: Object }

    connect() {
        this.update()
    }

    reset() {
        const d = this.configValue.defaults
        const values = {
            mode: d.mode, window: d.window, percent: d.percent, share: d.share, members: d.members, tickets: d.tickets,
            pro: dollars(d.pro), fee: dollars(d.fee), every: d.every, server: dollars(d.server), fixed: dollars(d.fixed),
            horizon: d.horizon, chart: "profit"
        }
        this.fieldTargets.forEach((el) => {
            const value = values[el.dataset.field]
            if (value === undefined) return
            if (el.type === "radio") el.checked = el.value === String(value)
            else el.value = String(value)
        })
        this.update()
    }

    // Typing in the percentage chooses it.
    choosePercent() {
        const radio = this.fieldTargets.find((el) => el.type === "radio" && el.value === "percent")
        if (radio && !radio.checked) {
            radio.checked = true
            this.update()
        }
    }

    update() {
        const c = this.configValue
        const f = this.fields()
        const window = c.windows[f.window] || c.windows[String(c.defaults.window)]
        const growth = f.mode === "percent" ? { mode: "percent", percent: f.percent } : { mode: "lately", dollars: window.dollars_cents }
        const members = {
            perMonth: f.members, pro: f.pro, proShare: c.members.pro_share, tickets: f.tickets, fee: f.fee,
            processingIn: c.members.processing_in, processingOut: c.members.processing_out
        }
        const mine = project({ base: c.base, horizon: f.horizon, growth, share: f.share, members, every: f.every, server: f.server, fixed: f.fixed })
        const recent = project({
            base: c.base, horizon: f.horizon, growth: { mode: "lately", dollars: window.dollars_cents },
            share: c.defaults.share, fixed: c.defaults.fixed
        })
        const last = mine.rows[mine.rows.length - 1]
        const lastKey = monthKey(c.first_month, f.horizon)
        const asRecent = f.mode === "lately" && f.members === 0 && f.share === c.defaults.share && f.fixed === c.defaults.fixed

        this.write({
            lately: this.latelyText(window),
            percentNote: this.percentText(window),
            headline: this.headline(f, window),
            endEarnedLabel: `We'd earn in ${monthName(lastKey)}`,
            endEarned: usd(last.earned),
            endEarnedNote: asRecent ? "That's at our recent rate, with nothing added."
                : `At our recent rate alone, it's ${usd(recent.rows[recent.rows.length - 1].earned)}.`,
            endProfitLabel: `${last.profit < 0 ? "We'd lose" : "We'd make"} in ${monthName(lastKey)}`,
            endProfit: usd(Math.abs(last.profit)),
            endProfitNote: last.servers > 0 ? `That's after ${last.servers} more ${last.servers === 1 ? "server" : "servers"}.`
                : "That's with the servers we have today.",
            breakEven: mine.breakEven ? monthName(monthKey(c.first_month, mine.breakEven)) : `Not within ${f.horizon} months`,
            breakEvenNote: mine.need === null ? "Stripe would take everything we earn, so we never break even."
                : `We need to earn ${usd(mine.need)} per month to cover Stripe's share and building and running as they are today.`,
            ...this.backToZero(c, mine, f, lastKey, last)
        })
        this.profitTileTarget.classList.toggle("bg-amber-50", last.profit < 0)
        this.profitTileTarget.classList.toggle("bg-green-50", last.profit >= 0)
        this.rowsTarget.innerHTML = mine.rows.map((row, i) => this.row(row, i)).join("")
        this.drawChart(f.chart, mine.rows)
    }

    // --- reading the inputs ---

    fields() {
        const read = {}
        this.fieldTargets.forEach((el) => {
            if (el.type === "radio") { if (el.checked) read[el.dataset.field] = el.value } else read[el.dataset.field] = el.value
        })
        const number = (key, fallback) => {
            const n = parseFloat(read[key])
            return Number.isFinite(n) ? n : fallback
        }
        return {
            mode: read.mode === "percent" ? "percent" : "lately",
            window: String(read.window || this.configValue.defaults.window),
            percent: number("percent", 0),
            share: number("share", this.configValue.defaults.share),
            members: Math.max(number("members", 0), 0),
            tickets: Math.max(number("tickets", 0), 0),
            pro: Math.round(number("pro", 0) * 100),
            fee: Math.round(number("fee", 0) * 100),
            every: Math.max(Math.floor(number("every", 0)), 0),
            server: Math.round(number("server", 0) * 100),
            fixed: Math.round(number("fixed", 0) * 100),
            horizon: parseInt(read.horizon, 10) || this.configValue.defaults.horizon,
            chart: read.chart || "profit"
        }
    }

    // --- words ---

    // "From September to November 2026", or both years when they differ.
    span(window) {
        const from = monthName(window.from)
        const to = monthName(window.to)
        return `From ${from.split(" ")[1] === to.split(" ")[1] ? from.split(" ")[0] : from} to ${to}`
    }

    latelyText(window) {
        const change = window.dollars_cents
        if (change === 0) return `${this.span(window)}, what we earned stayed the same on average, so each month earns what the last one did.`
        const verb = change > 0 ? "grew" : "fell"
        return `${this.span(window)}, what we earned ${verb} by ${usd(Math.abs(change))} per month on average, and each month ahead ${change > 0 ? "adds" : "loses"} that much again.`
    }

    percentText(window) {
        if (window.percent === null || window.percent === undefined) {
            return `${this.span(window)}, a percentage can't be measured, since a month in it earned nothing.`
        }
        return `${this.span(window)}, what we earned grew ${Math.round(window.percent * 100)}% per month on average. From a start this small, a rate like that can't go on for long.`
    }

    headline(f, window) {
        const grow = f.mode === "percent" ? `Growing ${f.percent}% per month, compounded,` : `Growing as we have lately, ${usd(window.dollars_cents)} more per month,`
        const added = f.members > 0 ? `with ${f.members} new Pro ${f.members === 1 ? "member" : "members"} per month.` : "with no new Pro members."
        return `${grow} ${added}`
    }

    backToZero(c, mine, f, lastKey, last) {
        if (c.base.behind >= 0) {
            return { backToZero: "We're already ahead", backToZeroNote: `We've made ${usd(c.base.behind)} since we started.` }
        }
        if (mine.backToZero) {
            return {
                backToZero: monthName(monthKey(c.first_month, mine.backToZero)),
                backToZeroNote: `That's when the ${usd(-c.base.behind)} we've lost since we started is back.`
            }
        }
        return { backToZero: `Not within ${f.horizon} months`, backToZeroNote: `By ${monthName(lastKey)}, we'd still be ${usd(-last.total)} behind.` }
    }

    write(texts) {
        this.outTargets.forEach((el) => {
            const text = texts[el.dataset.out]
            if (text !== undefined) el.textContent = text
        })
    }

    // --- the table and the chart ---

    row(row, i) {
        const c = this.configValue
        const key = monthKey(c.first_month, row.t)
        const soFar = i === 0 && c.current ? `<div class="text-xs text-gray-500">${usd(c.current.earned)} so far</div>` : ""
        const servers = row.servers > 0 ? `<div class="text-xs text-gray-500">With ${row.servers} more ${row.servers === 1 ? "server" : "servers"}</div>` : ""
        const tone = (cents) => (cents < 0 ? "text-amber-700" : "text-gray-900")
        return `<tr>
            <td class="px-4 py-2 text-gray-900">${monthName(key)}</td>
            <td class="px-4 py-2 text-right tabular-nums text-gray-700">${usd(row.earned)}${soFar}</td>
            <td class="px-4 py-2 text-right tabular-nums text-gray-700">${usd(row.stripe)}</td>
            <td class="px-4 py-2 text-right tabular-nums text-gray-700">${usd(row.building)}${servers}</td>
            <td class="px-4 py-2 text-right tabular-nums font-medium ${tone(row.profit)}">${row.profit < 0 ? `lost ${usd(-row.profit)}` : usd(row.profit)}</td>
            <td class="px-4 py-2 text-right tabular-nums ${tone(row.total)}">${row.total < 0 ? `behind ${usd(-row.total)}` : usd(row.total)}</td>
        </tr>`
    }

    // What happened (Month by month), then the projection, one point per month.
    drawChart(choice, rows) {
        const c = this.configValue
        const pick = { earned: (r) => r.earned, total: (r) => r.total, profit: (r) => r.profit }[choice] || ((r) => r.profit)
        const data = {}
        let running = 0
        c.history.forEach((month) => {
            running += month.kept
            data[month.month] = { earned: month.earned, total: running, profit: month.kept }[choice] ?? month.kept
        })
        rows.forEach((row) => { data[monthKey(c.first_month, row.t)] = pick(row) })
        Object.keys(data).forEach((key) => { data[key] = data[key] / 100 })
        this.chartTarget.setAttribute("data-line-chart-label-value", { earned: "earned", total: "since we started" }[choice] || "profit")
        this.chartTarget.setAttribute("data-line-chart-data-value", JSON.stringify(data))
    }
}

function dollars(cents) {
    return (cents / 100).toFixed(2)
}
