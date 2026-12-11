package com.cocoscout.app.offline

import android.content.Context
import android.net.Uri
import android.webkit.CookieManager
import dev.hotwire.core.config.Hotwire
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

/**
 * Working the door with no connection: the phone keeps its own copy of each
 * page for working the door it opens, so the page opens again with no
 * connection (Tim, 2026-12-11: 1.5). Like SavedDoor.swift in the iOS app.
 *
 * The page itself does the rest (door_controller.js): it keeps the date's
 * guest list and the actions waiting to be sent in the web view's storage,
 * works from them when a request can't reach CocoScout, and sends what it did
 * once it is back. The server turns that on for builds that say
 * "CocoDoorSaved/1" (NativeAppVersion.door_saved_list?).
 *
 * Each time a page for working the door renders with a connection
 * (WebFragment), the app fetches the same address again, as the web view
 * would, and keeps what CocoScout sent: the page as it was drawn, not as the
 * page's script has since changed it. Its scripts and styles are cached by
 * the web view itself, a year at a time, so they load with no connection too.
 * A copy is kept for 24 hours: working the door is for tonight only.
 *
 * A page that can't load offers each copy kept tonight (PageFailureScreen),
 * and SavedDoorDialogFragment opens it.
 */
object SavedDoor {
    @Serializable
    data class Entry(
        val listingId: Int,
        /** The page's full address: the copy is opened at it, so the page's requests and saved guest list are the live page's own. */
        val url: String,
        val title: String,
        val savedAt: Long
    )

    private const val KEEP_FOR_MS = 24 * 60 * 60 * 1000L
    /** The page re-renders on every visit; one fetch a minute is plenty. */
    private const val REFETCH_AFTER_MS = 60 * 1000L

    private val _entries = MutableStateFlow<List<Entry>>(emptyList())
    /** Kept tonight, the latest first. */
    val entries: StateFlow<List<Entry>> = _entries.asStateFlow()

    private val json = Json { ignoreUnknownKeys = true }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val fetching = mutableSetOf<Int>()
    private lateinit var folder: File
    private val indexFile get() = File(folder, "index.json")

    fun start(context: Context) {
        folder = File(context.filesDir, "saved_door")
        _entries.value = runCatching { json.decodeFromString(ListSerializer(Entry.serializer()), indexFile.readText()) }.getOrDefault(emptyList())
        prune()
    }

    /** The listing a page for working the door shows: /door/123, never the list of tonight's shows (/door) or a page under one. */
    fun listingId(url: String): Int? {
        val parts = Uri.parse(url).pathSegments ?: return null
        if (parts.size != 2 || parts[0] != "door") return null
        return parts[1].toIntOrNull()
    }

    /** A page for working the door just rendered with a connection. */
    fun pageRendered(context: Context, url: String) {
        if (!::folder.isInitialized) return
        val listingId = listingId(url) ?: return
        synchronized(fetching) { if (!fetching.add(listingId)) return }
        val kept = _entries.value.firstOrNull { it.listingId == listingId }
        if (kept != null && System.currentTimeMillis() - kept.savedAt < REFETCH_AFTER_MS) {
            synchronized(fetching) { fetching.remove(listingId) }
            return
        }
        val userAgent = Hotwire.config.userAgentWithWebViewDefault(context)
        scope.launch {
            try {
                val html = runCatching { fetch(url, userAgent) }.getOrNull() ?: return@launch
                save(Entry(listingId, url, showTitle(html) ?: "Work the door", System.currentTimeMillis()), html)
            } finally {
                synchronized(fetching) { fetching.remove(listingId) }
            }
        }
    }

    /** The page as CocoScout sent it, for opening with no connection. */
    fun html(entry: Entry): String? = runCatching { file(entry.listingId).readText() }.getOrNull()

    /** Signing out forgets every copy: the next person must never open this one's door. */
    fun forgetAll() {
        if (!::folder.isInitialized) return
        _entries.value = emptyList()
        scope.launch { folder.deleteRecursively() }
    }

    /** The show's name, from the page (door/show.html.erb). */
    fun showTitle(html: String): String? {
        for (attribute in listOf("data-saved-door-title", "data-bridge--door-scanner-title-value")) {
            val start = html.indexOf("$attribute=\"").takeIf { it >= 0 }?.plus(attribute.length + 2) ?: continue
            val end = html.indexOf('"', start).takeIf { it >= 0 } ?: continue
            val title = html.substring(start, end)
                .replace("&quot;", "\"")
                .replace("&#39;", "'")
                .replace("&lt;", "<")
                .replace("&gt;", ">")
                .replace("&amp;", "&")
                .trim()
            if (title.isNotEmpty()) return title
        }
        return null
    }

    private fun fetch(url: String, userAgent: String): String? {
        val connection = URL(url).openConnection() as HttpURLConnection
        CookieManager.getInstance().getCookie(url)?.let { connection.setRequestProperty("Cookie", it) }
        // The web view's own words, so CocoScout draws the page it drew there.
        connection.setRequestProperty("User-Agent", userAgent)
        connection.connectTimeout = 20_000
        connection.readTimeout = 20_000
        // A redirect (signed out, no longer on the door) is not the page.
        connection.instanceFollowRedirects = false
        try {
            if (connection.responseCode != HttpURLConnection.HTTP_OK) return null
            if (connection.contentType?.substringBefore(";")?.trim() != "text/html") return null
            return connection.inputStream.bufferedReader().use { it.readText() }
        } finally {
            connection.disconnect()
        }
    }

    @Synchronized
    private fun save(entry: Entry, html: String) {
        runCatching {
            folder.mkdirs()
            file(entry.listingId).writeText(html)
        }.onFailure { return }
        _entries.value = listOf(entry) + _entries.value.filter { it.listingId != entry.listingId }
        prune()
    }

    @Synchronized
    private fun prune() {
        val now = System.currentTimeMillis()
        val (kept, gone) = _entries.value.partition { now - it.savedAt < KEEP_FOR_MS }
        gone.forEach { file(it.listingId).delete() }
        if (kept != _entries.value) _entries.value = kept
        runCatching {
            folder.mkdirs()
            indexFile.writeText(json.encodeToString(ListSerializer(Entry.serializer()), kept))
        }
    }

    private fun file(listingId: Int) = File(folder, "$listingId.html")
}
