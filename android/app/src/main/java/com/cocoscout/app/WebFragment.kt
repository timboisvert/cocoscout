package com.cocoscout.app

import android.os.Bundle
import android.view.View
import androidx.core.net.toUri
import android.view.ViewGroup
import androidx.core.view.updateLayoutParams
import com.cocoscout.app.offline.PageFailure
import dev.hotwire.core.turbo.errors.VisitError
import dev.hotwire.navigation.destinations.HotwireDestinationDeepLink
import dev.hotwire.navigation.fragments.HotwireWebFragment

/**
 * Every page: Hotwire's web screen with the page's title in the toolbar
 * (Coustard, on the left, via the theme), and on the right Messages,
 * Notifications and Coco for the menu. Like WebViewController.swift.
 */
@HotwireDestinationDeepLink(uri = "hotwire://fragment/web")
open class WebFragment : HotwireWebFragment() {
    override fun onViewCreated(view: View, savedInstanceState: Bundle?) {
        super.onViewCreated(view, savedInstanceState)
        navigator.location?.let { updateToolbar(it) }
        addToolbarIcons()
    }

    /** On the right of the toolbar: Messages, Notifications, then Coco for the menu (ToolbarIcons). */
    private fun addToolbarIcons() {
        val toolbar = toolbarForNavigation() ?: return
        // Once per toolbar: the view is created again after a configuration change.
        if (toolbar.findViewWithTag<View>(TOOLBAR_ICONS_TAG) != null) return
        val icons = androidx.compose.ui.platform.ComposeView(requireContext()).apply {
            tag = TOOLBAR_ICONS_TAG
            setViewCompositionStrategy(androidx.compose.ui.platform.ViewCompositionStrategy.DisposeOnViewTreeLifecycleDestroyed)
            setContent { com.cocoscout.app.menu.ToolbarIcons() }
        }
        toolbar.addView(icons, androidx.appcompat.widget.Toolbar.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, android.view.Gravity.END or android.view.Gravity.CENTER_VERTICAL
        ))
    }

    override fun onVisitRendered(location: String) {
        super.onVisitRendered(location)
        // A page can turn out to be sign-in after a redirect (/my, signed out).
        updateToolbar(location)
        AppShell.pageRendered()
        // A page for working the door: keep a copy that opens with no
        // connection (offline/SavedDoor).
        if (com.cocoscout.app.offline.Connectivity.online.value) {
            com.cocoscout.app.offline.SavedDoor.pageRendered(requireContext(), location)
        }
    }

    /**
     * A page that can't load: Coco and plain words, in place of Hotwire's
     * "Error loading page" (offline/PageFailureScreen). Try again loads the
     * page afresh, as pulling down on the screen does.
     */
    override fun createErrorView(error: VisitError): View =
        PageFailure.view(requireContext(), error, inFront = { navigator.currentDestination === this }) { refresh(displayProgress = false) }

    /**
     * Turbo had a copy of the page from before and showed that while it
     * fetched the page; the fetch failed. Hotwire would leave the old copy
     * up, looking live. Say the page didn't load, as the iOS app does.
     */
    override fun onVisitErrorReceivedWithCachedSnapshotAvailable(location: String, error: VisitError) {
        onVisitErrorReceived(location, error)
    }

    /**
     * The welcome screen, sign-in and sign-up stand on their own: no title bar
     * above them (each has its own heading; sign-in and sign-up have a Back
     * link to the welcome screen). The status bar's space stays.
     */
    private fun updateToolbar(location: String) {
        val toolbar = toolbarForNavigation() ?: return
        // Zero height rather than hidden: the app bar above it only keeps the
        // status bar's space while it has a visible child.
        toolbar.updateLayoutParams {
            height = if (location.toUri().path in barlessPaths) 0 else ViewGroup.LayoutParams.WRAP_CONTENT
        }
    }

    companion object {
        private val barlessPaths = setOf("/welcome", "/signin", "/signup")
        private const val TOOLBAR_ICONS_TAG = "toolbar-icons"
    }
}
