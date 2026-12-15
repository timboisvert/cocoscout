import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
    static targets = ["comment", "count", "previous", "next", "left", "voted"]
    static values = { saveUrl: String, othersUnvoted: Number, voted: Boolean, reviewers: Number }

    // An audition request's page has the vote twice: a card where the page
    // has two columns, and the bar pinned to the bottom on a phone. Only one
    // shows at a time, and a vote in either is drawn on both.
    connect() {
        this.element.querySelectorAll('[data-vote-look="card"]').forEach(btn => btn.setAttribute('aria-pressed', btn.dataset.pressed === 'true'))
        this.others = (event) => { if (event.detail.from !== this) this.drawVote(event.detail) }
        document.addEventListener('vote-form:voted', this.others)
    }

    disconnect() {
        document.removeEventListener('vote-form:voted', this.others)
    }

    // What a vote changes here: this reviewer has voted, which answer is
    // pressed, the counts, and how many reviewers have voted.
    drawVote({ vote, counts }) {
        this.markVoted()
        if (vote) this.updateVoteButtons(vote)
        this.updateCounts(counts)
    }

    // Phone: swipe the vote bar left for the next one, right for the previous.
    touchStart(event) {
        const t = event.changedTouches[0]
        this.touchOrigin = { x: t.clientX, y: t.clientY }
    }

    touchEnd(event) {
        if (!this.touchOrigin || event.target.closest("input, textarea")) return
        const t = event.changedTouches[0]
        const dx = t.clientX - this.touchOrigin.x
        const dy = t.clientY - this.touchOrigin.y
        this.touchOrigin = null
        if (Math.abs(dx) < 60 || Math.abs(dx) < Math.abs(dy) * 2) return

        const link = dx < 0
            ? (this.hasNextTarget ? this.nextTarget : null)
            : (this.hasPreviousTarget ? this.previousTarget : null)
        if (link) this.navigateWithSave({ preventDefault() {}, currentTarget: link })
    }

    // After a first vote on this one, one fewer is left to vote on.
    markVoted() {
        if (this.votedValue) return
        this.votedValue = true
        navigator.vibrate?.(10)
        if (!this.hasLeftTarget) return
        const left = this.othersUnvotedValue
        this.leftTarget.textContent = left === 0 ? "You've voted on every one" : `${left} left to vote on`
    }

    // Get the visible comment input (handles mobile/desktop dual inputs)
    getVisibleCommentValue() {
        for (const target of this.commentTargets) {
            // Check if the element or its parent container is visible
            if (target.offsetParent !== null) {
                return target.value
            }
        }
        // Fallback to first target if none visible (shouldn't happen)
        return this.commentTarget.value
    }

    submitVote(event) {
        const vote = event.params.vote
        const url = event.params.url
        const comment = this.getVisibleCommentValue()
        const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content

        console.log('[vote-form] submitVote ->', url, { vote, comment })

        fetch(url, {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                'X-CSRF-Token': csrfToken,
                'Accept': 'application/json'
            },
            body: JSON.stringify({ vote, comment })
        })
            .then(r => {
                console.log('[vote-form] vote response status', r.status, 'content-type', r.headers.get('content-type'))
                return r.json()
            })
            .then(data => {
                console.log('[vote-form] vote response data', data)
                if (data.success) {
                    this.drawVote({ vote, counts: data.counts })
                    this.updateVotesList(data.votes_html)
                    document.dispatchEvent(new CustomEvent('vote-form:voted', { detail: { from: this, vote, counts: data.counts } }))
                }
            })
            .catch(e => console.error('[vote-form] Vote failed:', e))
    }

    updateCounts(counts) {
        if (!counts) return
        this.countTargets.forEach(span => {
            const key = span.dataset.voteCount
            if (counts[key] !== undefined && counts[key] !== null) {
                span.textContent = counts[key]
            }
        })
        if (this.hasVotedTarget) {
            const voted = ['yes', 'no', 'maybe'].reduce((sum, key) => sum + (Number(counts[key]) || 0), 0)
            const reviewers = Math.max(this.reviewersValue, voted)
            this.votedTarget.textContent = voted === 0
                ? 'No one has voted yet.'
                : `${voted} of ${reviewers} ${reviewers === 1 ? 'reviewer' : 'reviewers'} ${voted === 1 ? 'has' : 'have'} voted.`
        }
    }

    updateVotesList(html) {
        if (typeof html !== 'string') return
        const list = document.getElementById('votes-list')
        const container = document.getElementById('votes-list-container')
        if (list) list.innerHTML = html
        if (container) {
            // Show the container if it has any content (non-whitespace)
            if (html.trim().length > 0) {
                container.classList.remove('hidden')
            } else {
                container.classList.add('hidden')
            }
        }
    }

    updateVoteButtons(selectedVote) {
        // Update all vote buttons in this controller's scope
        const activeClasses = ['bg-pink-500', 'hover:bg-pink-600', 'text-white']
        const inactiveClasses = ['bg-white', 'border', 'border-gray-300', 'hover:bg-gray-50', 'text-gray-700']

        this.element.querySelectorAll('[data-vote-form-vote-param]').forEach(btn => {
            const btnVote = btn.dataset.voteFormVoteParam
            // The card's answers are drawn by their pressed state, not by these classes.
            if (btn.dataset.voteLook === 'card') {
                btn.dataset.pressed = String(btnVote === selectedVote)
                btn.setAttribute('aria-pressed', btnVote === selectedVote)
                return
            }
            if (btnVote === selectedVote) {
                btn.classList.remove(...inactiveClasses)
                btn.classList.add(...activeClasses)
            } else {
                btn.classList.remove(...activeClasses)
                btn.classList.add(...inactiveClasses)
            }
        })
    }

    getCurrentTab() {
        // Get current tab - check hash first
        const hash = window.location.hash
        if (hash && hash.startsWith('#tab-')) {
            return hash.replace('#tab-', '')
        }

        // Fallback to query param
        const currentParams = new URLSearchParams(window.location.search)
        if (currentParams.has('tab')) {
            return currentParams.get('tab')
        }

        return null
    }

    submitComment(event) {
        const url = event.params.url
        const comment = this.getVisibleCommentValue()
        const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content
        const btn = event.currentTarget

        console.log('[vote-form] submitComment ->', url, { comment })

        fetch(url, {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                'X-CSRF-Token': csrfToken,
                'Accept': 'application/json'
            },
            body: JSON.stringify({ comment })
        })
            .then(r => {
                console.log('[vote-form] response status', r.status, 'content-type', r.headers.get('content-type'))
                return r.json()
            })
            .then(data => {
                console.log('[vote-form] response data', data)
                console.log('[vote-form] votes_html length', data?.votes_html?.length)
                console.log('[vote-form] votes-list element', document.getElementById('votes-list'))
                if (data.success) {
                    const originalText = btn.textContent
                    btn.textContent = '✓'
                    setTimeout(() => { btn.textContent = originalText }, 1500)
                    this.updateCounts(data.counts)
                    this.updateVotesList(data.votes_html)
                }
            })
            .catch(e => console.error('[vote-form] Comment save failed:', e))
    }

    // Navigate to another page, saving comment first via fetch
    async navigateWithSave(event) {
        event.preventDefault()
        const targetUrl = event.currentTarget.href
        const comment = this.getVisibleCommentValue()
        const saveUrl = this.saveUrlValue

        // Only save if there's a comment and a save URL
        if (comment && saveUrl) {
            const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content
            try {
                await fetch(saveUrl, {
                    method: 'POST',
                    headers: {
                        'Content-Type': 'application/x-www-form-urlencoded',
                        'X-CSRF-Token': csrfToken,
                        'Accept': 'text/html'
                    },
                    body: `comment=${encodeURIComponent(comment)}`
                })
            } catch (e) {
                // Continue with navigation even if save fails
                console.error('Failed to save comment:', e)
            }
        }

        // Navigate to the target URL with current tab preserved
        const url = new URL(targetUrl, window.location.origin)

        // Get current tab - check hash first, then query param
        let tabIndex = null
        const hash = window.location.hash
        if (hash && hash.startsWith('#tab-')) {
            tabIndex = hash.replace('#tab-', '')
        } else {
            // Fallback to query param (if page was loaded with ?tab=X)
            const currentParams = new URLSearchParams(window.location.search)
            if (currentParams.has('tab')) {
                tabIndex = currentParams.get('tab')
            }
        }

        if (tabIndex !== null) {
            url.searchParams.set('tab', tabIndex)
        }

        window.location.href = url.toString()
    }
}
