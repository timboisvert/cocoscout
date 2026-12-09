import { Controller } from "@hotwired/stimulus"

// The door on show night (DoorController). Two ways in: the list (everyone
// with a ticket, filtered as you type, one box per party that checks the
// whole party in) and the camera, which scans QR tickets. Keeps the counts
// fresh by polling (there's no ActionCable). Every result shows as a big
// colored banner with a sound and a buzz, so the person at the door never
// has to read small print. The QR library loads only when scanning starts.
// In the iOS app the app's own camera scans instead (bridge/door_scanner):
// codes come back here as door-scanner:code, and every banner goes to the
// app as door:result to show over the camera.
export default class extends Controller {
    static targets = ["video", "viewport", "startButton", "stopButton", "banner", "checkedIn", "sold", "comped", "available", "tierLeft", "deliveries",
                      "modeButton", "listPanel", "scanPanel", "filterInput", "filterChip", "deliverChip", "results", "party", "nobody",
                      "sellPanel", "passHolders", "partySheet", "soundSwitch", "here", "codeInput", "lastScans", "lastScansBox"]
    static values = { checkInUrl: String, statsUrl: String, listUrl: String, undoUrl: String, deliveriesUrl: String, listingId: Number,
                      passesUrl: String, inApp: Boolean, ahead: Boolean }

    static BANNER_CLASSES = {
        admitted: "bg-green-600 text-white",
        already: "bg-amber-300 text-gray-900",
        error: "bg-red-600 text-white"
    }
    static ACTIVE = ["ring-2", "ring-pink-500", "!bg-pink-50", "!text-pink-700"]
    static SOUND_KEY = "cocoscout:door-sound"
    // A handheld scanner types a ticket's code like a keyboard, far faster
    // than a person: every key within this many milliseconds of the last.
    static SCANNER_GAP = 100
    static LAST_SCANS = 8
    static SCAN_DOTS = { admitted: "bg-green-500", already: "bg-amber-400", error: "bg-red-500" }

    connect() {
        this.recentCodes = new Map()
        this.filterState = "all"
        // The app's scanner is full screen, so it opens on a tap, never by
        // itself as the page loads.
        // Before the door opens there's nothing to scan: box office opens on
        // Sell, everyone else on the list.
        const first = this.aheadValue ? (this.hasSellPanelTarget ? "sell" : "list") : this.rememberedMode()
        this.applyMode(first, { start: !this.inAppValue })
        this.applyFilter()
        if (this.hasSoundSwitchTarget) this.soundSwitchTarget.checked = this.soundOn
        this.pollTimer = setInterval(() => this.refreshStats(), 5000)
        this.listTimer = setInterval(() => this.refreshList(), 30000)
        // The page keeps listening for a handheld scanner while it is open.
        this.typed = ""
        this.typedAt = 0
        this.scannerKey = this.scannerKey.bind(this)
        document.addEventListener("keydown", this.scannerKey)
    }

    disconnect() {
        clearInterval(this.pollTimer)
        clearInterval(this.listTimer)
        clearTimeout(this.filterTimer)
        clearTimeout(this.bannerTimer)
        document.removeEventListener("keydown", this.scannerKey)
        this.stopScanning()
    }

    // A handheld scanner's read: a burst of keys, then Enter. Heard on List
    // and Scan with nothing being typed into (a person typing is far
    // slower, so stray keys are never taken for a ticket); in a field, the
    // field has the keys. Never before the door opens, never while selling.
    scannerKey(event) {
        if (this.aheadValue || this.mode === "sell") return
        if (event.metaKey || event.ctrlKey || event.altKey) return
        if (event.target.closest?.("input, textarea, select, [contenteditable]")) return
        const now = Date.now()
        if (event.key === "Enter") {
            const code = this.typed
            this.typed = ""
            if (code.length >= 4) {
                event.preventDefault()
                this.scanned(code)
            }
            return
        }
        if (event.key.length !== 1) return
        if (now - this.typedAt > this.constructor.SCANNER_GAP) this.typed = ""
        this.typed += event.key
        this.typedAt = now
    }

