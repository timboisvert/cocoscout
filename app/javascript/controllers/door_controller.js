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
//
// Working with no connection (savedValue; NativeAppVersion.door_saved_list?).
// The page keeps a copy of the date's guest list on the phone
// (DoorController#guest_list), refreshed every few seconds with what
// changed. When a request can't reach CocoScout, the page goes on from
// that copy: the list is drawn from it, a scan or a tap checks in or
// unchecks in it, comps are issued, cash taken, and products delivered in
// it, and the counts are its counts. Scan to pay makes its pay link and QR
// code on the phone (DoorPay), and the buyer pays on their own phone. Each such action gets its own id and the phone's
// time and joins a list to send, kept on the phone too, so closing the
// page loses nothing. A bar at the top says the page is working with no
// connection and how many actions are waiting. Every few seconds the page
// tries again; once it gets through it sends the list
// (DoorController#apply_actions, which applies each action once and keeps
// what did not add up for the date's page in Ticketing), takes a fresh
// guest list, and goes back to working live. Tap to Pay is taken away
// until the connection is back; using a pass says it needs one.
// While there is a connection nothing here changes how the page works.
export default class extends Controller {
    static targets = ["video", "viewport", "startButton", "stopButton", "banner", "checkedIn", "sold", "comped", "available", "tierLeft", "deliveries",
                      "modeButton", "listPanel", "scanPanel", "filterInput", "filterChip", "deliverChip", "results", "party", "nobody",
                      "sellPanel", "passHolders", "partySheet", "soundSwitch", "here", "codeInput", "lastScans", "lastScansBox",
                      "connectionModal", "connectionTitle", "connectionWords", "waitingWords", "needsConnection", "needsConnectionWords",
                      "tapWrap", "payModal", "payLines", "payTotal", "payQr", "payCode", "savedWords", "savedPartyTemplate", "savedItemTemplate", "savedSheetTemplate",
                      "savedTicketTemplate"]
    static values = { checkInUrl: String, statsUrl: String, listUrl: String, undoUrl: String, deliveriesUrl: String, listingId: Number,
                      passesUrl: String, inApp: Boolean, ahead: Boolean, saved: Boolean, guestListUrl: String, actionsUrl: String }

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
    // Working with no connection: where the phone keeps each date's guest
    // list and its list of actions to send, and this device's own id.
    static LIST_KEY = "cocoscout:door-list:"
    static QUEUE_KEY = "cocoscout:door-queue:"
    static PHONE_KEY = "cocoscout:door-phone"
    // How long a request waits before the page takes it there is no
    // connection, how often the page tries again and refreshes its copy,
    // and how many actions go in one request.
    static REQUEST_WAIT = 8000
    static SYNC_EVERY = 15000
    static SEND_AT_ONCE = 100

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
        if (this.savedValue) this.startSaved()
    }

    disconnect() {
        clearInterval(this.pollTimer)
        clearInterval(this.listTimer)
        clearTimeout(this.filterTimer)
        clearTimeout(this.bannerTimer)
        document.removeEventListener("keydown", this.scannerKey)
        this.stopScanning()
        if (this.savedValue) this.stopSaved()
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
    // List or Scan sticks on this device (Sell doesn't: after a sale the page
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
        if (this.offline) return this.savedScan(code)
        this.busy = true
        try {
            const data = await this.post(this.checkInUrlValue, { code })
            this.showResult(data)
            this.rememberScan(data)
            this.refreshList()
        } catch {
            if (this.lostConnection()) this.savedScan(code)
            else this.showBanner("error", "Couldn't reach CocoScout. Check the connection and scan again.")
        } finally {
            this.busy = false
        }
    }

    // The box next to a party: everyone on the order, in.
    async checkInOrder(event) {
        const button = event.currentTarget
        const { orderId, one } = button.dataset
        if (this.offline) return this.savedCheckInParty(orderId, one === "1")
        button.disabled = true
        try {
            const data = await this.post(button.dataset.url, {})
            this.showResult(data)
            this.refreshList()
        } catch {
            button.disabled = false
            if (orderId && this.lostConnection()) this.savedCheckInParty(orderId, one === "1")
            else this.showBanner("error", "Couldn't reach CocoScout. Try again.")
        }
    }

    // A pre-bought bottle delivered to the table.
    async fulfill(event) {
        const button = event.currentTarget
        const { itemId } = button.dataset
        if (this.offline) return this.savedDeliver(itemId)
        button.disabled = true
        try {
            const data = await this.post(button.dataset.url, {})
            this.showBanner("admitted", data.message)
            this.refreshList()
            this.refreshDeliveries()
        } catch {
            button.disabled = false
            if (itemId && this.lostConnection()) this.savedDeliver(itemId)
            else this.showBanner("error", "Couldn't reach CocoScout. Try again.")
        }
    }

    // The "To deliver" line, fresh from the server.
    async refreshDeliveries() {
        if (this.aheadValue || this.offline) return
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
        if (this.offline) return this.savedUndo(ticketIds)
        try {
            const data = await this.post(this.undoUrlValue, { ticket_id: ticketIds })
            this.showBanner(data.ok ? "already" : "error", [data.message, data.party].filter(Boolean))
            if (data.counts) this.updateCounts(data.counts)
            this.refreshList()
            this.refreshParty()
        } catch {
            if (this.lostConnection()) this.savedUndo(ticketIds)
            else this.showBanner("error", "Couldn't reach CocoScout. Try again.")
        }
    }

    // A party's sheet (door/_party_sheet), from a tap on its name or its
    // green check: every ticket in or out, to check in or uncheck.
    async openParty(event) {
        this.partyUrl = event.currentTarget.dataset.url
        this.partyOrderId = event.currentTarget.dataset.orderId
        if (this.offline) return this.savedShowParty(this.partyOrderId)
        const sheet = document.getElementById("door-party")
        if (!sheet || !this.hasPartySheetTarget) return
        this.partySheetTarget.innerHTML = ""
        sheet.classList.remove("hidden")
        if (!(await this.refreshParty())) {
            // lostConnection draws the open sheet from the saved copy.
            if (this.partyOrderId && this.lostConnection()) return
            this.partySheetTarget.textContent = "Couldn't reach CocoScout. Close this and try again."
        }
    }

    // The open sheet, fresh from the server; false when it couldn't be read.
    async refreshParty() {
        const sheet = document.getElementById("door-party")
        if (!this.partyUrl || !sheet || sheet.classList.contains("hidden") || !this.hasPartySheetTarget) return true
        if (this.offline) {
            this.savedShowParty(this.partyOrderId)
            return true
        }
        try {
            const response = await this.request(this.partyUrl, { headers: { Accept: "text/html" } })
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
        const { orderId, ticketId, change } = button.dataset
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
            if (orderId && change && this.lostConnection()) this.savedSheetChange(orderId, ticketId, change)
            else this.showBanner("error", "Couldn't reach CocoScout. Try again.")
        }
    }

    // "Last scans": the newest first, for whoever looks up from the scanner.
    rememberScan(data) {
        if (!this.hasLastScansTarget) return
        // transferred: the copy a ticket had before it went to someone else.
        const tone = data.kind === "admitted" ? "admitted" : data.kind === "already" || data.kind === "transferred" ? "already" : "error"
        const row = document.createElement("li")
        row.className = "flex items-center gap-2.5 py-2"
        const dot = document.createElement("span")
        dot.className = `inline-block w-2.5 h-2.5 rounded-full shrink-0 ${this.constructor.SCAN_DOTS[tone]}`
        const words = document.createElement("span")
        words.className = "min-w-0 flex-1 truncate text-sm text-gray-900"
        words.textContent = data.scan || [data.holder, data.seat, data.message].filter(Boolean).join(" · ")
        const time = document.createElement("span")
        time.className = "text-xs tabular-nums text-gray-500"
        time.textContent = new Date().toLocaleTimeString([], { hour: "numeric", minute: "2-digit" })
        row.append(dot, words, time)
        this.lastScansTarget.prepend(row)
        while (this.lastScansTarget.children.length > this.constructor.LAST_SCANS) this.lastScansTarget.lastElementChild.remove()
        this.lastScansBoxTarget.classList.remove("hidden")
    }

    showResult(data) {
        // The copy a ticket had before it was transferred: nobody is
        // admitted, and the banner says who holds the ticket that works.
        if (data.kind === "transferred") {
            this.showBanner("already", data.lines || [data.message])
            if (data.counts) this.updateCounts(data.counts)
            return
        }
        const tone = data.kind === "admitted" ? "admitted" : data.kind === "already" ? "already" : "error"
        const lines = [data.message]
        if (data.holder) lines.unshift(data.holder)
        if (data.seat) lines.splice(1, 0, data.seat)
        // A ticket someone else holds now: "Transferred by Maya Ellis · K7M4PQ".
        if (data.note) lines.push(data.note)
        if (data.access) lines.push("Access: " + data.access)
        if (data.party) lines.push(data.party)
        this.showBanner(tone, lines, data.kind === "admitted" ? data.ticket_id : null, data.items || [])
        if (data.counts) this.updateCounts(data.counts)
    }

    // items: what they pre-bought (a bottle), each with a Delivered tap. A
    // banner with something still to deliver stays until the next scan.
    // quiet: the same banner redrawn, with no sound.
    // letIn: a code that is not on the saved guest list, scanned with no
    // connection: the banner offers "Let them in" (savedLetIn).
    showBanner(tone, lines, undoTicketId = null, items = [], { quiet = false, letIn = null } = {}) {
        this.lastBanner = { tone, lines, undoTicketId, items }
        // sound: false only when the Sound switch is off, so the app's
        // scanner buzzes without the beep (app builds after 1.4.1 read it).
        const detail = { tone, lines: [].concat(lines), undo_ticket_id: undoTicketId ? String(undoTicketId) : null, items, quiet }
        if (!this.soundOn) detail.sound = false
        // For app builds that work with no connection: their scanner
        // offers "Let them in" and answers with door-scanner:let-in.
        if (letIn) detail.let_in_code = letIn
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
        if (letIn) {
            const button = document.createElement("button")
            button.type = "button"
            button.className = "mt-3 rounded-lg bg-white/90 px-4 py-2 text-base font-semibold text-gray-900"
            button.textContent = "Let them in"
            button.dataset.code = letIn
            button.dataset.action = "click->door#savedLetIn"
            banner.appendChild(button)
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
                button.dataset.itemId = item.id
                button.dataset.action = "click->door#fulfillFromBanner"
                row.appendChild(button)
            }
            banner.appendChild(row)
        })
        // The app's scanner makes its own sound and buzz.
        if (!quiet && !this.nativeScanning) this.feedback(tone)
        clearTimeout(this.bannerTimer)
        const waiting = items.some((item) => !item.fulfilled) || !!letIn
        if (!waiting) this.bannerTimer = setTimeout(() => banner.classList.add("hidden"), 8000)
    }

    // Deliver a pre-bought product straight from the banner.
    async fulfillFromBanner(event) {
        const button = event.currentTarget
        button.disabled = true
        try {
            const data = this.offline ? this.savedDeliver(button.dataset.itemId, { quiet: true }) : await this.post(button.dataset.url, {})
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
            // Tapped again, it is delivered from the saved copy.
            if (button.dataset.itemId) this.lostConnection()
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

    // The app's scanner, on a code that is not on the saved guest list.
    nativeLetIn({ detail: { value } }) {
        this.letIn(value)
    }

    async nativeFulfill({ detail: { value } }) {
        const itemId = this.lastBanner?.items.find((item) => item.fulfill_url === value)?.id
        let data
        try {
            data = this.offline && itemId ? this.savedDeliver(itemId, { quiet: true }) : await this.post(value, {})
        } catch {
            if (itemId && this.lostConnection()) data = this.savedDeliver(itemId, { quiet: true })
            else return this.showBanner("error", "Couldn't reach CocoScout. Try again.")
        }
        const shown = this.lastBanner
        if (shown) {
            const items = shown.items.map((item) => (item.fulfill_url === value ? { ...item, fulfilled: true } : item))
            this.showBanner(shown.tone, shown.lines, shown.undoTicketId, items, { quiet: true })
        }
        if (data.counts) this.updateCounts(data.counts)
        this.refreshList()
        this.refreshDeliveries()
    }

    nativeClosed() {
        this.nativeScanning = false
    }

    // The Sound switch in the Scan panel, for this device (Tim, 2026-11-27).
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
        if (this.offline) {
            const words = document.createElement("p")
            words.className = "mt-3 text-sm text-gray-600"
            words.textContent = "Pass holders can't be looked up with no connection. Using a pass needs a connection."
            this.passHoldersTarget.replaceChildren(words)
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
        if (!this.listUrlValue || document.hidden || this.offline) return
        try {
            const response = await fetch(this.listUrlValue, { headers: { Accept: "text/html" }, credentials: "same-origin" })
            if (!response.ok) return
            this.resultsTarget.innerHTML = await response.text()
            this.applyFilter()
        } catch { /* the next refresh tries again */ }
    }

    async refreshStats() {
        if (document.hidden || this.offline) return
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
        const response = await this.request(url, {
            method: "POST",
            headers: { "Content-Type": "application/json", Accept: "application/json", "X-CSRF-Token": this.token() },
            body: JSON.stringify(body)
        })
        if (!response.ok && response.status !== 403) throw new Error(`HTTP ${response.status}`)
        return response.json()
    }

    // The page's own token, or the newer one the last guest list carried (a
    // page the app kept may be days old).
    token() {
        return this.freshToken || document.querySelector('meta[name="csrf-token"]')?.content
    }

    // A request that gives up after a few seconds where the page can work
    // from its saved copy, so a dead connection is noticed while the person
    // is still standing there.
    request(url, options = {}, wait = this.constructor.REQUEST_WAIT) {
        if (!this.savedValue || typeof AbortController === "undefined") return fetch(url, { credentials: "same-origin", ...options })
        const stop = new AbortController()
        const timer = setTimeout(() => stop.abort(), wait)
        return fetch(url, { credentials: "same-origin", ...options, signal: stop.signal }).finally(() => clearTimeout(timer))
    }

    // ---- Working with no connection ----

    startSaved() {
        this.offline = false
        this.syncs = 0
        this.queue = this.readStore(this.queueKey())?.actions || []
        this.guests = this.readStore(this.listKey())
        this.forgetOldLists()
        // Scan to pay with no connection draws its own QR code: the library
        // loads now, while there is a connection to load it.
        this.qrLibrary = import("qrcode-generator").then((module) => module.default).catch(() => null)
        this.wentOnline = () => this.sync()
        this.wentOffline = () => this.lostConnection()
        // A sale that could not be sent (the form is Turbo's).
        this.sendFailed = () => {
            if (this.lostConnection()) this.showBanner("error", ["That did not go through", "There is no connection. Sell it again: it works from this device now."])
        }
        window.addEventListener("online", this.wentOnline)
        window.addEventListener("offline", this.wentOffline)
        document.addEventListener("turbo:fetch-request-error", this.sendFailed)
        this.syncTimer = setInterval(() => this.sync(), this.constructor.SYNC_EVERY)
        this.renderConnection()
        if (navigator.onLine === false) this.lostConnection()
        this.sync()
    }

    stopSaved() {
        clearInterval(this.syncTimer)
        window.removeEventListener("online", this.wentOnline)
        window.removeEventListener("offline", this.wentOffline)
        document.removeEventListener("turbo:fetch-request-error", this.sendFailed)
    }

    // One round with CocoScout: send what this device did, then take the
    // guest list (what changed, or all of it). Getting through ends working
    // with no connection; failing to starts it.
    async sync() {
        if (this.syncing) return
        if (document.hidden && !this.offline && this.queue.length === 0) return
        this.syncing = true
        try {
            if (this.queue.length > 0 && !(await this.sendQueue())) return
            if (!(await this.takeGuestList())) return
            // Something was done from the saved copy meanwhile: the next
            // round sends it before the page goes back to working live.
            if (this.queue.length > 0) return
            if (this.offline) this.backOnline()
            this.sendOtherDates()
        } catch {
            this.lostConnection()
        } finally {
            this.syncing = false
            this.renderConnection()
        }
    }

    // The guest list from CocoScout into the phone's copy. False when
    // CocoScout answered but gave none (signed out, or an error there).
    async takeGuestList() {
        const whole = !this.guests || this.wantWhole || this.syncs % 20 === 0
        this.syncs += 1
        const url = new URL(this.guestListUrlValue, window.location.origin)
        if (!whole) url.searchParams.set("since", this.guests.as_of)
        const response = await this.request(url, { headers: { Accept: "application/json" } })
        this.signedOut = response.status === 401
        if (!response.ok) return false
        const data = await response.json()
        this.freshToken = data.csrf_token || this.freshToken
        // What this device did and has not sent is only in its own copy, so
        // the copy is left alone until that is sent.
        if (this.queue.length > 0) return true

        if (data.full || !this.guests) {
            this.guests = { listing: data.listing, counts: data.counts, comps: data.comps, selling: data.selling, orders: data.orders, gone: data.gone }
            this.wantWhole = !data.full
        } else {
            // An order is one entry, or one for each party once a ticket on
            // it was transferred, so a changed order's entries all go first.
            const orderOf = (entry) => String(entry.order_id ?? entry.id)
            const changed = new Set([...data.orders.map(orderOf), ...data.removed_order_ids.map(String)])
            const byId = new Map(this.guests.orders.filter((entry) => !changed.has(orderOf(entry))).map((order) => [String(order.id), order]))
            data.orders.forEach((order) => byId.set(String(order.id), order))
            Object.assign(this.guests, { listing: data.listing, counts: data.counts, comps: data.comps, selling: data.selling, gone: data.gone, orders: [...byId.values()] })
        }
        this.sortOrders()
        this.guests.as_of = data.as_of
        this.guests.saved_at = Date.now()
        this.stored = this.writeStore(this.listKey(), this.guests)
        this.noCopy = false
        return true
    }

    // Alphabetical by name; nameless at the end, as the server lists them.
    sortOrders() {
        const key = (order) => (order.name || "zzzz").toLowerCase()
        this.guests.orders.sort((a, b) => key(a).localeCompare(key(b)) || String(a.id).localeCompare(String(b.id), undefined, { numeric: true }))
    }

    // Everything waiting, to CocoScout. True when nothing is left.
    async sendQueue() {
        // A fresh token first: the page may be a copy the app kept.
        const url = new URL(this.guestListUrlValue, window.location.origin)
        url.searchParams.set("since", new Date().toISOString())
        const hello = await this.request(url, { headers: { Accept: "application/json" } })
        this.signedOut = hello.status === 401
        if (!hello.ok) return false
        this.freshToken = (await hello.json()).csrf_token || this.freshToken

        const { sent, flagged } = await this.sendActions(this.actionsUrlValue, () => this.queue, (done) => {
            this.queue = this.queue.filter((action) => !done.has(action.id))
            this.saveQueue()
            this.renderConnection()
        })
        if (sent > 0) {
            // Comps issued here are real orders now; take the whole list.
            this.wantWhole = true
            const lines = [sent === 1 ? "Sent 1 action" : `Sent ${sent} actions`]
            if (flagged > 0) lines.push(`${flagged === 1 ? "1 did" : `${flagged} did`} not add up. The box office can see ${flagged === 1 ? "it" : "them"} on this date's page in Ticketing.`)
            else lines.push("Everything added up.")
            this.showBanner(flagged > 0 ? "already" : "admitted", lines, null, [], { quiet: true })
        }
        return this.queue.length === 0
    }

    // Actions to one date's address, a request at a time, until none are
    // left or CocoScout stops taking them. remove gets the ids it answered.
    async sendActions(url, waiting, remove) {
        let sent = 0
        let flagged = 0
        for (;;) {
            const batch = waiting().slice(0, this.constructor.SEND_AT_ONCE)
            if (batch.length === 0) break
            const response = await this.request(url, {
                method: "POST",
                headers: { "Content-Type": "application/json", Accept: "application/json", "X-CSRF-Token": this.token() },
                body: JSON.stringify({ device_id: this.phoneId(), actions: batch })
            }, 30000)
            if (!response.ok) {
                this.signedOut = response.status === 401
                break
            }
            const results = (await response.json()).results || []
            const done = new Set(results.map((result) => result.id))
            if (done.size === 0) break
            remove(done)
            sent += done.size
            flagged += results.filter((result) => result.needs_look).length
        }
        return { sent, flagged }
    }

    // Actions left on this device from another date (the page was closed
    // before its connection came back): sent from here.
    async sendOtherDates() {
        for (const key of this.storeKeys(this.constructor.QUEUE_KEY)) {
            if (key === this.queueKey()) continue
            const kept = this.readStore(key)
            if (!kept?.url || !kept.actions?.length) {
                this.dropStore(key)
                continue
            }
            try {
                await this.sendActions(kept.url, () => kept.actions, (done) => {
                    kept.actions = kept.actions.filter((action) => !done.has(action.id))
                    if (kept.actions.length > 0) this.writeStore(key, kept)
                    else this.dropStore(key)
                })
            } catch {
                return
            }
        }
    }

    // No request is getting through. True when the page goes on from its
    // saved copy of the guest list; false when it has none, and for a
    // build that keeps none.
    lostConnection() {
        if (!this.savedValue) return false
        if (!this.guests) {
            this.noCopy = true
            this.renderConnection()
            return false
        }
        if (this.offline) return true
        this.offline = true
        this.renderSaved()
        this.renderConnection()
        this.findPassHolders()
        if (this.partyOpen() && this.partyOrderId) this.savedShowParty(this.partyOrderId)
        return true
    }

    backOnline() {
        this.offline = false
        this.renderConnection()
        // A sheet drawn from the saved copy has no address to refresh from.
        if (this.partyFromSaved && this.partyOpen()) document.getElementById("door-party").classList.add("hidden")
        this.partyFromSaved = false
        this.refreshList()
        this.refreshStats()
        this.findPassHolders()
    }

    partyOpen() {
        const sheet = document.getElementById("door-party")
        return !!sheet && !sheet.classList.contains("hidden")
    }

    // The Offline pill in the header (and the modal it opens), the notes in
    // Sell, and the line under the list.
    renderConnection() {
        if (!this.hasConnectionModalTarget) return
        const waiting = this.queue.length
        const showing = this.offline || this.noCopy || waiting > 0
        const pill = document.getElementById("door-connection-pill")
        if (pill) {
            pill.classList.toggle("hidden", !showing)
            const label = document.getElementById("door-connection-label")
            const word = this.offline || this.noCopy ? "Offline" : "Sending"
            if (label) label.textContent = waiting > 0 ? `${word} · ${waiting} waiting` : word
            if (!pill.dataset.wired) {
                pill.dataset.wired = "1"
                pill.addEventListener("click", () => this.openConnection())
            }
        }
        if (!showing) this.closeConnection()
        let title = "Sending what this device did"
        let words = "The connection is back."
        if (this.offline) {
            title = "Working with no connection"
            const selling = this.guests?.selling?.allowed ? `${(this.hasNeedsConnectionTarget && this.needsConnectionTarget.dataset.cardLabel) || "Scan to pay"}, Cash, ` : ""
            words = `Check-in, Uncheck, ${selling}comps, and products delivered work from the guest list saved on this device at ${this.clock(this.guests.saved_at)}. Anyone who purchased after that is not on it.`
        } else if (this.noCopy) {
            title = "No connection"
            words = "This device has no saved guest list for this date yet, so check-in waits for the connection."
        }
        if (this.signedOut) words = `${this.offline ? `${words} ` : ""}This device is signed out of CocoScout: sign in again and open this page to send what it did.`
        this.connectionTitleTarget.textContent = title
        this.connectionWordsTarget.textContent = words
        let count = "Nothing is waiting to be sent."
        if (waiting === 1) count = "1 action is waiting to be sent."
        if (waiting > 1) count = `${waiting} actions are waiting to be sent.`
        if (waiting > 0 && this.queueStored === false) count += " Keep this page open until then: this device could not save them."
        this.waitingWordsTarget.textContent = count

        if (this.hasNeedsConnectionTarget) {
            this.needsConnectionTarget.classList.toggle("hidden", !this.offline)
            this.needsConnectionWordsTarget.textContent = this.offlineSellWords()
        }
        // Tap to Pay can't take a card with no connection: it is gone until
        // the connection is back, never left there to say so after a tap.
        if (this.hasTapWrapTarget) this.tapWrapTarget.classList.toggle("hidden", !!(this.offline || this.noCopy))
        if (this.hasSavedWordsTarget) {
            const ready = !!this.guests && !this.offline
            this.savedWordsTarget.classList.toggle("hidden", !ready)
            if (ready) {
                this.savedWordsTarget.textContent = this.stored === false
                    ? "This device could not keep a copy of the guest list, so check-in works with no connection only while this page stays open."
                    : `The guest list is saved on this device as of ${this.clock(this.guests.saved_at)}, so check-in keeps working if the connection drops.`
            }
        }
    }

    // The Offline pill's modal: everything the pill stands for.
    openConnection() {
        if (this.hasConnectionModalTarget) this.connectionModalTarget.classList.remove("hidden")
    }

    closeConnection() {
        if (this.hasConnectionModalTarget) this.connectionModalTarget.classList.add("hidden")
    }

    keepConnectionOpen(event) {
        event.stopPropagation()
    }

    // The list, the "To deliver" line, and the counts, from the saved copy.
    renderSaved() {
        const orders = this.guests.orders
        if (orders.length === 0) {
            const empty = document.createElement("p")
            empty.className = "py-6 text-center text-sm text-gray-500"
            empty.textContent = "Nobody holds a ticket yet."
            this.resultsTarget.replaceChildren(empty)
        } else {
            const list = document.createElement("ul")
            list.className = "divide-y divide-gray-100"
            orders.forEach((order) => list.appendChild(this.savedRow(order)))
            const nobody = document.createElement("p")
            nobody.className = "hidden py-6 text-center text-sm text-gray-500"
            nobody.dataset.doorTarget = "nobody"
            nobody.textContent = "Nobody matching."
            this.resultsTarget.replaceChildren(list, nobody)
        }
        this.applyFilter()

        const items = orders.flatMap((order) => order.items)
        if (this.hasDeliveriesTarget && !this.aheadNow()) {
            const total = items.reduce((sum, item) => sum + (item.quantity || 1), 0)
            const left = items.filter((item) => !item.delivered).reduce((sum, item) => sum + (item.quantity || 1), 0)
            const title = document.createElement("span")
            title.className = "font-semibold text-gray-900"
            title.textContent = "To deliver"
            const words = document.createElement("span")
            words.className = "text-gray-500"
            words.textContent = ` · ${left} of ${total} left${left === 0 ? ". Everything's delivered." : ""}`
            this.deliveriesTarget.replaceChildren(title, words)
            this.deliveriesTarget.classList.toggle("hidden", items.length === 0)
            if (this.hasDeliverChipTarget) this.deliverChipTarget.classList.toggle("hidden", items.length === 0)
        }
        this.updateCounts(this.guests.counts)
    }

    // One party's row, from door/_saved_templates: the same row
    // door/_party draws, with taps that act on the saved copy.
    savedRow(order) {
        const row = this.savedPartyTemplateTarget.content.firstElementChild.cloneNode(true)
        const part = (name) => row.querySelector(`[data-saved='${name}']`)
        const show = (name) => part(name).classList.remove("hidden")
        const tickets = order.tickets
        const inside = tickets.filter((ticket) => ticket.in).length
        const waiting = tickets.length - inside
        const productOnly = tickets.length === 0 && order.items.length > 0
        const state = productOnly ? "none" : inside === 0 ? "out" : waiting === 0 ? "in" : "some"
        const ahead = this.aheadNow()
        row.dataset.state = state
        row.dataset.orderId = order.id
        row.dataset.deliver = order.items.some((item) => !item.delivered) ? "1" : "0"
        row.dataset.search = order.search || [order.name, order.email, order.code].filter(Boolean).join(" ").toLowerCase()

        if (ahead) part("tap").classList.add("hidden")
        else if (state === "out") show("first")
        else if (state === "some") {
            show("some")
            this.label(part("some"), `${inside}/${tickets.length}`)
        } else if (state === "in") show("done")
        if (!ahead && tickets.length > 1 && waiting > 0) {
            show("barsBox")
            tickets.forEach((_ticket, index) => {
                const bar = document.createElement("span")
                bar.className = `h-1 flex-1 rounded-full ${index < inside ? "bg-pink-500" : "bg-pink-100"}`
                part("bars").appendChild(bar)
            })
        }
        part("name").textContent = order.name || "No name"
        part("code").textContent = order.code || ""
        if (state === "in") part("nameLine").classList.replace("text-gray-900", "text-gray-500")
        const byType = new Map()
        tickets.forEach((ticket) => byType.set(ticket.type, (byType.get(ticket.type) || 0) + 1))
        const holds = productOnly ? (order.away ? "No tickets" : "Tickets on another site") : [...byType].map(([type, count]) => `${count} ${type}`).join(", ")
        const stands = state === "some" ? `${inside} of ${tickets.length} checked in` : state === "in" ? "Checked in" : null
        part("line").textContent = [holds, order.table, order.how, order.local ? "Issued with no connection" : null, stands].filter(Boolean).join(" · ")
        // Where the buyer's other tickets went, or who this person's came from.
        ;(order.notes || []).forEach((note) => {
            const line = document.createElement("span")
            line.className = "block text-xs md:text-sm text-gray-500 truncate"
            line.textContent = note
            part("notes")?.appendChild(line)
        })
        if (order.access) {
            show("accessBox")
            part("access").textContent = `Access: ${order.access}`
        }
        if (state === "some" && !ahead) {
            show("all")
            this.label(part("all"), `All ${waiting}`)
        }
        order.items.forEach((item) => {
            const line = this.savedItemTemplateTarget.content.firstElementChild.cloneNode(true)
            line.dataset.itemId = item.id
            line.querySelector("[data-saved='label']").textContent = item.delivered ? `${item.label} · delivered` : item.label
            if (item.delivered) {
                line.classList.remove("bg-pink-50", "text-pink-900")
                line.classList.add("bg-gray-50", "text-gray-500")
            }
            if (item.delivered || ahead) line.querySelector("[data-saved='deliver']").classList.add("hidden")
            if (ahead) line.classList.remove("ml-[5.25rem]", "md:ml-[6.75rem]")
            part("items").appendChild(line)
        })
        return row
    }

    // A party's sheet from the saved copy, as door/_party_sheet draws it.
    savedShowParty(orderId) {
        const order = this.savedOrder(orderId)
        const sheet = document.getElementById("door-party")
        if (!order || !sheet || !this.hasPartySheetTarget) return
        this.partyOrderId = String(order.id)
        this.partyFromSaved = true
        const root = this.savedSheetTemplateTarget.content.firstElementChild.cloneNode(true)
        const part = (name) => root.querySelector(`[data-saved='${name}']`)
        const tickets = [...order.tickets].sort((a, b) => Number(b.in) - Number(a.in))
        const inside = tickets.filter((ticket) => ticket.in).length
        const waiting = tickets.length - inside
        const name = order.name || "No name"
        const ahead = this.aheadNow()
        root.dataset.orderId = order.id
        root.dataset.doorPartyTitle = name
        const heading = document.getElementById("door-party-title")
        if (heading) heading.textContent = name
        part("code").textContent = order.code || ""
        const summary = tickets.length === 1 ? (inside > 0 ? "Checked in" : "Not checked in") : `${inside} of ${tickets.length} checked in`
        part("summary").textContent = order.code ? `· ${summary}` : summary
        tickets.forEach((ticket) => {
            const line = this.savedTicketTemplateTarget.content.firstElementChild.cloneNode(true)
            const piece = (key) => line.querySelector(`[data-saved='${key}']`)
            line.dataset.ticketId = ticket.id
            piece("type").textContent = [ticket.type, ticket.holder].filter(Boolean).join(" · ")
            if (ticket.in) {
                piece("mark").classList.remove("border-2", "border-gray-200")
                piece("mark").classList.add("bg-green-600", "text-white")
                piece("tick").classList.remove("hidden")
                piece("when").textContent = ["In", ticket.in_at ? `at ${this.clock(ticket.in_at)}` : null, ticket.in_by ? `by ${ticket.in_by}` : null].filter(Boolean).join(" ")
            } else {
                piece("when").textContent = "Not checked in"
            }
            if (!ahead && !order.local) piece(ticket.in ? "out" : "in").classList.remove("hidden")
            part("tickets").appendChild(line)
        })
        if (!ahead && !order.local && tickets.length > 1) {
            part("bulk").classList.remove("hidden")
            if (waiting > 0) {
                part("allIn").classList.remove("hidden")
                this.label(part("allIn"), inside > 0 ? `Check in the other ${waiting}` : `Check in all ${waiting}`)
            }
            if (inside > 0) {
                part("allOut").classList.remove("hidden")
                this.label(part("allOut"), inside === tickets.length ? `Uncheck all ${inside}` : `Uncheck the ${inside} in`)
            }
        }
        if (order.local) part("foot").textContent = "Comps issued with no connection. They are sent when the connection is back, and can be unchecked after that."
        else if (ahead) part("foot").textContent = "Check-in has not started for this date yet."
        this.partySheetTarget.replaceChildren(root)
        sheet.classList.remove("hidden")
    }

    // Taps on what the saved copy drew.
    savedOpenParty(event) {
        this.savedShowParty(this.orderIdOf(event))
    }

    savedCheckInOne(event) {
        this.savedCheckInParty(this.orderIdOf(event), true)
    }

    savedCheckInAll(event) {
        this.savedCheckInParty(this.orderIdOf(event), false)
    }

    savedDeliverTap(event) {
        this.savedDeliver(event.currentTarget.closest("[data-item-id]")?.dataset.itemId)
    }

    savedTicketIn(event) {
        this.savedSheetChange(this.orderIdOf(event), event.currentTarget.closest("[data-ticket-id]")?.dataset.ticketId, "in")
    }

    savedTicketOut(event) {
        this.savedSheetChange(this.orderIdOf(event), event.currentTarget.closest("[data-ticket-id]")?.dataset.ticketId, "out")
    }

    savedSheetAllIn(event) {
        this.savedSheetChange(this.orderIdOf(event), null, "in")
    }

    savedSheetAllOut(event) {
        this.savedSheetChange(this.orderIdOf(event), null, "out")
    }

    savedLetIn(event) {
        this.letIn(event.currentTarget.dataset.code)
    }

    orderIdOf(event) {
        return event.currentTarget.closest("[data-order-id]")?.dataset.orderId
    }

    // A tap in a party's sheet: one ticket (ticketId) or everyone, in or out.
    savedSheetChange(orderId, ticketId, change) {
        const order = this.savedOrder(orderId)
        if (!order) return
        const one = ticketId ? order.tickets.find((ticket) => String(ticket.id) === String(ticketId)) : null
        if (change === "out") {
            const ids = (one ? [one] : order.tickets).filter((ticket) => ticket.in).map((ticket) => ticket.id)
            this.savedUndo(ids.join(","))
        } else if (one) {
            this.savedAdmit(order, one)
        } else {
            this.savedCheckInParty(orderId, false)
        }
    }

    // A scanned or typed code, looked up in the saved copy.
    savedScan(code) {
        if (this.aheadNow()) return this.notOpenYet()
        const key = this.codeIn(code)
        for (const order of this.guests.orders) {
            // codes: the tickets this one replaced (moved or changed to
            // another type), whose first email still lets its holder in.
            const ticket = order.tickets.find((held) => held.code === key || (held.barcode && held.barcode === key) || (held.codes || []).includes(key))
            if (ticket) return this.rememberScan(this.savedAdmit(order, ticket, key))
        }
        const gone = (this.guests.gone || []).find((ticket) => ticket.code === key || (ticket.barcode && ticket.barcode === key))
        if (gone) {
            // title: the copy a ticket had before it was transferred.
            const data = gone.title
                ? { kind: "transferred", message: gone.words, lines: [gone.title, gone.words, gone.detail].filter(Boolean), scan: gone.scan, counts: this.guests.counts }
                : { kind: "not_valid", message: gone.words, counts: this.guests.counts }
            this.showResult(data)
            return this.rememberScan(data)
        }
        // Purchased after this device's copy was saved, or no ticket at
        // all: the person working decides, and CocoScout checks it later.
        this.showBanner("already", ["Not on the saved guest list", "It may have been purchased or transferred after this device lost its connection, or it may not be a ticket for this date."],
            null, [], { letIn: key })
        this.rememberScan({ kind: "already", message: "Not on the saved guest list" })
    }

    // Someone let in on a code the saved copy does not have.
    letIn(code) {
        if (!this.offline || !code) return
        if (this.queue.some((action) => action.kind === "check_in" && action.code === code)) {
            return this.showBanner("already", ["Already let in from this device", "CocoScout checks this code when the connection is back."])
        }
        this.enqueue("check_in", { code })
        this.showBanner("admitted", ["Let in", "CocoScout checks this code when the connection is back."])
    }

    // One ticket in, in the saved copy; what the banner showed.
    // code: what was scanned, sent along so CocoScout can tell a copy that
    // stopped working after this device saved its guest list.
    savedAdmit(order, ticket, code = null) {
        if (this.aheadNow()) return this.notOpenYet()
        let data
        if (ticket.in) {
            const when = [ticket.in_at ? `at ${this.clock(ticket.in_at)}` : null, ticket.in_by ? `by ${ticket.in_by}` : null].filter(Boolean).join(" ")
            data = { kind: "already", message: `Already checked in${when ? ` ${when}` : ""}` }
        } else {
            this.markIn(ticket, code)
            this.savedChanged()
            data = { kind: "admitted", message: `Admitted — ${ticket.type}`, ticket_id: ticket.id }
        }
        data = { ...data, holder: ticket.holder || order.name, seat: ticket.seat, access: order.access, party: this.partyLine(order),
                 note: order.by ? `Transferred by ${order.by} · ${order.code}` : null,
                 items: this.savedItems(order), counts: this.guests.counts }
        this.showResult(data)
        return data
    }

    // A tap on a party's row: the next person (the dearest ticket still
    // out, as the server picks), or everyone still out.
    savedCheckInParty(orderId, one) {
        const order = this.savedOrder(orderId)
        if (!order) return this.showBanner("error", "That party is not on the saved guest list.")
        if (this.aheadNow()) return this.notOpenYet()
        const out = order.tickets.filter((ticket) => !ticket.in)
        const about = { holder: order.name, party: null, items: this.savedItems(order), counts: this.guests.counts }
        if (out.length === 0) return this.showResult({ ...about, kind: "already", message: "Everyone on this order is already in", party: this.partyLine(order) })
        if (one) return this.savedAdmit(order, out[0])
        out.forEach((ticket) => this.markIn(ticket))
        this.savedChanged()
        this.showResult({ ...about, kind: "admitted", message: `Admitted ${out.length} — ${order.name || order.code}`, party: this.partyLine(order),
                          ticket_id: out.map((ticket) => ticket.id).join(",") })
    }

    markIn(ticket, code = null) {
        ticket.in = true
        ticket.in_at = new Date().toISOString()
        ticket.in_by = null
        this.guests.counts.checked_in += 1
        this.enqueue("check_in", code ? { ticket_id: ticket.id, code } : { ticket_id: ticket.id })
    }

    // Check-ins taken back in the saved copy: ticket ids joined by commas.
    savedUndo(ticketIds) {
        const ids = String(ticketIds || "").split(",").map((id) => id.trim()).filter(Boolean)
        let order = null
        let taken = 0
        this.guests.orders.forEach((party) => {
            if (party.local) return
            party.tickets.forEach((ticket) => {
                if (!ticket.in || !ids.includes(String(ticket.id))) return
                ticket.in = false
                ticket.in_at = null
                ticket.in_by = null
                this.guests.counts.checked_in = Math.max(0, this.guests.counts.checked_in - 1)
                this.enqueue("undo", { ticket_id: ticket.id })
                order = party
                taken += 1
            })
        })
        if (taken > 0) this.savedChanged()
        const who = order && (order.name || order.code)
        const message = taken === 0 ? "Nobody to uncheck there" : [taken === 1 ? "Unchecked" : `Unchecked ${taken}`, who].filter(Boolean).join(" — ")
        this.showBanner(taken > 0 ? "already" : "error", [message, order && this.partyLine(order)].filter(Boolean))
        this.updateCounts(this.guests.counts)
    }

    // A product handed over, in the saved copy. Answers as the server does.
    savedDeliver(itemId, { quiet = false } = {}) {
        let found = null
        this.guests.orders.forEach((order) => order.items.forEach((item) => {
            if (String(item.id) === String(itemId)) found = item
        }))
        if (found && !found.delivered) {
            found.delivered = true
            this.enqueue("deliver", { item_id: found.id })
            this.savedChanged()
        }
        if (!quiet) this.showBanner(found ? "admitted" : "error", found ? `${found.label} delivered` : "That product is not on the saved guest list.")
        return { counts: this.guests.counts }
    }

    // Sell, with no connection (Tim, 2026-12-11): a comp is issued, cash
    // taken, or Scan to pay shown with a pay link this device makes, all in
    // the saved copy and within the seats it says are left. Tap to Pay is
    // gone until the connection is back.
    sellSubmit(event) {
        if (!this.offline) return
        event.preventDefault()
        const kind = event.submitter?.value
        if (kind === "comp") return this.savedComp(event.target)
        if (kind === "cash") return this.savedCash(event.target)
        if (kind === "card") return this.savedCard(event.target)
        this.showBanner("error", ["That needs a connection", this.offlineSellWords()])
    }

    // What selling can do with no connection, for the note in Sell.
    offlineSellWords() {
        const labels = this.hasNeedsConnectionTarget ? this.needsConnectionTarget.dataset : {}
        const ahead = this.aheadNow()
        const selling = !!this.guests?.selling?.allowed && !ahead
        const comps = !!this.guests?.comps?.allowed && !ahead
        const works = [selling && (labels.cardLabel || "Scan to pay"), selling && "Cash", comps && "comps"].filter(Boolean)
        if (works.length === 0) return ahead ? "Selling needs a connection before check-in starts." : "Selling needs a connection on this date."
        const first = works[0].charAt(0).toUpperCase() + works[0].slice(1)
        const list = this.sentence([first, ...works.slice(1)])
        let words = `${list} ${works.length === 1 ? "works" : "work"} here: everyone is checked in on this device, and it is all sent when the connection is back.`
        if (selling && !comps) words += " Comps need a connection on this date."
        if (labels.tapLabel) words += ` ${labels.tapLabel} comes back with the connection.`
        return words
    }

    // "a, b, and c"
    sentence(items) {
        if (items.length <= 2) return items.join(" and ")
        return `${items.slice(0, -1).join(", ")}, and ${items[items.length - 1]}`
    }

    // What the Sell form holds: tickets by type (a saved ticket each, already
    // in), products, the donation, and the name.
    saleFrom(form) {
        const rows = [...form.querySelectorAll("[data-door-sell-target='row']")]
        const field = (row) => row.querySelector("[data-door-sell-target='input']")
        const now = new Date().toISOString()
        const quantities = {}
        const products = {}
        const items = []
        const tickets = []
        const lines = []
        rows.forEach((row) => {
            const count = Number(field(row).value) || 0
            if (count <= 0) return
            if (row.dataset.product === "1") {
                const id = field(row).name.match(/\[(\d+)\]/)?.[1]
                if (!id) return
                products[id] = count
                items.push({ id: null, label: row.dataset.productName, quantity: count, delivered: true, fulfill_url: null })
                lines.push(`${count} × ${row.dataset.productName}`)
                return
            }
            quantities[row.dataset.tierId] = count
            lines.push(`${count} × ${row.dataset.tierName}`)
            for (let i = 0; i < count * Number(row.dataset.admits || 1); i += 1) {
                tickets.push({ id: null, code: null, barcode: null, holder: null, type: row.dataset.tierName, seat: null, in: true, in_at: now, in_by: null })
            }
        })
        const donation = form.querySelector("[data-door-sell-target='donation']")
        const donationCents = Math.round((Number(donation?.value) || 0) * 100)
        const nameField = form.querySelector("[name='buyer_name']")
        const totals = this.application.getControllerForElementAndIdentifier(form, "door-sell")?.totals || {}
        return { form, rows, field, quantities, products, items, tickets, lines, donationCents, nameField, totals,
                 name: nameField?.value.trim() || null, purchases: Object.values(quantities).reduce((sum, count) => sum + count, 0) }
    }

    // Why the saved copy can't sell this, or null.
    cantSell(sale, kind) {
        if (this.aheadNow()) return "Selling ahead needs a connection."
        if (!this.guests.selling?.allowed) return `${kind} needs a connection on this date.`
        if (sale.purchases === 0) return sale.donationCents > 0 ? "A donation by itself needs a connection." : "Pick at least one ticket."
        const available = this.guests.counts.available
        if (available !== null && available !== undefined && sale.tickets.length > available) return "That's more than the seats left."
        return null
    }

    savedComp(form) {
        if (this.aheadNow()) return this.showBanner("error", "Comps need a connection before check-in starts.")
        if (!this.guests.comps?.allowed) return this.showBanner("error", "Comps need a connection on this date.")
        const sale = this.saleFrom(form)
        if (Object.keys(sale.products).length > 0) return this.showBanner("error", "A comp carries no products.")
        if (sale.purchases === 0) return this.showBanner("error", "Pick at least one ticket.")
        const left = this.guests.comps.left
        if (left !== null && left !== undefined && left < sale.purchases) {
            return this.showBanner("error", left === 0 ? "This date has no comps left to issue." : `This date has ${left} ${left === 1 ? "comp" : "comps"} left to issue.`)
        }
        const available = this.guests.counts.available
        if (available !== null && available !== undefined && sale.tickets.length > available) return this.showBanner("error", "That's more than the seats left.")
        const action = this.enqueue("comp", { quantities: sale.quantities, buyer_name: sale.name })
        if (left !== null && left !== undefined) this.guests.comps.left = left - sale.purchases
        this.addSavedSale(sale, action, "Comp")
        this.showBanner("admitted", [`Comped ${sale.tickets.length} and checked them in`, "Sent when the connection is back."])
    }

    savedCash(form) {
        const sale = this.saleFrom(form)
        const refused = this.cantSell(sale, "Cash")
        if (refused) return this.showBanner("error", refused)
        // Pay what you can: what they paid in all, from the sell sheet.
        const pwycTotal = form.querySelector("[name='pwyc_total_cents']")?.value
        const action = this.enqueue("cash", { quantities: sale.quantities, products: sale.products, donation_cents: sale.donationCents, buyer_name: sale.name,
                                              pwyc_total_cents: pwycTotal ? Number(pwycTotal) : null })
        this.addSavedSale(sale, action, "Door")
        const collect = sale.totals.cash ? ` — collect ${this.money(sale.totals.cash)}` : ""
        this.showBanner("admitted", [`Sold ${sale.tickets.length} and checked them in${collect}`, sale.items.length ? "Hand over the products now. Sent when the connection is back." : "Sent when the connection is back."])
    }

    // Scan to pay with no connection: the pay link (DoorPay) with a new
    // order code, signed with the date's key from the saved copy, shown as
    // a QR code for the buyer to scan and pay on their own phone.
    async savedCard(form) {
        const sale = this.saleFrom(form)
        const label = (this.hasNeedsConnectionTarget && this.needsConnectionTarget.dataset.cardLabel) || "Scan to pay"
        const refused = this.cantSell(sale, label)
        if (refused) return this.showBanner("error", refused)
        if (!sale.totals.card) return this.showBanner("error", "A free ticket can't go on a card.")
        if (form.querySelector("[data-door-pwyc]")) return this.showBanner("error", [`Pay what you can by ${label} needs a connection`, "Take cash or issue a comp."])
        const qrcode = await this.qrLibrary
        if (!qrcode || !this.guests.selling.pay_key || !window.crypto?.subtle) {
            return this.showBanner("error", [`${label} needs a connection on this device`, "Take cash or issue a comp."])
        }
        const code = this.newOrderCode()
        const pairs = (counts) => Object.entries(counts).map(([id, count]) => `${id}.${count}`).join("-")
        const fields = { r: code, q: pairs(sale.quantities), p: pairs(sale.products), d: sale.donationCents > 0 ? String(sale.donationCents) : "" }
        const signature = await this.signPay([this.listingIdValue, fields.r, fields.q, fields.p, fields.d].join("|"))
        const url = new URL(this.guests.selling.pay_url, window.location.href)
        Object.entries({ ...fields, s: signature }).forEach(([key, value]) => { if (value) url.searchParams.set(key, value) })

        const qr = qrcode(0, "M")
        qr.addData(url.toString())
        qr.make()
        this.payQrTarget.innerHTML = qr.createSvgTag({ cellSize: 4, margin: 0, scalable: true })
        this.payQrTarget.querySelector("svg")?.setAttribute("class", "w-full h-auto")
        this.payLinesTarget.textContent = [...sale.lines, sale.donationCents > 0 ? `a ${this.money(sale.donationCents)} donation` : null].filter(Boolean).join(", ")
        this.payTotalTarget.textContent = this.money(sale.totals.card)
        this.payCodeTarget.textContent = code
        this.pendingPay = { sale, code, url: url.toString() }
        this.payModalTarget.classList.remove("hidden")
    }

    // Their phone says Paid with the same code: they're in.
    payConfirmed() {
        const pay = this.pendingPay
        if (!pay) return this.payCanceled()
        this.pendingPay = null
        this.payModalTarget.classList.add("hidden")
        const { sale, code } = pay
        const action = this.enqueue("card", { code, quantities: sale.quantities, products: sale.products, donation_cents: sale.donationCents, buyer_name: sale.name })
        this.addSavedSale(sale, action, "Door", code)
        this.showBanner("admitted", [`Paid ${code} — checked in ${sale.tickets.length}`, "CocoScout checks the payment when the connection is back."])
    }

    payCanceled() {
        this.pendingPay = null
        if (this.hasPayModalTarget) this.payModalTarget.classList.add("hidden")
    }

    // A sale made in the saved copy: its party on the list, everyone in, and
    // the counts and the Sell form brought up to date.
    addSavedSale(sale, action, how, code = "") {
        this.guests.orders.push({ id: `local-${action.id}`, local: true, code, name: sale.name, email: null, how, access: null, table: null,
                                  tickets: sale.tickets, items: how === "Comp" ? [] : sale.items })
        this.sortOrders()
        const counts = this.guests.counts
        if (how === "Comp") counts.comped += sale.tickets.length
        else counts.sold += sale.tickets.length
        counts.checked_in += sale.tickets.length
        if (counts.available !== null && counts.available !== undefined) counts.available -= sale.tickets.length
        Object.entries(sale.quantities).forEach(([tierId, count]) => {
            if (counts.left && counts.left[tierId] !== null && counts.left[tierId] !== undefined) counts.left[tierId] = Math.max(0, counts.left[tierId] - count)
        })
        sale.rows.forEach((row) => { sale.field(row).value = 0 })
        if (sale.nameField) sale.nameField.value = ""
        const donation = sale.form.querySelector("[data-door-sell-target='donation']")
        if (donation) donation.value = 0
        this.application.getControllerForElementAndIdentifier(sale.form, "door-sell")?.render()
        this.savedChanged()
        this.applyMode("list")
    }

    // A new order code, as TicketOrder makes them: six of its letters and digits.
    newOrderCode() {
        const alphabet = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
        const bytes = new Uint8Array(6)
        window.crypto.getRandomValues(bytes)
        return [...bytes].map((byte) => alphabet[byte % alphabet.length]).join("")
    }

    // The pay link's signature: HMAC-SHA256 with the date's key, as DoorPay.signature.
    async signPay(payload) {
        const encoder = new TextEncoder()
        const key = await window.crypto.subtle.importKey("raw", encoder.encode(this.guests.selling.pay_key), { name: "HMAC", hash: "SHA-256" }, false, ["sign"])
        const signed = await window.crypto.subtle.sign("HMAC", key, encoder.encode(payload))
        return [...new Uint8Array(signed)].map((byte) => byte.toString(16).padStart(2, "0")).join("").slice(0, 32)
    }

    money(cents) {
        return new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" }).format(cents / 100)
    }

    // The saved copy changed: keep it, and draw it again.
    savedChanged() {
        this.stored = this.writeStore(this.listKey(), this.guests)
        this.renderSaved()
        if (this.partyFromSaved && this.partyOpen() && this.partyOrderId) this.savedShowParty(this.partyOrderId)
    }

    // One more action for the list to send: its own id, and the phone's time.
    enqueue(kind, fields) {
        const action = { id: this.newId(), kind, at: new Date().toISOString(), ...fields }
        this.queue.push(action)
        this.saveQueue()
        this.renderConnection()
        return action
    }

    saveQueue() {
        if (this.queue.length === 0) {
            this.queueStored = true
            return this.dropStore(this.queueKey())
        }
        this.queueStored = this.writeStore(this.queueKey(), { url: this.actionsUrlValue, actions: this.queue })
    }

    savedOrder(orderId) {
        return this.guests?.orders.find((order) => String(order.id) === String(orderId))
    }

    savedItems(order) {
        return order.items.map((item) => ({ id: item.id, label: item.label, fulfilled: item.delivered, fulfill_url: item.fulfill_url }))
    }

    // "2 of 3 checked in" for a party of several; nothing for one ticket.
    partyLine(order) {
        if (order.tickets.length < 2) return null
        return `${order.tickets.filter((ticket) => ticket.in).length} of ${order.tickets.length} checked in`
    }

    // Before the date opens for check-in, by this device's clock: the page
    // may be a copy the app kept from earlier in the day.
    aheadNow() {
        const opens = Date.parse(this.guests?.listing?.opens_at || "")
        return Number.isNaN(opens) ? this.aheadValue : Date.now() < opens
    }

    notOpenYet() {
        this.showBanner("error", "Check-in has not started for this date yet.")
    }

    // A ticket's code out of what was scanned: its link, or the bare code.
    codeIn(scanned) {
        let code = String(scanned || "").trim()
        if (code.includes("/v/")) code = code.split("/v/").pop().split(/[?#]/)[0]
        return code
    }

    clock(time) {
        return new Date(time).toLocaleTimeString([], { hour: "numeric", minute: "2-digit" })
    }

    label(wrapper, text) {
        const span = wrapper.querySelector("button span")
        if (span) span.textContent = text
    }

    newId() {
        if (window.crypto?.randomUUID) return window.crypto.randomUUID()
        const piece = () => Math.random().toString(36).slice(2, 12)
        return `${Date.now().toString(36)}-${piece()}-${piece()}`
    }

    // This device's own id, made once and kept, so its actions can be told
    // from another phone's.
    phoneId() {
        if (this.phone) return this.phone
        try {
            this.phone = window.localStorage.getItem(this.constructor.PHONE_KEY)
            if (!this.phone) {
                this.phone = this.newId()
                window.localStorage.setItem(this.constructor.PHONE_KEY, this.phone)
            }
        } catch {
            this.phone = this.newId()
        }
        return this.phone
    }

    listKey() {
        return `${this.constructor.LIST_KEY}${this.listingIdValue}`
    }

    queueKey() {
        return `${this.constructor.QUEUE_KEY}${this.listingIdValue}`
    }

    // Guest lists of dates that are over leave the phone: they hold names
    // and email addresses. A list of actions to send never does.
    forgetOldLists() {
        this.storeKeys(this.constructor.LIST_KEY).forEach((key) => {
            const until = Date.parse(this.readStore(key)?.listing?.forget_at || "")
            if (Number.isNaN(until) || until < Date.now()) this.dropStore(key)
        })
        if (!this.readStore(this.listKey())) this.guests = null
    }

    readStore(key) {
        try {
            const raw = window.localStorage.getItem(key)
            return raw ? JSON.parse(raw) : null
        } catch {
            return null
        }
    }

    writeStore(key, value) {
        try {
            window.localStorage.setItem(key, JSON.stringify(value))
            return true
        } catch {
            return false
        }
    }

    dropStore(key) {
        try { window.localStorage.removeItem(key) } catch { /* nothing kept */ }
    }

    storeKeys(prefix) {
        try {
            return Object.keys(window.localStorage).filter((key) => key.startsWith(prefix))
        } catch {
            return []
        }
    }
}
