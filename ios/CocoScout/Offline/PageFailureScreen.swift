import HotwireNative
import SwiftUI

/// What a page shows when it can't load, in place of Hotwire Native's own
/// "Error loading page" and the raw reason under it (Tim, 2026-12-03: "show
/// when the app is offline better than just with the error message. Perhaps
/// with coco on it").
///
/// Offline (the iPhone has no connection, or the load failed for want of
/// one): Coco, "Your iPhone is offline", and Try again. The page also loads
/// by itself as soon as the connection is back (Connectivity).
///
/// Online, and the page still didn't load (CocoScout couldn't be reached,
/// took too long, or answered with an error): the same screen with words
/// that say so, and never that the iPhone is offline. It only loads again
/// from Try again.
///
/// Coco is the card size (Tim's rule): exactly as wide as the white card she
/// rises behind, cut through her shirt as on Welcome back (SignInScreen).
/// Where there's no room for her (a page in a short sheet), she steps off
/// and the card stands alone.
///
/// Working the door with no connection: when the page didn't load for want
/// of a connection (or CocoScout couldn't be reached), the card also offers
/// each page for working the door this iPhone kept tonight (SavedDoor). That
/// is how the door opens with the phone offline, from whatever page the app
/// was trying to show.
///
/// The screen belongs to the page that failed: Hotwire adds it to that
/// page's own view controller, not to the web view every page shares, and
/// WebViewController takes it away when the page renders.
struct PageFailureScreen: ErrorPresentableView {
    let error: HotwireNativeError
    let handler: ErrorPresenter.Handler?

    @ObservedObject private var connectivity = Connectivity.shared
    @ObservedObject private var savedDoor = SavedDoor.shared
    /// Decided when the page failed, then kept up with the connection: a
    /// page that failed for another reason turns into the offline screen if
    /// the iPhone goes offline while it's showing.
    @State private var offline: Bool
    /// Only the screen in front loads itself again: Hotwire's retry reloads
    /// whichever page is on top. A page behind another is visited again by
    /// Hotwire when it comes back in front.
    @State private var inFront = false

    init(error: HotwireNativeError, handler: ErrorPresenter.Handler?) {
        self.error = error
        self.handler = handler
        _offline = State(initialValue: Self.wasOffline(error) || !Connectivity.shared.isOnline)
    }

    var body: some View {
        GeometryReader { geometry in
            let cardWidth = min(geometry.size.width - 40, 420)
            let imageHeight = cardWidth * 768 / 721
            let showing = cardWidth * 260 / 350
            ViewThatFits(in: .vertical) {
                VStack(spacing: -(imageHeight - showing)) {
                    Image("LaunchLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: cardWidth, height: imageHeight)
                        .accessibilityLabel("Coco, the CocoScout cat")
                    card
                }
                card
            }
            .frame(width: cardWidth)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.vertical, 16)
        .background(Color.white.ignoresSafeArea())
        .onAppear { inFront = true }
        .onDisappear { inFront = false }
        .onChange(of: connectivity.isOnline) { _, online in
            if !online {
                offline = true
            } else if offline, inFront {
                // Back online: the page loads by itself.
                handler?()
            }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(words.title)
                    .font(Font(AppConfig.coustard(26)))
                    .foregroundStyle(Tailwind.gray900)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(words.message)
                    .font(.system(size: 16))
                    .foregroundStyle(Tailwind.gray500)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let handler {
                Button("Try again") { handler() }
                    .buttonStyle(SharedButtonStyle(variant: .primary, size: .large, fullWidth: true))
            }
            if offersSavedDoor {
                savedDoorCopies
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 22).fill(.white).shadow(color: .black.opacity(0.14), radius: 18, y: 8))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Tailwind.gray200, lineWidth: 1))
    }

    // MARK: Working the door with no connection

    private var offersSavedDoor: Bool {
        guard !savedDoor.entries.isEmpty else { return false }
        if offline { return true }
        if case .web = error { return true }
        return false
    }

    private var savedDoorCopies: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider().padding(.vertical, 2)
            Text("Working the door tonight?")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Tailwind.gray900)
            Text("This \(AppConfig.deviceName) kept a copy of each page for working the door it opened tonight. It works with no connection and sends everything to CocoScout once the connection is back.")
                .font(.system(size: 15))
                .foregroundStyle(Tailwind.gray500)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(savedDoor.entries) { entry in
                Button("Work the door for \(entry.title)") {
                    SavedDoorViewController.open(entry, from: AppShell.shared.topViewController())
                }
                .buttonStyle(SharedButtonStyle(variant: .secondary, size: .large, fullWidth: true))
                .lineLimit(2)
            }
        }
    }

    // MARK: The words

    private var words: (title: String, message: String) {
        if offline {
            return ("Your \(AppConfig.deviceName) is offline", "This page will load by itself as soon as the connection is back.")
        }
        switch error {
        case .web(let web) where web.isTimeout:
            return ("This page didn't load", "CocoScout took too long to answer. Please try again in a moment.")
        case .web:
            return ("This page didn't load", "CocoScout couldn't be reached. Please try again in a moment.")
        case .http(let http) where [404, 410].contains(http.statusCode):
            return ("This page couldn't be found", "It may have been moved or removed.")
        case .http(let http) where http.statusCode >= 500:
            return ("Something went wrong", "CocoScout ran into a problem loading this page. Please try again in a moment.")
        case .http, .load:
            return ("This page didn't load", "CocoScout couldn't open this page. Please try again in a moment.")
        }
    }

    /// The load itself failed for want of a connection.
    private static func wasOffline(_ error: HotwireNativeError) -> Bool {
        if case .web(let web) = error { return web.isOffline }
        return false
    }
}
