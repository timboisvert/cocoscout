package com.cocoscout.app

import android.view.View
import com.cocoscout.app.offline.PageFailure
import dev.hotwire.core.turbo.errors.VisitError
import dev.hotwire.navigation.destinations.HotwireDestinationDeepLink
import dev.hotwire.navigation.fragments.HotwireWebBottomSheetFragment

/**
 * A page that slides up from the bottom as a sheet (the organization menu),
 * chosen by the path configuration's uri. Like iOS's medium modal_style.
 */
@HotwireDestinationDeepLink(uri = "hotwire://fragment/web/modal/sheet")
class WebBottomSheetFragment : HotwireWebBottomSheetFragment() {
    /** A sheet that can't load says so as a page does (WebFragment, offline/PageFailureScreen). */
    override fun createErrorView(error: VisitError): View =
        PageFailure.view(requireContext(), error, inSheet = true, inFront = { navigator.currentDestination === this }) { refresh(displayProgress = false) }

    override fun onVisitErrorReceivedWithCachedSnapshotAvailable(location: String, error: VisitError) {
        onVisitErrorReceived(location, error)
    }
}
