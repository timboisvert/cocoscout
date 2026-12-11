package com.cocoscout.app.offline

import android.Manifest
import android.annotation.SuppressLint
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.webkit.PermissionRequest
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.platform.ViewCompositionStrategy
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.fragment.app.DialogFragment
import androidx.fragment.app.FragmentActivity
import com.cocoscout.app.AppConfig
import com.cocoscout.app.AppShell
import com.cocoscout.app.R
import com.cocoscout.app.routing.BrowserTab
import com.cocoscout.app.ui.Tailwind
import dev.hotwire.core.config.Hotwire
import dev.hotwire.navigation.activities.HotwireActivity

/**
 * A page for working the door, opened from the phone's own copy (SavedDoor)
 * when the page can't load. Full screen with Done, in a web view of its own,
 * at the page's own address: the page's saved guest list, its actions
 * waiting to be sent, and its requests are the live page's, so it works from
 * the saved list with no connection and goes back to working live by itself
 * once the connection is back. Like SavedDoorViewController.swift.
 *
 * The app's own scanner belongs to the live page's web view, so here the
 * page scans with its own camera, as in a phone's browser. A link on the page
 * closes the copy and opens in the app as usual.
 */
class SavedDoorDialogFragment : DialogFragment() {
    private var webView: WebView? = null
    private var pendingCamera: PermissionRequest? = null

    private val askForCamera = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        pendingCamera?.let { if (granted) it.grant(arrayOf(PermissionRequest.RESOURCE_VIDEO_CAPTURE)) else it.deny() }
        pendingCamera = null
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setStyle(STYLE_NO_FRAME, android.R.style.Theme_Material_Light_NoActionBar_Fullscreen)
    }

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreateView(inflater: LayoutInflater, container: ViewGroup?, savedInstanceState: Bundle?): View {
        val url = arguments?.getString(ARG_URL)
        val entry = SavedDoor.entries.value.firstOrNull { it.url == url }
        val html = entry?.let { SavedDoor.html(it) }
        if (entry == null || html == null) {
            dismissAllowingStateLoss()
            return View(requireContext())
        }
        val web = WebView(requireContext()).apply {
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            settings.mediaPlaybackRequiresUserGesture = false
            settings.userAgentString = Hotwire.config.userAgentWithWebViewDefault(context)
            webViewClient = Client(entry.url, html)
            webChromeClient = Chrome()
            loadDataWithBaseURL(entry.url, html, "text/html", "UTF-8", null)
        }
        webView = web
        return ComposeView(requireContext()).apply {
            setViewCompositionStrategy(ViewCompositionStrategy.DisposeOnViewTreeLifecycleDestroyed)
            setContent {
                Column(Modifier.fillMaxSize().background(Color.White).safeDrawingPadding()) {
                    Row(
                        Modifier.fillMaxWidth().height(56.dp).padding(start = 16.dp, end = 4.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Work the door", modifier = Modifier.weight(1f),
                            style = TextStyle(fontFamily = FontFamily(Font(R.font.coustard_regular)), fontSize = 20.sp, color = Tailwind.Gray900))
                        TextButton(onClick = { dismiss() }) {
                            Text("Done", color = Tailwind.Pink500, fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
                        }
                    }
                    AndroidView(factory = { web }, modifier = Modifier.weight(1f).fillMaxWidth())
                }
            }
        }
    }

    override fun onStart() {
        super.onStart()
        dialog?.window?.apply {
            setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
            // Working the door: the screen stays on while the copy is open.
            addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }

    override fun onDestroyView() {
        pendingCamera?.deny()
        pendingCamera = null
        webView?.destroy()
        webView = null
        super.onDestroyView()
    }

    /** Keeps the copy in this web view; any link the page follows opens in the app instead. */
    private inner class Client(private val pageUrl: String, private val html: String) : WebViewClient() {
        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
            if (!request.isForMainFrame) return false
            val url = request.url
            // The page loading itself again: the copy again.
            if (url.toString() == pageUrl) {
                view.loadDataWithBaseURL(pageUrl, html, "text/html", "UTF-8", null)
                return true
            }
            val host = Uri.parse(AppConfig.baseUrl).host
            if (url.host == host) {
                val path = buildString {
                    append(url.encodedPath ?: "/my")
                    url.encodedQuery?.let { append("?").append(it) }
                }
                dismiss()
                AppShell.open(path)
            } else if (url.scheme == "http" || url.scheme == "https") {
                (activity as? HotwireActivity)?.let { BrowserTab.open(it, url.toString()) }
            }
            return true
        }

        override fun onPageFinished(view: WebView, url: String?) {
            super.onPageFinished(view, url)
            // A link the page's Turbo would follow inside this web view goes
            // to the browser's own handling, and so to shouldOverrideUrlLoading.
            view.evaluateJavascript("document.addEventListener('turbo:click', (event) => event.preventDefault(), true)", null)
        }
    }

    /** The page's own camera, for scanning tickets. */
    private inner class Chrome : WebChromeClient() {
        override fun onPermissionRequest(request: PermissionRequest) {
            if (PermissionRequest.RESOURCE_VIDEO_CAPTURE !in request.resources) return request.deny()
            val context = context ?: return request.deny()
            if (ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
                request.grant(arrayOf(PermissionRequest.RESOURCE_VIDEO_CAPTURE))
            } else {
                pendingCamera?.deny()
                pendingCamera = request
                askForCamera.launch(Manifest.permission.CAMERA)
            }
        }
    }

    companion object {
        private const val ARG_URL = "url"
        private const val TAG = "saved-door"

        /** Shows the copy over whatever is on screen. */
        fun open(activity: FragmentActivity, entry: SavedDoor.Entry) {
            val manager = activity.supportFragmentManager
            if (manager.findFragmentByTag(TAG) != null || manager.isStateSaved) return
            SavedDoorDialogFragment().apply {
                arguments = Bundle().apply { putString(ARG_URL, entry.url) }
            }.show(manager, TAG)
        }
    }
}
