import UIKit

/// Where the app points and how it looks.
///
/// The Simulator talks to the Rails server on this Mac (it reaches it at
/// localhost); a phone, whether run from Xcode or installed from TestFlight,
/// talks to cocoscout.com. Either can be pointed elsewhere for a run with a
/// launch argument:
///
///     xcrun simctl launch booted com.cocoscout.app -BaseURL https://cocoscout.com
enum AppConfig {
    /// "iPhone" or "iPad", for words that name this device (the app runs on
    /// iPad from 1.5).
    @MainActor static var deviceName: String { UIDevice.current.model }

    static let baseURL: URL = {
        if let override = UserDefaults.standard.string(forKey: "BaseURL"),
           let url = URL(string: override) {
            return url
        }
        #if DEBUG && targetEnvironment(simulator)
        return URL(string: "http://localhost:3000")!
        #else
        return URL(string: "https://cocoscout.com")!
        #endif
    }()

    /// Which navigation this build draws. V1 builds are 1 and read the
    /// original page rules; V1.1 builds (production mode, the universal
    /// Messages and Notifications icons) are 2. The server reads it from the
    /// user agent (NativeAppVersion) and only sends generation-2 menus and
    /// pages to builds that say so, so V1 installs never see them.
    static let navGeneration = 2

    /// Each generation reads its own page rules, so a change for one never
    /// reaches phones running the other.
    static let pathConfigurationURL = baseURL.appendingPathComponent("hotwire-native/nav-\(navGeneration)/path-configuration.json")

    /// "CocoScout/1.1.4 (9; nav 2) CocoMenu/bar CocoAuth/1", ahead of Hotwire
    /// Native's own user agent. "CocoMenu/bar": the Coco menu button is in the
    /// top bar, not floating over the page, so the server leaves no room for
    /// it (NativeAppVersion.menu_in_bar?). "CocoAuth/1": this build has its own
    /// sign-in screens (SignInScreen), which the server's JSON steps answer
    /// only for builds that say so (NativeAppVersion.native_sign_in?).
    /// "CocoDoorSound/1": the door scanner beeps on silent and takes the door
    /// page's Sound switch (NativeAppVersion.door_sound?).
    /// "CocoSections/2": a page's Section row opens the phone's own menu and
    /// its button never outlives its screen; earlier builds could leave it
    /// over other pages, so the server gives them the page's sheet
    /// (NativeAppVersion.sections_menu?).
    /// "CocoDoorSaved/1": the app keeps its own copy of each page for working
    /// the door and opens it with no connection (SavedDoor), so the server
    /// lets the page work from its saved guest list
    /// (NativeAppVersion.door_saved_list?).
    /// "CocoDevice/iPad": the app is on an iPad, whose web view says it is a
    /// Mac, so pages say "this iPad" (NativeAppVersion.ipad?).
    @MainActor static let userAgentPrefix: String = {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "0"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "CocoScout/\(version) (\(build); nav \(navGeneration)) CocoMenu/bar CocoAuth/1 CocoDoorSound/1 CocoSections/2 CocoDoorSaved/1"
            + (UIDevice.current.userInterfaceIdiom == .pad ? " CocoDevice/iPad" : "")
    }()

    static func url(_ path: String) -> URL {
        URL(string: path, relativeTo: baseURL)!.absoluteURL
    }

    /// CocoScout pink: Tailwind v4's pink-500, as the website compiles it.
    static let pink = UIColor(red: 0xF6 / 255, green: 0x33 / 255, blue: 0x9A / 255, alpha: 1)

    /// Coustard, the website's title face (bundled; listed in Info.plist's
    /// UIAppFonts). Falls back to the system font if it ever fails to load.
    static func coustard(_ size: CGFloat) -> UIFont {
        if let font = UIFont(name: "Coustard-Regular", size: size) { return font }
        if let name = UIFont.fontNames(forFamilyName: "Coustard").first, let font = UIFont(name: name, size: size) { return font }
        return .systemFont(ofSize: size, weight: .semibold)
    }
}
