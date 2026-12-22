import HotwireNative
import UIKit

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }

        configureHotwire()
        configureAppearance()

        let shell = AppShell.shared
        shell.start()
        shell.tabBarController.view.backgroundColor = .white

        window = UIWindow(windowScene: windowScene)
        // Launch screen and web views are white; keep the window white too so
        // there's no flash between them.
        window?.backgroundColor = .white
        window?.tintColor = AppConfig.pink
        window?.rootViewController = shell.tabBarController
        window?.makeKeyAndVisible()

        // A cocoscout.com link that launched the app (universal link).
        if let activity = connectionOptions.userActivities.first(where: { $0.activityType == NSUserActivityTypeBrowsingWeb }) {
            openUniversalLink(activity)
        }
    }

    /// Back in front: Tap to Pay on iPhone warms up again (Apple 1.5); the
    /// reader disconnects whenever the app goes to the background.
    func sceneDidBecomeActive(_ scene: UIScene) {
        TapToPaySetup.shared.warmUp()
    }

    /// A cocoscout.com link tapped while the app was already running.
    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        guard userActivity.activityType == NSUserActivityTypeBrowsingWeb else { return }
        openUniversalLink(userActivity)
    }

    /// The links the site says open here (AppleAppSiteAssociationsController):
    /// the page, on top of whatever's showing, at the app's own server.
    private func openUniversalLink(_ activity: NSUserActivity) {
        guard let url = activity.webpageURL,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        components.scheme = nil
        components.host = nil
        components.port = nil
        let path = components.string ?? "/my"
        AppShell.shared.open(path: path.hasPrefix("/") ? path : "/my")
    }

    private func configureHotwire() {
        // Before any web view exists: the server tells V1.1 builds by this.
        Hotwire.config.applicationUserAgentPrefix = AppConfig.userAgentPrefix
        // The rules are asked for afresh at every launch, never taken from
        // the phone's web cache: the server used to send them to be kept
        // for a year, and a phone that had them never saw a changed rule
        // (2026-12-22). With no connection, Hotwire's own saved copy stands.
        let fresh = URLSessionConfiguration.default
        fresh.requestCachePolicy = .reloadIgnoringLocalCacheData
        Hotwire.config.pathConfiguration = PathConfiguration(
            sources: [.server(AppConfig.pathConfigurationURL)],
            options: PathConfigurationLoaderOptions(urlSessionConfiguration: fresh)
        )
        // Tap to Pay on iPhone is in every build from 1.2: Apple granted the
        // publishing entitlement on 2026-11-10 (ios/tap_to_pay.md). Until
        // then it was registered in Debug builds only. The server reads the
        // component's name off the user agent to know this build can take a
        // tap (NativeAppHelper#native_tap_to_pay), so 1.1.x installs are
        // never offered it.
        var components: [BridgeComponent.Type] = [FormComponent.self, MenuComponent.self, DoorScannerComponent.self, PushComponent.self,
                                                  // The Section row's menu (1.3). Older installs keep the page's sheet.
                                                  SectionsComponent.self,
                                                  // Add a passkey on the Account page (sign-in plan phase 4).
                                                  PasskeyComponent.self]
        // The app runs on iPad from 1.5, and Tap to Pay on iPhone needs an
        // iPhone: an iPad never names the component, so the server never
        // offers it a tap.
        if UIDevice.current.userInterfaceIdiom == .phone {
            components.append(TapToPayComponent.self)
        }
        Hotwire.registerBridgeComponents(components)
        Hotwire.registerRouteDecisionHandlers([
            OpenInSafariRouteDecisionHandler(),
            OpenAsDocumentRouteDecisionHandler(),
            AppNavigationRouteDecisionHandler(),
            SafariViewControllerRouteDecisionHandler(),
            SystemNavigationRouteDecisionHandler()
        ])
        // Stripe first, then Hotwire's own defaults in their usual order.
        Hotwire.registerWebViewPolicyDecisionHandlers([
            StripeSheetPolicyDecisionHandler(),
            ReloadWebViewPolicyDecisionHandler(),
            NewWindowWebViewPolicyDecisionHandler(),
            ExternalNavigationWebViewPolicyDecisionHandler(),
            LinkActivatedWebViewPolicyDecisionHandler()
        ])
        Hotwire.config.backButtonDisplayMode = .minimal
        Hotwire.config.showDoneButtonOnModals = true
        Hotwire.config.defaultViewController = { url in WebViewController(url: url) }
        // A page that can't load: Coco and plain words, in place of Hotwire's
        // "Error loading page" (Offline/PageFailureScreen).
        Connectivity.shared.start()
        Hotwire.config.makeCustomErrorView = { error, handler in PageFailureScreen(error: error, handler: handler) }
        #if DEBUG
        Hotwire.config.debugLoggingEnabled = true
        #endif
    }

    private func configureAppearance() {
        // Opaque bars so iOS places web content below them.
        let navBar = UINavigationBarAppearance()
        navBar.configureWithOpaqueBackground()
        // Any title iOS draws itself in Coustard too; web pages put theirs on
        // the left (WebViewController).
        navBar.titleTextAttributes = [.font: AppConfig.coustard(18), .foregroundColor: UIColor.label]
        UINavigationBar.appearance().standardAppearance = navBar
        UINavigationBar.appearance().scrollEdgeAppearance = navBar
    }
}