    // A code typed by hand, or read by a scanner with the field in focus.
    typedCode(event) {
        event.preventDefault()
        const code = this.codeInputTarget.value.trim()
        this.codeInputTarget.value = ""
        if (code) this.scanned(code)
    }

    // List, Scan or Sell: one lit at a time, each showing its own panel.
    // List or Scan sticks on this phone (Sell doesn't: after a sale the page
    // comes back to the list). Scan starts the camera at once; leaving it
    // stops it.
    setMode(event) {
        this.applyMode(event.currentTarget.dataset.mode)
        // Apple's Tap to Pay on iPhone review (5.2): at checkout its button is
        // in view without scrolling, so choosing Sell brings the tickets and
        // the ways to pay to the top of the screen.
        if (this.mode === "sell" && this.hasSellPanelTarget) {
            this.sellPanelTarget.scrollIntoView({ behavior: "smooth", block: "start" })
        }
    }

    applyMode(mode, { start = true } = {}) {
        const sellable = this.hasSellPanelTarget
        this.mode = mode === "scan" && !this.aheadValue ? "scan" : (mode === "sell" && sellable ? "sell" : "list")
        this.modeButtonTargets.forEach((button) => {
            const on = button.dataset.mode === this.mode
            button.setAttribute("aria-pressed", on)
            this.constructor.ACTIVE.forEach((c) => button.classList.toggle(c, on))
        })
        this.listPanelTarget.classList.toggle("hidden", this.mode !== "list")
        this.scanPanelTarget.classList.toggle("hidden", this.mode !== "scan")
        if (sellable) this.sellPanelTarget.classList.toggle("hidden", this.mode !== "sell")
        if (this.mode !== "sell" && !this.aheadValue) {
            try { window.localStorage.setItem(this.modeKey(), this.mode) } catch (_e) { /* fine without */ }
        }
        if (this.mode !== "scan") this.stopScanning()
        else if (start) this.startScanning()
    }

    rememberedMode() {
        try { return window.localStorage.getItem(this.modeKey()) || "list" } catch (_e) { return "list" }
    }

    modeKey() {
        return `cocoscout:door-mode:${this.listingIdValue}`
    }

    async startScanning() {
        // The app's own camera, when there is one.
        if (this.dispatch("scan", { cancelable: true }).defaultPrevented) {
            this.nativeScanning = true
            return
        }
        try {
            const { default: QrScanner } = await import("qr-scanner")
            this.viewportTarget.classList.remove("hidden")
            this.scanner ||= new QrScanner(this.videoTarget, (result) => this.scanned(result.data), {
                returnDetailedScanResult: true,
                highlightScanRegion: true,
                preferredCamera: "environment"
            })
            await this.scanner.start()
            this.startButtonTarget.classList.add("hidden")
            this.stopButtonTarget.classList.remove("hidden")
        } catch (error) {
            this.viewportTarget.classList.add("hidden")
            this.showBanner("error", "The camera didn't start. Allow camera access for this page, or use the list instead.")
        }
    }

    stopScanning() {
        if (this.scanner) this.scanner.stop()
        if (this.hasViewportTarget) this.viewportTarget.classList.add("hidden")
        if (this.hasStopButtonTarget) this.stopButtonTarget.classList.add("hidden")
        if (this.hasStartButtonTarget) this.startButtonTarget.classList.remove("hidden")
    }

    // The camera reports the same code many times a second; act once, and
    // not again for that code for a few seconds.
    scanned(code) {
        const now = Date.now()
        if (this.busy || (this.recentCodes.get(code) || 0) > now - 4000) return
        this.recentCodes.set(code, now)
        this.checkIn(code)
    }

    async checkIn(code) {
        this.busy = true
        try {
            const data = await this.post(this.checkInUrlValue, { code })
            this.showResult(data)
            this.rememberScan(data)
            this.refreshList()
        } catch {
            this.showBanner("error", "Couldn't reach CocoScout. Check the connection and scan again.")
        } finally {
            this.busy = false
        }
    }

