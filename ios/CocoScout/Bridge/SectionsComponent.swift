import HotwireNative
import UIKit
import WebKit

/// A page's Section row opens the phone's own menu (Tim, 2026-11-20), in
/// place of the page's slide-up sheet. The web half
/// (bridge/sections_controller.js) says where the row is on the page and
/// what the sections are; we lay a clear button over the row, inside the web
/// view's scroll view so it moves with the page, and its menu is the
/// sections under their headings. A pick goes back to the page, which opens
/// that section exactly as the sheet's row would.
///
/// Every screen shares one web view, so a button left in its scroll view sits
/// over every page shown after. One was: jumping from a contract to another
/// area through the Coco menu throws the contract's screen away without
/// telling its components, and its Section button then opened the contract's
/// sections from Ticketing, Settle up and the rest (Tim, 2026-11-28). Now
/// the button belongs to its screen (SectionButton): it takes no tap unless
/// that screen is the one showing the web view, and a screen that takes the
/// web view clears any that aren't its own. Builds with this say
/// "CocoSections/2"; the server keeps the page's sheet for earlier iPhone
/// builds (NativeAppVersion.sections_menu?).
final class SectionsComponent: BridgeComponent {
    nonisolated override class var name: String { "sections" }

    private var button: SectionButton?

    override func onReceive(message: Message) {
        switch message.event {
        case "connect":
            guard let data: MessageData = message.data() else { return }
            place(data)
        case "disconnect":
            remove()
        default:
            break
        }
    }

    // Hidden while another screen is over ours. These two aren't called on a
    // screen that has already lost the web view, so they are a nicety, not
    // what keeps the button off other pages: SectionButton is.
    override func onViewWillDisappear() {
        button?.isHidden = true
    }

    override func onViewDidAppear() {
        button?.isHidden = false
    }

    private var screen: HotwireWebViewController? {
        delegate?.destination as? HotwireWebViewController
    }

    private var scrollView: UIScrollView? {
        screen?.visitableView.webView?.scrollView
    }

    private func place(_ data: MessageData) {
        guard let scrollView, data.rect.width > 0, data.rect.height > 0 else { return remove() }

        SectionButton.clear(from: scrollView, keeping: screen)
        let button = self.button ?? SectionButton(type: .custom)
        button.screen = screen
        if button.superview !== scrollView {
            button.removeFromSuperview()
            scrollView.addSubview(button)
        }
        // The page's own row shows through; ours only takes the tap.
        button.backgroundColor = .clear
        button.layer.cornerRadius = 8
        button.showsMenuAsPrimaryAction = true
        button.frame = CGRect(x: data.rect.x, y: data.rect.y, width: data.rect.width, height: data.rect.height)
        button.menu = menu(data.groups)
        button.accessibilityLabel = "Section: \(data.groups.flatMap(\.items).first(where: \.selected)?.title ?? "")"
        button.accessibilityHint = "Opens the list of sections"
        self.button = button
    }

    private func remove() {
        button?.removeFromSuperview()
        button = nil
        SectionButton.clear(from: scrollView, keeping: screen)
    }

    private func menu(_ groups: [SectionGroup]) -> UIMenu {
        UIMenu(children: groups.map { group in
            UIMenu(title: group.title, options: .displayInline, children: group.items.map { item in
                UIAction(title: item.title,
                         image: item.locked ? UIImage(systemName: "lock") : nil,
                         attributes: item.danger ? .destructive : [],
                         state: item.selected ? .on : .off) { [weak self] _ in
                    guard let self else { return }
                    Task { _ = try? await self.reply(to: "connect", with: Pick(index: item.index)) }
                }
            })
        })
    }
}

/// The clear button over a page's Section row. It knows the screen it was
/// made for, and is dead without it: no taps once that screen is gone or
/// isn't the one showing the web view.
final class SectionButton: UIButton {
    weak var screen: HotwireWebViewController?

    private var live: Bool {
        guard let screen, let scrollView = superview as? UIScrollView else { return false }
        return screen.visitableView.webView?.scrollView === scrollView
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        live && super.point(inside: point, with: event)
    }

    /// Takes every Section button that isn't this screen's out of the web
    /// view. A screen calls it when it is given the web view
    /// (WebViewController), and the component whenever it places or removes
    /// its own.
    static func clear(from scrollView: UIScrollView?, keeping screen: HotwireWebViewController?) {
        scrollView?.subviews.compactMap { $0 as? SectionButton }
            .filter { $0.screen == nil || $0.screen !== screen }
            .forEach { $0.removeFromSuperview() }
    }
}

private struct MessageData: Decodable {
    let rect: Rect
    let groups: [SectionGroup]
}

private struct Rect: Decodable {
    let x: CGFloat
    let y: CGFloat
    let width: CGFloat
    let height: CGFloat
}

private struct SectionGroup: Decodable {
    let title: String
    let items: [SectionItem]
}

private struct SectionItem: Decodable {
    let index: Int
    let title: String
    let selected: Bool
    let danger: Bool
    let locked: Bool
}

private struct Pick: Encodable {
    let index: Int
}
