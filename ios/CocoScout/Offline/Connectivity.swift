import Combine
import Foundation
import Network
import notify

/// Whether the iPhone has any way onto the internet (Wi-Fi or cellular), as
/// iOS reports it. A page that fails to load while this says no gets the
/// offline screen (PageFailureScreen), which loads the page again by itself
/// the moment this says yes. It says nothing about CocoScout's own servers:
/// a page that fails while the iPhone is online gets a different message.
///
/// The Simulator shares this Mac's network, so it can't go offline by
/// itself. Debug builds can be told to act offline, to see the screen:
///
///     xcrun simctl launch booted com.cocoscout.app -Offline YES
///     xcrun simctl spawn booted notifyutil -p com.cocoscout.app.debug.online
///     xcrun simctl spawn booted notifyutil -p com.cocoscout.app.debug.offline
final class Connectivity: ObservableObject {
    static let shared = Connectivity()

    @Published private(set) var isOnline = true

    private let monitor = NWPathMonitor()
    private var pathOnline = true
    /// Debug builds only: act offline (or online) whatever iOS says.
    private var pretendOffline: Bool?
    private var started = false

    /// Once for the app: a scene that connects again must not start it twice.
    func start() {
        guard !started else { return }
        started = true
        monitor.pathUpdateHandler = { path in
            let online = path.status == .satisfied
            Task { @MainActor in
                Connectivity.shared.pathOnline = online
                Connectivity.shared.settle()
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.cocoscout.app.connectivity"))

        #if DEBUG
        if UserDefaults.standard.bool(forKey: "Offline") { pretendOffline = true }
        var token: Int32 = 0
        notify_register_dispatch("com.cocoscout.app.debug.offline", &token, .main) { _ in
            MainActor.assumeIsolated {
                Connectivity.shared.pretendOffline = true
                Connectivity.shared.settle()
            }
        }
        notify_register_dispatch("com.cocoscout.app.debug.online", &token, .main) { _ in
            MainActor.assumeIsolated {
                Connectivity.shared.pretendOffline = nil
                Connectivity.shared.settle()
            }
        }
        settle()
        #endif
    }

    private func settle() {
        let online = pretendOffline.map { !$0 } ?? pathOnline
        if online != isOnline { isOnline = online }
    }
}