    // The box next to a party: everyone on the order, in.
    async checkInOrder(event) {
        const button = event.currentTarget
        button.disabled = true
        try {
            const data = await this.post(button.dataset.url, {})
            this.showResult(data)
            this.refreshList()
        } catch {
            button.disabled = false
            this.showBanner("error", "Couldn't reach CocoScout. Try again.")
        }
    }

    // A pre-bought bottle delivered to the table.
    async fulfill(event) {
        const button = event.currentTarget
        button.disabled = true
        try {
            const data = await this.post(button.dataset.url, {})
            this.showBanner("admitted", data.message)
            this.refreshList()
            this.refreshDeliveries()
        } catch {
            button.disabled = false
            this.showBanner("error", "Couldn't reach CocoScout. Try again.")
        }
    }

    // The "To deliver" line, fresh from the server.
    async refreshDeliveries() {
        if (this.aheadValue) return
        if (!this.hasDeliveriesTarget || !this.deliveriesUrlValue) return
        try {
            const response = await fetch(this.deliveriesUrlValue, { headers: { Accept: "text/html" }, credentials: "same-origin" })
            if (!response.ok) return
            const html = await response.text()
            // Empty means nothing to deliver; development wraps every partial
            // in file-name comments, which don't count.
            const empty = html.replace(/<!--[\s\S]*?-->/g, "").trim() === ""
            this.deliveriesTarget.innerHTML = html
            this.deliveriesTarget.classList.toggle("hidden", empty)
            if (this.hasDeliverChipTarget) this.deliverChipTarget.classList.toggle("hidden", empty)
        } catch { /* the next refresh tries again */ }
    }

    // The banner's Uncheck: the ticket just checked in, or every ticket an
    // All tap took (their ids joined by commas).
    undo(event) {
        this.undoTicket(event.currentTarget.dataset.ticketId)
    }

    async undoTicket(ticketIds) {
        try {
            const data = await this.post(this.undoUrlValue, { ticket_id: ticketIds })
            this.showBanner(data.ok ? "already" : "error", [data.message, data.party].filter(Boolean))
            if (data.counts) this.updateCounts(data.counts)
            this.refreshList()
            this.refreshParty()
        } catch {
            this.showBanner("error", "Couldn't reach CocoScout. Try again.")
        }
    }

    // A party's sheet (door/_party_sheet), from a tap on its name or its
    // green check: every ticket in or out, to check in or uncheck.
    async openParty(event) {
        this.partyUrl = event.currentTarget.dataset.url
        const sheet = document.getElementById("door-party")
        if (!sheet || !this.hasPartySheetTarget) return
        this.partySheetTarget.innerHTML = ""
        sheet.classList.remove("hidden")
        if (!(await this.refreshParty())) {
            this.partySheetTarget.textContent = "Couldn't reach CocoScout. Close this and try again."
        }
    }

    // The open sheet, fresh from the server; false when it couldn't be read.
    async refreshParty() {
        const sheet = document.getElementById("door-party")
        if (!this.partyUrl || !sheet || sheet.classList.contains("hidden") || !this.hasPartySheetTarget) return true
        try {
            const response = await fetch(this.partyUrl, { headers: { Accept: "text/html" }, credentials: "same-origin" })
            if (!response.ok) return false
            this.partySheetTarget.innerHTML = await response.text()
            const title = this.partySheetTarget.querySelector("[data-door-party-title]")?.dataset.doorPartyTitle
            const heading = document.getElementById("door-party-title")
            if (title && heading) heading.textContent = title
            return true
        } catch {
            return false
        }
    }

    // A tap in the sheet: one ticket in or unchecked, or everyone at once.
    // The sheet stays open on the party as it now stands.
    async partyChange(event) {
        const button = event.currentTarget
        button.disabled = true
        try {
            const data = await this.post(button.dataset.url, {})
            if ("ok" in data) {
                this.showBanner(data.ok ? "already" : "error", [data.message, data.party].filter(Boolean))
                if (data.counts) this.updateCounts(data.counts)
            } else {
                this.showResult(data)
            }
            this.refreshList()
            await this.refreshParty()
        } catch {
            button.disabled = false
            this.showBanner("error", "Couldn't reach CocoScout. Try again.")
        }
    }

