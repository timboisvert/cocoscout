import Combine
import Foundation
import HotwireNative
import UIKit
import WebKit

/// Working the door with no connection: the iPhone keeps its own copy of
/// each page for working the door it opens, so the page opens again with no
/// connection (Tim, 2026-12-11: 1.5).
///
/// The page itself does the rest (door_controller.js): it keeps the date's
/// guest list and the actions waiting to be sent in the web view's storage,
/// works from them when a request can't reach CocoScout, and sends what it
/// did once it is back. The server turns that on for builds that say
/// "CocoDoorSaved/1" (NativeAppVersion.door_saved_list?).
///
/// Each time a page for working the door renders with a connection
/// (WebViewController), the app fetches the same address again, as the web
/// view would, and keeps what CocoScout sent: the page as it was drawn, not
/// as the page's script has since changed it. Its scripts and styles are
/// cached by the web view itself, a year at a time, so they load with no
/// connection too. A copy is kept for 24 hours: working the door is for
/// tonight only.
///
/// A page that can't load offers each copy kept tonight (PageFailureScreen),
/// and SavedDoorViewController opens it.
@MainActor
final class SavedDoor: ObservableObject {
    static let shared = SavedDoor()

    struct Entry: Codable, Identifiable, Equatable {
        let listingID: Int
        /// The page's full address: the copy is opened at it, so the page's
        /// requests and its saved guest list are the live page's own.
        let url: URL
        let title: String
        let savedAt: Date

        var id: Int { listingID }
    }

    /// Kept tonight, the latest first.
    @Published private(set) var entries: [Entry] = []

    private static let keepFor: TimeInterval = 24 * 60 * 60
    /// The page re-renders on every visit; one fetch a minute is plenty.
    private static let refetchAfter: TimeInterval = 60

    private let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("SavedDoor", isDirectory: true)
    }()

    private var indexFile: URL { folder.appendingPathComponent("index.json") }
    private var fetching = Set<Int>()

    private init() {
        entries = (try? JSONDecoder().decode([Entry].self, from: Data(contentsOf: indexFile))) ?? []
        prune()
    }

    /// The listing a page for working the door shows: /door/123, never the
    /// list of tonight's shows (/door) or a page under one.
    static func listingID(of url: URL) -> Int? {
        let parts = url.path.split(separator: "/")
        guard parts.count == 2, parts[0] == "door" else { return nil }
        return Int(parts[1])
    }

    /// A page for working the door just rendered with a connection.
    func pageRendered(_ url: URL) {
        guard let listingID = Self.listingID(of: url), !fetching.contains(listingID) else { return }
        if let kept = entries.first(where: { $0.listingID == listingID }),
           Date().timeIntervalSince(kept.savedAt) < Self.refetchAfter {
            return
        }
        fetching.insert(listingID)
        Task {
            defer { fetching.remove(listingID) }
            guard let html = try? await fetch(url) else { return }
            save(Entry(listingID: listingID, url: url, title: Self.showTitle(in: html) ?? "Work the door", savedAt: Date()), html: html)
        }
    }

    /// The page as CocoScout sent it, for opening with no connection.
    func html(for entry: Entry) -> String? {
        try? String(contentsOf: file(for: entry.listingID), encoding: .utf8)
    }

    /// Signing out forgets every copy: the next person must never open this
    /// one's door.
    func forgetAll() {
        entries = []
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Private

    /// The show's name, from the page (door/show.html.erb).
    static func showTitle(in html: String) -> String? {
        for attribute in ["data-saved-door-title", "data-bridge--door-scanner-title-value"] {
            guard let start = html.range(of: "\(attribute)=\""),
                  let end = html.range(of: "\"", range: start.upperBound..<html.endIndex) else { continue }
            let title = String(html[start.upperBound..<end.lowerBound])
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&amp;", with: "&")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { return title }
        }
        return nil
    }

    private func fetch(_ url: URL) async throws -> String {
        let configuration = URLSessionConfiguration.ephemeral
        for cookie in await WKWebsiteDataStore.default().httpCookieStore.allCookies() {
            configuration.httpCookieStorage?.setCookie(cookie)
        }
        // The web view's own words, so CocoScout draws the page it drew there.
        configuration.httpAdditionalHeaders = ["User-Agent": Hotwire.config.userAgent]
        configuration.timeoutIntervalForRequest = 20

        let (data, response) = try await URLSession(configuration: configuration).data(from: url)
        // A redirect (signed out, no longer on the door) is not the page.
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.path == url.path, http.mimeType == "text/html",
              let html = String(data: data, encoding: .utf8) else {
            throw URLError(.badServerResponse)
        }
        return html
    }

    private func save(_ entry: Entry, html: String) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try html.write(to: file(for: entry.listingID), atomically: true, encoding: .utf8)
        } catch {
            return
        }
        entries = [entry] + entries.filter { $0.listingID != entry.listingID }
        prune()
    }

    private func prune() {
        let now = Date()
        let (kept, gone) = entries.reduce(into: ([Entry](), [Entry]())) { split, entry in
            if now.timeIntervalSince(entry.savedAt) < Self.keepFor { split.0.append(entry) } else { split.1.append(entry) }
        }
        gone.forEach { try? FileManager.default.removeItem(at: file(for: $0.listingID)) }
        if kept != entries { entries = kept }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(entries).write(to: indexFile, options: .atomic)
    }

    private func file(for listingID: Int) -> URL {
        folder.appendingPathComponent("\(listingID).html")
    }
}
