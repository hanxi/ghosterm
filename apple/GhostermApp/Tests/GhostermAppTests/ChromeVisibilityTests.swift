import AppKit
import GhostermAppModel
import GhostermTerminal
import XCTest
@testable import GhostermApp

@MainActor final class ChromeVisibilityTests: XCTestCase {
    func testToolbarModesKeepTheLiveGridStableDuringReveal() throws {
        let f = try TabWindowFixture()
        defer { f.close() }
        f.model.preferences.paneHeaderVisibility = .hidden
        let (tab, surface) = try f.shell("Toolbar")
        XCTAssertTrue(f.until { !f.views(TerminalHostView.self).isEmpty })
        let host = try f.terminalHost(for: XCTUnwrap(tab.activePane))
        let commands = AppCommands(model: f.model)
        let other = TerminalTab(kind: .localFiles)
        f.model.tabs.add(other)
        f.model.tabs.activate(tab)

        for placement in TabPlacement.allCases {
            f.model.preferences.tabPlacement = placement
            for visibility in ChromeVisibility.allCases {
                f.model.preferences.toolbarVisibility = visibility
                f.settle()
                let grid = surface.gridGeometry
                XCTAssertGreaterThan(grid.cols, 0)
                let frame = host.convert(host.bounds, to: nil)
                let count = { f.views(NSButton.self).filter { $0.identifier?.rawValue == "new-connection" }.count }
                XCTAssertEqual(count(), visibility == .always ? 1 : 0)

                if visibility == .hover {
                    let tracker = try tracker(f, id: "toolbar-hover")
                    let trigger = tracker.convert(tracker.bounds, to: nil)
                    if placement == .top {
                        XCTAssertEqual(trigger.height, ChromeHoverRegion.edgeDepth, accuracy: 1)
                        XCTAssertEqual(trigger.maxY, f.root.convert(f.root.bounds, to: nil).maxY, accuracy: 1)
                    } else {
                        XCTAssertEqual(trigger.width, ChromeHoverRegion.edgeDepth, accuracy: 1)
                        XCTAssertEqual(trigger.minX, f.root.convert(f.root.bounds, to: nil).minX, accuracy: 1)
                    }
                    try enter(tracker, f)
                } else if visibility == .hidden {
                    XCTAssertFalse(f.views(HoverTrackingView.self).contains { $0.identifier?.rawValue == "toolbar-hover" })
                    commands.revealToolbar(nil)
                }

                XCTAssertTrue(f.until { count() == 1 }, "工具栏应显示唯一的新建按钮")
                XCTAssertEqual(host.convert(host.bounds, to: nil), frame)
                XCTAssertTrue(surface.gridGeometry == grid)
                XCTAssertTrue(f.window.firstResponder === host)
                let target = try f.tabView(other.id)
                try f.click(target.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), to: nil))
                XCTAssertEqual(f.model.tabs.activeTabID, other.id, "悬浮导航仍须命中真正的标签")
                f.model.tabs.activate(tab)

                if visibility == .hover {
                    try exit(tracker(f, id: "toolbar-hover"), f)
                    XCTAssertTrue(f.until { count() == 0 })
                    XCTAssertTrue(surface.gridGeometry == grid)
                }
            }
        }
    }

    func testPaneHoverAndMenuRevealOnlyTheTargetWithoutResizing() throws {
        let f = try TabWindowFixture()
        defer { f.close() }
        f.model.preferences.paneHeaderVisibility = .hover
        let (tab, surface) = try f.shell("Pane")
        let first = try XCTUnwrap(tab.activePane)
        let second = TerminalPane()
        tab.split(axis: .horizontal, with: second)
        tab.activeWorkspacePaneID = first.id
        f.settle()
        let host = try f.terminalHost(for: first)
        let grid = surface.gridGeometry
        XCTAssertGreaterThan(grid.cols, 0)
        let bounds = host.bounds
        XCTAssertTrue(f.views(PaneActionsHost.self).isEmpty)

        let secondTrigger = "pane-header-hover-\(second.id)"
        try enter(tracker(f, id: secondTrigger), f)
        let secondButton = "pane-\(second.id)-split-right"
        XCTAssertTrue(f.until { f.views(PaneActionButton.self).contains { $0.identifier?.rawValue == secondButton } })
        XCTAssertEqual(f.views(PaneActionsHost.self).count, 1)
        XCTAssertEqual(tab.activeWorkspacePaneID, first.id)
        XCTAssertTrue(surface.gridGeometry == grid)
        let expanded = try tracker(f, id: secondTrigger)
        XCTAssertEqual(expanded.bounds.height, PaneTitleBar.height, accuracy: 1)
        try exit(expanded, f)
        XCTAssertTrue(f.until { f.views(PaneActionsHost.self).isEmpty })

        f.model.preferences.paneHeaderVisibility = .hidden
        f.settle()
        let hiddenGrid = surface.gridGeometry
        let hiddenBounds = host.bounds
        let commands = AppCommands(model: f.model)
        commands.revealPaneHeader(nil)
        let firstButton = "pane-\(first.id)-split-right"
        XCTAssertTrue(f.until { f.views(PaneActionButton.self).contains { $0.identifier?.rawValue == firstButton } })
        XCTAssertEqual(f.views(PaneActionsHost.self).count, 1)
        XCTAssertTrue(surface.gridGeometry == hiddenGrid)
        XCTAssertEqual(host.bounds, hiddenBounds)
        XCTAssertEqual(hiddenBounds.height, bounds.height - ChromeHoverRegion.edgeDepth, accuracy: 1)
        XCTAssertTrue(f.window.firstResponder === host)
    }

    private func tracker(_ f: TabWindowFixture, id: String) throws -> HoverTrackingView {
        let view = try XCTUnwrap(f.views(HoverTrackingView.self).first { $0.identifier?.rawValue == id })
        XCTAssertTrue(view.trackingAreas.contains { $0.options.contains(.activeInKeyWindow) })
        return view
    }

    private func enter(_ view: HoverTrackingView, _ f: TabWindowFixture) throws {
        view.mouseEntered(with: try event(.mouseEntered, f))
    }

    private func exit(_ view: HoverTrackingView, _ f: TabWindowFixture) throws {
        view.mouseExited(with: try event(.mouseExited, f))
    }

    private func event(_ type: NSEvent.EventType, _ f: TabWindowFixture) throws -> NSEvent {
        try XCTUnwrap(NSEvent.enterExitEvent(with: type, location: .zero, modifierFlags: [],
                                            timestamp: 0, windowNumber: f.window.windowNumber,
                                            context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
    }
}
