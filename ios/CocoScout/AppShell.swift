import HotwireNative
import SafariServices
import UIKit
import UserNotifications
import WebKit

/// One menu tile as the server describes it (NativeAppHelper#native_menu):
/// icon is an SF Symbol name; badge is a count; subtitle is a second line
/// (the Door's bar says which show and when).
struct MenuItem: Codable, Equatable, Identifiable {
    let id: String
    let title: String
    let path: String
    let icon: String
    var badge: Int?
    var subtitle: String?
}

/// Who's signed in, for the menu's pink card (NativeAppHelper#native_person).
struct MenuPerson: Codable, Equatable {
    let name: String
    let email: String
    let initials: String
    let headshotPath: String?

    enum CodingKeys: String, CodingKey {
        case name, email, initials
        case headshotPath = "headshot_path"
    }

    var headshotURL: URL? { headshotPath.map { AppConfig.url($0) } }
}

/// The app's frame around the web pages: one screen, no tab bar, and Coco in
/// the top bar of every page (WebViewController), opening the menu. Picking from the
/// menu replaces the screen (with iOS's cross-fade). The server sends the menu
/// on every page load (MenuComponent); an empty menu means signed out, and
/// the app shows its own sign-in screens over everything (SignInScreen),
/// without Coco.
@MainActor
final class AppShell {
    static let shared = AppShell()

    let tabBarController = HotwireTabBarController(lazyLoadTabs: true)
    private(set) var menu: [MenuItem] = []
    private(set) var person: MenuPerson?
    /// The V1.1 menu (NativeAppHelper#native_nav): last time's from the cache
    /// at launch, then the one each page sends.
    private(set) var nav: NavData?
    /// The button was tapped before any page had sent a V1.1 menu (the first
    /// launch after upgrading from V1): the sheet opens as soon as one lands.
    private var menuWanted = false
    private var loadedSignedIn: Bool?
    /// Someone is signed in: every page's top bar shows Coco (WebViewController).
    var signedIn: Bool { !menu.isEmpty }

    private static let menuKey = "AppShell.menu"
    private static let personKey = "AppShell.person"
    private static let navKey = "AppShell.nav"

    /// Starts with last time's menu, so Coco is there right away for
    /// someone still signed in, and last time's V1.1 menu, so the first tap
    /// draws it. It used to start without `nav`, so a tap before the first
    /// page's message opened the V1 tiles, with no production mode (Tim,
    /// 2026-11-02). The page's own message corrects the picture within a second.
    func start() {
        menu = Self.cached([MenuItem].self, Self.menuKey) ?? []
        person = Self.cached(MenuPerson.self, Self.personKey)
        nav = menu.isEmpty ? nil : Self.cached(NavData.self, Self.navKey)
        rebuild()
        if let path = pendingPath {
            pendingPath = nil
            open(path: path)
        }
    }

    /// A tapped notification's page, on top of whatever's showing. One that
    /// launched the app waits for the screen to be built.
    private var pendingPath: String?

