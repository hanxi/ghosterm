import AppKit
import SwiftUI

struct HoverTracking: NSViewRepresentable {
    @Binding var hovering: Bool
    var identifier: String?
    var keyWindowOnly = false
    func makeNSView(context: Context) -> HoverTrackingView {
        let view = HoverTrackingView()
        view.identifier = identifier.map { NSUserInterfaceItemIdentifier(rawValue: $0) }
        view.keyWindowOnly = keyWindowOnly
        view.changed = { hovering = $0 }
        return view
    }
    func updateNSView(_ view: HoverTrackingView, context: Context) {
        view.identifier = identifier.map { NSUserInterfaceItemIdentifier(rawValue: $0) }
        view.changed = { hovering = $0 }
    }
}

final class HoverTrackingView: NSView {
    var changed: ((Bool) -> Void)?
    var keyWindowOnly = false
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        if keyWindowOnly, let window {
            NotificationCenter.default.addObserver(self, selector: #selector(windowResignedKey(_:)),
                                                   name: NSWindow.didResignKeyNotification, object: window)
        }
    }

    @objc private func windowResignedKey(_: Notification) { changed?(false) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        let activity: NSTrackingArea.Options = keyWindowOnly ? .activeInKeyWindow : .activeAlways
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, activity],
                                       owner: self, userInfo: nil))
    }
    override func mouseEntered(with event: NSEvent) { changed?(true) }
    override func mouseExited(with event: NSEvent) { changed?(false) }
}

