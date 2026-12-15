import { Controller } from "@hotwired/stimulus"

// "Move it in its frame", a headshot's window in My profile. The whole photo
// is shown, with the part other people see clear and the rest dimmed. The
// part is a frame 4 wide by 5 tall (HeadshotFrame), kept here as parts of the
// photo (0 to 1), so it means the same whatever size the photo is drawn at.
// Dragging moves it, pressing outside it brings it there, the arrow keys
// nudge it, and Zoom makes it smaller around its own middle.
const SHAPE = 4 / 5
const NUDGE = 0.02

export default class extends Controller {
    static targets = ["stage", "picture", "frame", "zoom", "left", "top", "width", "form", "preview", "previewPicture", "error"]
    static values = { closest: Number }

    // The photo's menu opened this window (profile-modals#openFrame).
    show(event) {
        const { url, picture, left, top, width } = event.detail
        this.saved = width ? { left: Number(left), top: Number(top), width: Number(width) } : null
        this.ready = false
        this.held = null
        this.say("")
        this.formTarget.action = url
        this.frameTarget.hidden = true
        this.pictureTarget.src = picture
        this.previewPictureTargets.forEach((image) => { image.src = picture })
        // The same photo opened twice is there already, and some browsers say so only once.
        if (this.pictureTarget.complete && this.pictureTarget.naturalWidth) this.loaded()
    }

    loaded() {
        const { naturalWidth, naturalHeight } = this.pictureTarget
        if (!naturalWidth) return
        this.ratio = naturalWidth / naturalHeight
        this.widest = Math.min(1, SHAPE / this.ratio)
        // With no frame yet, the photo is cut from the middle: that is where it starts.
        this.at = this.saved || { left: (1 - this.widest) / 2, top: (1 - this.heightOf(this.widest)) / 2, width: this.widest }
        this.ready = true
        this.zoomTarget.value = Math.round((1 - this.at.width / this.widest) / (1 - this.closestValue) * 100)
        this.frameTarget.hidden = false
        this.draw()
    }

    missing() {
        if (this.pictureTarget.getAttribute("src")) this.say("This photo could not be opened. Close this window and try again.")
    }

    grab(event) {
        if (!this.ready || event.button > 0) return
        event.preventDefault()
        this.frameTarget.focus({ preventScroll: true })
        this.stageTarget.setPointerCapture(event.pointerId)
        const point = this.pointOf(event), { left, top, width } = this.at, height = this.heightOf(width)
        const inside = point.x >= left && point.x <= left + width && point.y >= top && point.y <= top + height
        if (!inside) this.moveTo(point.x - width / 2, point.y - height / 2)
        this.held = { x: point.x - this.at.left, y: point.y - this.at.top }
    }

    drag(event) {
        if (!this.held) return
        const point = this.pointOf(event)
        this.moveTo(point.x - this.held.x, point.y - this.held.y)
    }

    drop() {
        this.held = null
    }

    nudge(event) {
        const way = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] }[event.key]
        if (!way || !this.ready) return
        event.preventDefault()
        this.moveTo(this.at.left + way[0] * NUDGE, this.at.top + way[1] * NUDGE)
    }

    zoomed() {
        if (!this.ready) return
        const { left, top, width } = this.at
        const middle = { x: left + width / 2, y: top + this.heightOf(width) / 2 }
        const next = this.widest * (1 - Number(this.zoomTarget.value) / 100 * (1 - this.closestValue))
        this.at.width = next
        this.moveTo(middle.x - next / 2, middle.y - this.heightOf(next) / 2)
    }

    // What the server said, when it was not yes.
    answered(event) {
        if (!event.detail?.success) this.say("Your headshot was not saved. Try again.")
    }

    draw() {
        if (!this.ready) return
        const { left, top, width } = this.at, height = this.heightOf(width), percent = (part) => `${part * 100}%`
        Object.assign(this.frameTarget.style, { left: percent(left), top: percent(top), width: percent(width), height: percent(height) })
        this.leftTarget.value = left.toFixed(5)
        this.topTarget.value = top.toFixed(5)
        this.widthTarget.value = width.toFixed(5)
        // Each small picture shows the frame filling its box, from the middle, as every page does.
        this.previewPictureTargets.forEach((image, index) => {
            const box = this.previewTargets[index], shape = Number(box.dataset.shape)
            const offTop = height * (1 - SHAPE / shape) / 2, shown = height * SHAPE / shape
            Object.assign(image.style, { width: percent(1 / width), height: percent(1 / shown), left: percent(-left / width), top: percent(-(top + offTop) / shown) })
        })
    }

    // ---- how the above is done

    // The frame's height as a part of the photo's, from its width as a part of the photo's.
    heightOf(width) {
        return width * this.ratio / SHAPE
    }

    pointOf(event) {
        const box = this.stageTarget.getBoundingClientRect()
        return { x: (event.clientX - box.left) / box.width, y: (event.clientY - box.top) / box.height }
    }

    moveTo(left, top) {
        const within = (value, most) => Math.min(Math.max(value, 0), Math.max(most, 0))
        this.at.left = within(left, 1 - this.at.width)
        this.at.top = within(top, 1 - this.heightOf(this.at.width))
        this.draw()
    }

    say(words) {
        this.errorTarget.textContent = words
        this.errorTarget.hidden = !words
    }
}