    // "Last scans": the newest first, for whoever looks up from the scanner.
    rememberScan(data) {
        if (!this.hasLastScansTarget) return
        const tone = data.kind === "admitted" ? "admitted" : data.kind === "already" ? "already" : "error"
        const row = document.createElement("li")
        row.className = "flex items-center gap-2.5 py-2"
        const dot = document.createElement("span")
        dot.className = `inline-block w-2.5 h-2.5 rounded-full shrink-0 ${this.constructor.SCAN_DOTS[tone]}`
        const words = document.createElement("span")
        words.className = "min-w-0 flex-1 truncate text-sm text-gray-900"
        words.textContent = [data.holder, data.seat, data.message].filter(Boolean).join(" · ")
        const time = document.createElement("span")
        time.className = "text-xs tabular-nums text-gray-500"
        time.textContent = new Date().toLocaleTimeString([], { hour: "numeric", minute: "2-digit" })
        row.append(dot, words, time)
        this.lastScansTarget.prepend(row)
        while (this.lastScansTarget.children.length > this.constructor.LAST_SCANS) this.lastScansTarget.lastElementChild.remove()
        this.lastScansBoxTarget.classList.remove("hidden")
    }

    showResult(data) {
        const tone = data.kind === "admitted" ? "admitted" : data.kind === "already" ? "already" : "error"
        const lines = [data.message]
        if (data.holder) lines.unshift(data.holder)
        if (data.seat) lines.splice(1, 0, data.seat)
        if (data.access) lines.push("Access: " + data.access)
        if (data.party) lines.push(data.party)
        this.showBanner(tone, lines, data.kind === "admitted" ? data.ticket_id : null, data.items || [])
        if (data.counts) this.updateCounts(data.counts)
    }

    // items: what they pre-bought (a bottle), each with a Delivered tap. A
    // banner with something still to deliver stays until the next scan.
    // quiet: the same banner redrawn, with no sound.
    showBanner(tone, lines, undoTicketId = null, items = [], { quiet = false } = {}) {
        this.lastBanner = { tone, lines, undoTicketId, items }
        // sound: false only when the Sound switch is off, so the app's
        // scanner buzzes without the beep (app builds after 1.4.1 read it).
        const detail = { tone, lines: [].concat(lines), undo_ticket_id: undoTicketId ? String(undoTicketId) : null, items, quiet }
        if (!this.soundOn) detail.sound = false
        this.dispatch("result", { detail })
        const banner = this.bannerTarget
        banner.className = `mt-4 rounded-xl px-4 py-4 text-center ${this.constructor.BANNER_CLASSES[tone]}`
        banner.replaceChildren()
        ;[].concat(lines).forEach((line, index) => {
            const el = document.createElement("div")
            // Large enough to read from a counter with a scanner in hand.
            el.className = index === 0 ? "text-xl sm:text-3xl font-bold" : "text-sm sm:text-base font-medium mt-1"
            el.textContent = line
            banner.appendChild(el)
        })
        if (undoTicketId) {
            const undo = document.createElement("button")
            undo.type = "button"
            undo.className = "mt-2 text-sm font-medium underline underline-offset-2"
            undo.textContent = "Uncheck"
            undo.dataset.ticketId = undoTicketId
            undo.dataset.action = "click->door#undo"
            banner.appendChild(undo)
        }
        items.forEach((item) => {
            const row = document.createElement("div")
            row.className = "mt-3 flex items-center justify-between gap-3 rounded-lg bg-white/90 px-3 py-2 text-left text-gray-900"
            const label = document.createElement("div")
            label.className = "text-base font-semibold"
            label.textContent = item.fulfilled ? `${item.label} · delivered` : item.label
            row.appendChild(label)
            if (!item.fulfilled) {
                const button = document.createElement("button")
                button.type = "button"
                button.className = "rounded-lg bg-pink-500 px-3 py-1.5 text-sm font-semibold text-white"
                button.textContent = "Delivered"
                button.dataset.url = item.fulfill_url
                button.dataset.action = "click->door#fulfillFromBanner"
                row.appendChild(button)
            }
            banner.appendChild(row)
        })
        // The app's scanner makes its own sound and buzz.
        if (!quiet && !this.nativeScanning) this.feedback(tone)
        clearTimeout(this.bannerTimer)
        const waiting = items.some((item) => !item.fulfilled)
        if (!waiting) this.bannerTimer = setTimeout(() => banner.classList.add("hidden"), 8000)
    }

