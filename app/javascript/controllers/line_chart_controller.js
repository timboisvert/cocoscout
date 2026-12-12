import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
    static targets = ["canvas"]
    static values = {
        data: Object,
        color: { type: String, default: "#ec4899" },
        label: { type: String, default: "Count" },
        // The label for exactly one ("ticket" beside "tickets"); the label itself when not given.
        singular: { type: String, default: "" },
        // How a value reads: "money" ($25.00) or "percent" (70%); a count with its label when not given.
        format: { type: String, default: "" },
        // "month": one point per month, labeled "Dec 2026"; a day ("Jan 15") when not given.
        unit: { type: String, default: "" },
        // A date key: the line from it on is dashed, as a projection rather than what happened.
        projectedFrom: { type: String, default: "" }
    }

    async connect() {
        this.chart = null
        // Dynamically import Chart.js only when this controller is used
        const { Chart } = await import("chart.js")
        this.Chart = Chart
        this.draw()
    }

    disconnect() {
        if (this.chart) {
            this.chart.destroy()
        }
    }

    draw() {
        const canvas = this.canvasTarget
        const data = this.dataValue
        const entries = Object.entries(data).sort((a, b) => a[0].localeCompare(b[0]))

        if (entries.length === 0) {
            return
        }

        const labels = entries.map(([date]) => this.formatLabel(date))
        const values = entries.map(([, value]) => value)
        const projected = this.projectedFromValue ? entries.findIndex(([date]) => date >= this.projectedFromValue) : -1

        // Destroy existing chart if it exists
        if (this.chart) {
            this.chart.destroy()
        }

        const ctx = canvas.getContext("2d")

        this.chart = new this.Chart(ctx, {
            type: "line",
            data: {
                labels: labels,
                datasets: [{
                    label: this.labelValue,
                    data: values,
                    borderColor: this.colorValue,
                    backgroundColor: this.colorValue + "20",
                    borderWidth: 2,
                    fill: true,
                    tension: 0.3,
                    // A single day has no line to draw, so it shows as a point.
                    pointRadius: values.length === 1 ? 4 : 0,
                    pointBackgroundColor: this.colorValue,
                    pointHoverRadius: 6,
                    pointHoverBackgroundColor: this.colorValue,
                    pointHoverBorderColor: "#fff",
                    pointHoverBorderWidth: 2,
                    segment: projected > 0 ? { borderDash: (ctx) => (ctx.p1DataIndex >= projected ? [6, 5] : undefined) } : undefined
                }]
            },
            options: {
                responsive: true,
                maintainAspectRatio: false,
                interaction: {
                    mode: "index",
                    intersect: false
                },
                plugins: {
                    legend: {
                        display: false
                    },
                    tooltip: {
                        backgroundColor: "rgba(0, 0, 0, 0.8)",
                        titleColor: "#fff",
                        bodyColor: "#fff",
                        padding: 12,
                        displayColors: false,
                        callbacks: {
                            title: (items) => {
                                if (items.length > 0) {
                                    const idx = items[0].dataIndex
                                    return this.unitValue === "month" ? this.monthTitle(entries[idx][0]) : entries[idx][0]
                                }
                                return ""
                            },
                            label: (context) => {
                                if (this.formatValue) return this.formatted(context.parsed.y, 2)
                                const one = context.parsed.y === 1 && this.singularValue
                                return `${context.parsed.y} ${(one ? this.singularValue : this.labelValue).toLowerCase()}`
                            }
                        }
                    }
                },
                scales: {
                    x: {
                        grid: {
                            display: false
                        },
                        ticks: {
                            maxRotation: 0,
                            autoSkip: true,
                            maxTicksLimit: 8,
                            color: "#9ca3af",
                            font: {
                                size: 11
                            }
                        }
                    },
                    y: {
                        beginAtZero: true,
                        grid: {
                            color: "#e5e7eb"
                        },
                        ticks: {
                            precision: 0,
                            callback: (value) => this.formatValue ? this.formatted(value, 0) : value,
                            color: "#9ca3af",
                            font: {
                                size: 11
                            }
                        }
                    }
                }
            }
        })
    }

    // A value in the chart's format; money shows cents in the tooltip only, and a minus before the dollar sign.
    formatted(value, cents) {
        if (this.formatValue === "money") {
            const amount = Math.abs(Number(value)).toLocaleString("en-US", { minimumFractionDigits: cents, maximumFractionDigits: cents })
            return `${Number(value) < 0 ? "-" : ""}$${amount}`
        }
        if (this.formatValue === "percent") return `${value}%`
        return value
    }

    formatLabel(dateStr) {
        const date = new Date(dateStr + "T00:00:00")
        if (this.unitValue === "month") return date.toLocaleDateString("en-US", { month: "short", year: "numeric" })
        // Format as "Jan 15" or similar
        return date.toLocaleDateString("en-US", { month: "short", day: "numeric" })
    }

    // "December 2026", for a month's tooltip.
    monthTitle(dateStr) {
        return new Date(dateStr + "T00:00:00").toLocaleDateString("en-US", { month: "long", year: "numeric" })
    }

    // Allow external updates to the data (once Chart.js has loaded, even if
    // the first data was empty and nothing was drawn).
    dataValueChanged() {
        if (this.Chart) {
            this.draw()
        }
    }
}