    func open(path: String) {
        // Signed out, the sign-in screens are over everything: the page opens
        // once someone has signed in (didSignIn), and the landing says what's
        // waiting. The two links that never need an account (claiming an open
        // role, and "can't make it") open in a browser sheet over it instead.
        guard loadedSignedIn == true else {
            if loadedSignedIn == false, Self.worksSignedOut(path) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    guard let self else { return }
                    self.topViewController().present(SFSafariViewController(url: AppConfig.url(path)), animated: true)
                }
                return
            }
            pendingPath = path
            signInScreen?.model.waiting = Self.waitingWords(for: path)
            return
        }
        tabBarController.dismiss(animated: false)
        tabBarController.activeNavigator.route(AppConfig.url(path))
    }

    /// page: the address of the page that sent the menu.
    func update(menu newMenu: [MenuItem], person newPerson: MenuPerson?, page: String? = nil) {
        menu = newMenu
        person = newPerson
        // Without badges or the Door (it comes and goes with tonight's shows).
        Self.cache(newMenu.filter { $0.id != "door" }.map { MenuItem(id: $0.id, title: $0.title, path: $0.path, icon: $0.icon) },
                   Self.menuKey)
        Self.cache(newPerson, Self.personKey)
        // Signed out: the next person's first tap must never see this one's menu.
        if newMenu.isEmpty {
            nav = nil
            menuWanted = false
            Self.cache(nil as NavData?, Self.navKey)
            // Nor open this one's door with no connection.
            SavedDoor.shared.forgetAll()
        }
        // The app icon shows unread messages, as the notifications set it.
        let unread = newMenu.first { $0.id == "messages" }?.badge ?? 0
        Task { try? await UNUserNotificationCenter.current().setBadgeCount(unread) }
        // Signing in or out starts the screen afresh; otherwise only the badge changes.
        if !newMenu.isEmpty != loadedSignedIn {
            rebuild()
            // Just signed in from an email link (an invitation, a sign-up):
            // the server sent them on to that link's page, so stay there
            // rather than starting over on My Calendar.
            if !newMenu.isEmpty, let path = Self.pageAfterSignIn(page) {
                open(path: path)
            }
        }
    }

    // MARK: The V1.1 menu

    /// Every page sends it (MenuComponent). The menu sheet and the nav bar's
    /// Messages and Notifications icons follow it; Coco carries no badge
    /// (Tim, 2026-10-20); the app icon counts unread messages and
    /// notifications.
    func update(nav newNav: NavData?) {
        guard let newNav else { return }
        nav = newNav
        // Cached without the counts and the Door (it comes and goes with
        // tonight's shows), as `menu` is cached without its badges.
        Self.cache(newNav.forCache, Self.navKey)
        let unread = newNav.icons.messages.count + newNav.icons.notifications.count
        Task { try? await UNUserNotificationCenter.current().setBadgeCount(unread) }
        NotificationCenter.default.post(name: .cocoNavChanged, object: newNav)
        if menuWanted {
            menuWanted = false
            showMenu()
        }
    }

    // MARK: Tap to Pay on iPhone

    /// Who can sell with Tap to Pay on iPhone, with every menu: warm it up
    /// (Apple 1.5), and show Apple's awareness screen once (Apple 3.1, 3.2).
    func update(tapToPay info: TapToPayInfo?) {
        TapToPaySetup.shared.update(info: info)
        guard let info else { return }
        // Let the page settle first, and never over a sheet already showing.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            guard self.tabBarController.presentedViewController == nil else { return }
            TapToPaySplash.showIfNeeded(info, over: self.tabBarController) { [weak self] path in self?.open(path: path) }
        }
    }

    // MARK: The menu

    /// Always the V1.1 sheet. Without a `nav` yet (only the first launch
    /// after upgrading from V1, before the first page's message) it opens
    /// when one lands, rather than drawing the V1 tiles. MenuViewController
    /// stays for V1 installs, which never get a `nav`.
    func showMenu() {
        guard !menu.isEmpty else { return }
        guard let nav else {
            menuWanted = true
            return
        }
        let top = topViewController()
        guard top.presentedViewController == nil, !(top is NavMenuViewController) else { return }
        let sheet = NavMenuViewController(nav: nav, person: person, onOpen: { [weak self] path in
            self?.tabBarController.dismiss(animated: true) { self?.openFromMenu(AppConfig.url(path)) }
        }, onSignOut: { [weak self] in
            self?.tabBarController.dismiss(animated: true) { self?.tabBarController.activeNavigator.route(AppConfig.url("/signout")) }
        })
        top.present(sheet, animated: true)
    }

    private func handle(_ action: MenuViewController.Action) {
        tabBarController.dismiss(animated: true) {
            switch action {
            case .open(let item):
                self.replaceScreen(with: AppConfig.url(item.path))
            case .signOut:
                self.tabBarController.activeNavigator.route(AppConfig.url("/signout"))
            }
        }
    }

    /// A page the path configuration shows as a sheet (the organization
    /// menu) slides up over the screen; any other becomes the whole screen.
    private func openFromMenu(_ url: URL) {
        if Hotwire.config.pathConfiguration.properties(for: url)["context"] as? String == "modal" {
            tabBarController.activeNavigator.route(url)
        } else {
            replaceScreen(with: url)
        }
    }

    /// The picked page becomes the whole screen (no back button), with iOS's
    /// cross-fade.
    private func replaceScreen(with url: URL) {
        var properties = Hotwire.config.pathConfiguration.properties(for: url)
        properties["presentation"] = "replace_root"
        tabBarController.activeNavigator.route(VisitProposal(url: url, options: VisitOptions(action: .advance), properties: properties))
    }

    // MARK: Building the frame

    private func rebuild() {
        let signedIn = !menu.isEmpty
        load(url: AppConfig.url("/start"), signedIn: signedIn)
        if signedIn {
            hideSignIn()
        } else {
            showSignIn()
        }
    }

    private func load(url: URL, signedIn: Bool) {
        loadedSignedIn = signedIn
        // /my sends a signed-out person to sign in; signing in sends the menu.
        tabBarController.load([HotwireTab(id: signedIn ? "main" : "start", title: "CocoScout", image: nil, url: url)])
        if #available(iOS 18.0, *) {
            tabBarController.isTabBarHidden = true
        } else {
            tabBarController.tabBar.isHidden = true
        }
    }

    // MARK: Signing in

    private var signInScreen: SignInViewController?

    /// The app's own sign-in screens over everything. Shown after the window
    /// is up: start() runs before there's a window to present from.
    private func showSignIn() {
        guard signInScreen == nil else { return }
        let screen = SignInViewController { [weak self] landing in self?.didSignIn(landing: landing) }
        screen.model.waiting = pendingPath.map(Self.waitingWords(for:))
        signInScreen = screen
        // The launch screen stays up until the sign-in screen is: presenting
        // waits a turn, and the white page behind would otherwise show for a
        // frame between them (Tim, 2026-11-23).
        let uncover = LaunchBackdrop.cover(tabBarController)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.signInScreen === screen else { return uncover() }
            self.tabBarController.dismiss(animated: false) {
                self.tabBarController.present(screen, animated: false) { uncover() }
            }
        }
    }

    private func hideSignIn() {
        guard let screen = signInScreen else { return }
        signInScreen = nil
        screen.dismiss(animated: true)
    }

    /// The sign-in screens started the web view's session: load where the
    /// server sent them, signed in, without waiting for the first page's menu
    /// to rebuild the screen a second time. A link that came in while signed
    /// out opens on top.
    func didSignIn(landing: URL) {
        let account = signInScreen?.model.justSignedIn
        load(url: landing, signedIn: true)
        hideSignIn()
        if let path = pendingPath {
            pendingPath = nil
            open(path: path)
        }
        // A code or password sign-in: offer Face ID for next time, once the
        // first page is up (PasskeyOffer). Then, or without it, iPhone's
        // "Allow notifications?" (PushRegistrar.askAfterSignIn).
        if let account, PasskeyOffer.shouldOffer(after: account) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self, self.signInScreen == nil else { return }
                var offer: UIViewController?
                offer = PasskeyOffer.controller(for: account) {
                    offer?.dismiss(animated: false) { PushRegistrar.shared.askAfterSignIn() }
                }
                if let offer { self.topViewController().present(offer, animated: false) }
            }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self, self.signInScreen == nil else { return }
                PushRegistrar.shared.askAfterSignIn()
            }
        }
    }

    func topViewController() -> UIViewController {
        var top: UIViewController = tabBarController
        while let presented = top.presentedViewController { top = presented }
        return top
    }

    /// The page sign-in landed on, when it's somewhere other than My
    /// Calendar or the sign-in pages themselves.
    static func pageAfterSignIn(_ page: String?) -> String? {
        guard let page, let url = URL(string: page), url.host == AppConfig.baseURL.host else { return nil }
        let path = url.path
        let home = ["", "/", "/start", "/my", "/my/"]
        let signingIn = ["/welcome", "/signin", "/signup", "/signout", "/password", "/reset"]
        guard !home.contains(path), !signingIn.contains(where: { path.hasPrefix($0) }) else { return nil }
        return url.query.map { "\(path)?\($0)" } ?? path
    }

    /// Links whose pages work without an account (ClaimVacancyController,
    /// VacancyController): the link itself says who it's for.
    static func worksSignedOut(_ path: String) -> Bool {
        path.hasPrefix("/claim/") || path.hasPrefix("/vacancy/")
    }

    /// What a link that came in while signed out is waiting to show, for the
    /// landing: "A message is waiting for you".
    static func waitingWords(for path: String) -> String {
        if path.contains("/messages") { return "A message is waiting for you" }
        if path.hasPrefix("/door") { return "The door is waiting for you" }
        if path.hasPrefix("/manage") { return "Your organization is waiting for you" }
        if path.hasPrefix("/my/payments") { return "Your payments are waiting for you" }
        if path.hasPrefix("/my") { return "Your shows are waiting for you" }
        return "The page you opened is waiting for you"
    }

    static func badgeText(_ count: Int) -> String? {
        count > 0 ? (count > 99 ? "99+" : String(count)) : nil
    }

    private static func cached<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func cache<T: Encodable>(_ value: T?, _ key: String) {
        if let value, let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}