    // Deliver a pre-bought product straight from the banner.
    async fulfillFromBanner(event) {
        const button = event.currentTarget
        button.disabled = true
        try {
            const data = await this.post(button.dataset.url, {})
            const row = button.parentElement
            row.firstChild.textContent = `${row.firstChild.textContent} · delivered`
            button.remove()
            if (!this.bannerTarget.querySelector("[data-action='click->door#fulfillFromBanner']")) {
                this.bannerTimer = setTimeout(() => this.bannerTarget.classList.add("hidden"), 8000)
            }
            if (data.counts) this.updateCounts(data.counts)
            this.refreshList()
            this.refreshDeliveries()
        } catch {
            button.disabled = false
        }
    }

    // From the app's scanner (bridge/door_scanner): a code, an Undo or a
    // Delivered tap on its result, and the scanner closing.
    nativeCode({ detail: { value } }) {
        this.scanned(value)
    }

    nativeUndo({ detail: { value } }) {
        this.undoTicket(value)
    }

    async nativeFulfill({ detail: { value } }) {
        try {
            const data = await this.post(value, {})
            const shown = this.lastBanner
            if (shown) {
                const items = shown.items.map((item) => (item.fulfill_url === value ? { ...item, fulfilled: true } : item))
                this.showBanner(shown.tone, shown.lines, shown.undoTicketId, items, { quiet: true })
            }
            if (data.counts) this.updateCounts(data.counts)
            this.refreshList()
            this.refreshDeliveries()
        } catch {
            this.showBanner("error", "Couldn't reach CocoScout. Try again.")
        }
    }

    nativeClosed() {
        this.nativeScanning = false
    }

    // The Sound switch in the Scan panel, for this phone (Tim, 2026-11-27).
    setSound(event) {
        try { window.localStorage.setItem(this.constructor.SOUND_KEY, event.currentTarget.checked ? "on" : "off") } catch { /* fine without */ }
    }

    get soundOn() {
        try { return window.localStorage.getItem(this.constructor.SOUND_KEY) !== "off" } catch { return true }
    }

    // A rising chirp for admitted, a low buzz for anything else, and a
    // vibration where the phone allows it. The Sound switch off leaves just
    // the vibration.
    feedback(tone) {
        if (navigator.vibrate) navigator.vibrate(tone === "admitted" ? 60 : [120, 80, 120])
        if (!this.soundOn) return
        try {
            // Safari mutes page sound on silent unless the page says it's
            // playback; the switch is how to quiet it (Safari 16.4 and later).
            if (navigator.audioSession) navigator.audioSession.type = "playback"
            this.audio ||= new (window.AudioContext || window.webkitAudioContext)()
            const osc = this.audio.createOscillator()
            const gain = this.audio.createGain()
            osc.connect(gain)
            gain.connect(this.audio.destination)
            osc.type = tone === "admitted" ? "sine" : "square"
            osc.frequency.value = tone === "admitted" ? 880 : 220
            gain.gain.value = 0.15
            osc.start()
            osc.stop(this.audio.currentTime + (tone === "admitted" ? 0.15 : 0.4))
        } catch { /* no sound is fine */ }
    }

