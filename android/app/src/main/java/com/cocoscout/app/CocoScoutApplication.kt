package com.cocoscout.app

import android.app.Application
import com.cocoscout.app.bridge.DoorScannerComponent
import com.cocoscout.app.bridge.FormComponent
import com.cocoscout.app.bridge.MenuComponent
import com.cocoscout.app.bridge.PasskeyComponent
import com.cocoscout.app.bridge.PushComponent
import com.cocoscout.app.bridge.SectionsComponent
import com.cocoscout.app.bridge.TapToPayComponent
import com.cocoscout.app.door.TapToPaySetup
import com.cocoscout.app.offline.Connectivity
import com.cocoscout.app.push.Notifications
import com.cocoscout.app.routing.OpenAsDocumentRouteDecisionHandler
import com.cocoscout.app.routing.OpenInBrowserRouteDecisionHandler
import com.stripe.stripeterminal.TerminalApplicationDelegate
import com.stripe.stripeterminal.taptopay.TapToPay
import dev.hotwire.core.bridge.BridgeComponentFactory
import dev.hotwire.core.bridge.KotlinXJsonConverter
import dev.hotwire.core.config.Hotwire
import dev.hotwire.core.logging.HotwireLogLevel
import dev.hotwire.core.turbo.config.PathConfiguration
import dev.hotwire.navigation.config.defaultFragmentDestination
import dev.hotwire.navigation.config.registerBridgeComponents
import dev.hotwire.navigation.config.registerFragmentDestinations
import dev.hotwire.navigation.config.registerRouteDecisionHandlers
import dev.hotwire.navigation.routing.AppNavigationRouteDecisionHandler
import dev.hotwire.navigation.routing.BrowserTabRouteDecisionHandler
import dev.hotwire.navigation.routing.SystemNavigationRouteDecisionHandler

class CocoScoutApplication : Application() {
    override fun onCreate() {
        super.onCreate()

        // Stripe's Tap to Pay screen runs in a process of its own, which
        // starts this Application again: none of the app's setup belongs there.
        if (TapToPay.isInTapToPayProcess()) return
        TerminalApplicationDelegate.onCreate(this)
        TapToPaySetup.start(this)

        Hotwire.defaultFragmentDestination = WebFragment::class
        Hotwire.registerFragmentDestinations(WebFragment::class, WebBottomSheetFragment::class)

        // The same bridge components as the iOS app, so the server's
        // native_bridge_component? reads this app the same way.
        Hotwire.registerBridgeComponents(
            BridgeComponentFactory("form", ::FormComponent),
            BridgeComponentFactory("menu", ::MenuComponent),
            BridgeComponentFactory("door-scanner", ::DoorScannerComponent),
            BridgeComponentFactory("push", ::PushComponent),
            BridgeComponentFactory("tap-to-pay", ::TapToPayComponent),
            // The Section row's menu (1.3). Older installs keep the page's sheet.
            BridgeComponentFactory("sections", ::SectionsComponent),
            // Add a passkey on the Account page (sign-in plan phase 4).
            BridgeComponentFactory("passkey", ::PasskeyComponent)
        )
        Notifications.createChannels(this)

        // The page rules' "open_in" first (the phone's browser, or a document
        // viewer), then Hotwire's own in its usual order.
        Hotwire.registerRouteDecisionHandlers(
            OpenInBrowserRouteDecisionHandler(),
            OpenAsDocumentRouteDecisionHandler(),
            AppNavigationRouteDecisionHandler(),
            BrowserTabRouteDecisionHandler(),
            SystemNavigationRouteDecisionHandler()
        )

        // Before any web view exists: the server tells V1.1 builds by this.
        Hotwire.config.applicationUserAgentPrefix = AppConfig.userAgentPrefix
        Hotwire.config.jsonConverter = KotlinXJsonConverter()
        Hotwire.config.webViewDebuggingEnabled = BuildConfig.DEBUG
        Hotwire.config.logger.logLevel = if (BuildConfig.DEBUG) HotwireLogLevel.DEBUG else HotwireLogLevel.NONE

        Hotwire.loadPathConfiguration(
            context = this,
            location = PathConfiguration.Location(
                assetFilePath = AppConfig.PATH_CONFIGURATION_ASSET,
                remoteFileUrl = AppConfig.pathConfigurationUrl
            )
        )

        // Whether the phone is online, for a page that can't load (offline/PageFailureScreen).
        Connectivity.start(this)
        // Working the door with no connection: the copies kept tonight (offline/SavedDoor).
        com.cocoscout.app.offline.SavedDoor.start(this)

        AppShell.start(this)
    }
}
