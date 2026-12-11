import HotwireNative
import SafariServices
import UIKit
import WebKit

/// A page for working the door, opened from the iPhone's own copy
/// (SavedDoor) when the page can't load. It is shown over everything with
/// Done, in a web view of its own, at the page's own address: the page's
/// saved guest list, its actions waiting to be sent, and its requests are the
/// live page's, so it works from the saved list with no connection and goes
/// back to working live by itself once the connection is back.
///
/// The app's own camera scans here as on the live page (DoorScannerComponent,
/// the only bridge component this web view registers). A link on the page
/// closes the copy and opens in the app as usual.
final class SavedDoorViewController: UIViewController, BridgeDestination, WKNavigationDelegate {
    private let entry: SavedDoor.Entry
    private let html: String
    private lazy var webView: WKWebView = Hotwire.config.makeWebView()
    private lazy var bridgeDelegate = BridgeDelegate(location: entry.url.absoluteString,
                                                     destination: self,
                                                     componentTypes: [DoorScannerComponent.self])
    private var loaded = false

    /// Shows the copy over whatever is on screen.
    static func open(_ entry: SavedDoor.Entry, from presenter: UIViewController) {
        guard let html = SavedDoor.shared.html(for: entry) else { return }
        let navigation = UINavigationController(rootViewController: SavedDoorViewController(entry: entry, html: html))
        navigation.modalPresentationStyle = .fullScreen
        presenter.present(navigation, animated: true)
    }

    private init(entry: SavedDoor.Entry, html: String) {
        self.entry = entry
        self.html = html
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        navigationItem.title = "Work the door"
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })

        webView.navigationDelegate = self
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        // A link the page's Turbo would follow inside this web view goes to
        // the app instead (decidePolicyFor, below).
        let followLinks = "document.addEventListener('turbo:click', (event) => event.preventDefault(), true)"
        webView.configuration.userContentController.addUserScript(
            WKUserScript(source: followLinks, injectionTime: .atDocumentStart, forMainFrameOnly: true))

        bridgeDelegate.webViewDidBecomeActive(webView)
        webView.loadHTMLString(html, baseURL: entry.url)
        bridgeDelegate.onViewDidLoad()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        bridgeDelegate.onViewWillAppear()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        bridgeDelegate.onViewDidAppear()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        bridgeDelegate.onViewWillDisappear()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        bridgeDelegate.onViewDidDisappear()
        // Done closes the copy for good (a sheet over it, such as the
        // scanner, doesn't).
        if isBeingDismissed || navigationController?.isBeingDismissed == true {
            bridgeDelegate.webViewDidBecomeDeactivated()
        }
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        // The copy itself, and anything the page loads in a frame.
        guard action.targetFrame?.isMainFrame != false else { return .allow }
        if !loaded {
            loaded = true
            return .allow
        }
        guard let url = action.request.url else { return .cancel }
        if url.host == AppConfig.baseURL.host {
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            components?.scheme = nil
            components?.host = nil
            components?.port = nil
            let path = components?.string ?? "/my"
            dismiss(animated: true) { AppShell.shared.open(path: path) }
        } else if ["http", "https"].contains(url.scheme) {
            present(SFSafariViewController(url: url), animated: true)
        } else {
            await UIApplication.shared.open(url)
        }
        return .cancel
    }
}