    // The list filters as you type, on the rows already on the page. Pass
    // holders aren't on it, so their matches come from the server.
    filter() {
        clearTimeout(this.filterTimer)
        this.filterTimer = setTimeout(() => {
            this.applyFilter()
            this.findPassHolders()
        }, 120)
    }

    async findPassHolders() {
        if (!this.passesUrlValue || !this.hasPassHoldersTarget) return
        const query = this.filterInputTarget.value.trim()
        this.passQuery = query
        if (query.length < 2) {
            this.passHoldersTarget.innerHTML = ""
            return
        }
        try {
            const url = new URL(this.passesUrlValue, window.location.origin)
            url.searchParams.set("q", query)
            const response = await fetch(url, { headers: { Accept: "text/html" }, credentials: "same-origin" })
            if (!response.ok || this.passQuery !== query) return
            this.passHoldersTarget.innerHTML = await response.text()
        } catch { /* the next keystroke tries again */ }
    }

    chip(event) {
        this.filterState = event.currentTarget.dataset.filter
        this.applyFilter()
    }

    applyFilter() {
        const words = this.hasFilterInputTarget ? this.filterInputTarget.value.trim().toLowerCase() : ""
        this.filterChipTargets.forEach((chip) => {
            const on = chip.dataset.filter === this.filterState
            chip.setAttribute("aria-pressed", on)
            this.constructor.ACTIVE.forEach((c) => chip.classList.toggle(c, on))
        })
        let shown = 0
        this.partyTargets.forEach((row) => {
            const state = row.dataset.state
            const byState = this.filterState === "all" ||
                (this.filterState === "out" && state !== "in") ||
                (this.filterState === "in" && state !== "out") ||
                (this.filterState === "deliver" && row.dataset.deliver === "1")
            const byWords = words === "" || row.dataset.search.includes(words)
            const show = byState && byWords
            row.classList.toggle("hidden", !show)
            if (show) shown += 1
        })
        if (this.hasNobodyTarget) this.nobodyTarget.classList.toggle("hidden", shown > 0 || this.partyTargets.length === 0)
    }

    // The whole list again, from the server, with the filter kept.
    async refreshList() {
        if (!this.listUrlValue || document.hidden) return
        try {
            const response = await fetch(this.listUrlValue, { headers: { Accept: "text/html" }, credentials: "same-origin" })
            if (!response.ok) return
            this.resultsTarget.innerHTML = await response.text()
            this.applyFilter()
        } catch { /* the next refresh tries again */ }
    }

    async refreshStats() {
        if (document.hidden) return
        try {
            const response = await fetch(this.statsUrlValue, { headers: { Accept: "application/json" }, credentials: "same-origin" })
            if (response.ok) this.updateCounts(await response.json())
        } catch { /* keep the last numbers */ }
        this.refreshDeliveries()
    }

    updateCounts(counts) {
        this.checkedInTarget.textContent = counts.checked_in
        this.soldTarget.textContent = counts.sold
        this.compedTarget.textContent = counts.comped
        this.availableTarget.textContent = counts.available ?? "∞"
        // "141 of 196 here", on Scan.
        if (this.hasHereTarget) this.hereTarget.textContent = `${counts.checked_in} of ${counts.sold + counts.comped} here`
        // Each ticket type's seats left, under its name in Sell.
        this.tierLeftTargets.forEach(el => {
            const left = counts.left?.[el.dataset.tierId]
            if (left === undefined || left === null) return
            el.textContent = left === 0 ? "Sold out" : `${left} left`
            el.classList.toggle("text-red-700", left === 0)
            el.classList.toggle("font-medium", left === 0)
        })
    }

    async post(url, body) {
        const token = document.querySelector('meta[name="csrf-token"]')?.content
        const response = await fetch(url, {
            method: "POST",
            headers: { "Content-Type": "application/json", Accept: "application/json", "X-CSRF-Token": token },
            credentials: "same-origin",
            body: JSON.stringify(body)
        })
        if (!response.ok && response.status !== 403) throw new Error(`HTTP ${response.status}`)
        return response.json()
    }
}
