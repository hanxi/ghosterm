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
                let workspace = try XCTUnwrap(f.views(WorkspaceHostView.self).first)
                let workspaceFrame = workspace.convert(workspace.bounds, to: nil)
                let windowTop = f.root.convert(f.root.bounds, to: nil).maxY
                let count = { f.views(NSButton.self).filter { $0.identifier?.rawValue == "new-connection" }.count }
                let close = try XCTUnwrap(f.window.standardWindowButton(.closeButton))
                let sidebarTab = placement == .sidebar ? try f.tabView(other.id) : nil
                XCTAssertEqual(count(), placement == .sidebar || visibility == .always ? 1 : 0)
                XCTAssertEqual(close.isHidden, visibility != .always)
                if placement == .top, visibility != .always {
                    XCTAssertEqual(workspaceFrame.maxY, windowTop, accuracy: 1,
                                   "顶部浮动工具栏收起时工作区必须到窗口上缘")
                }

                if visibility == .hover {
                    let tracker = try tracker(f, id: "toolbar-hover")
                    let trigger = tracker.convert(tracker.bounds, to: nil)
                    XCTAssertEqual(trigger.maxY, f.root.convert(f.root.bounds, to: nil).maxY, accuracy: 1)
                    if placement == .top {
                        XCTAssertGreaterThanOrEqual(trigger.height, 40,
                                                    "顶部工具栏应在窗口上缘的一整段范围内响应悬停")
                    } else {
                        XCTAssertEqual(trigger.width, DS.sidebarWidth, accuracy: 1)
                        XCTAssertEqual(trigger.height, WindowChrome.barHeight, accuracy: 1,
                                       "左侧只应由侧栏顶部唤出，侧栏下部不触发")
                        XCTAssertEqual(trigger.minX, f.root.convert(f.root.bounds, to: nil).minX, accuracy: 1)
                    }
                    try enter(tracker, f)
                } else if visibility == .hidden {
                    XCTAssertFalse(f.views(HoverTrackingView.self).contains { $0.identifier?.rawValue == "toolbar-hover" })
                    commands.revealToolbar(nil)
                }

                XCTAssertTrue(f.until { count() == 1 && !close.isHidden }, "工具栏应显示窗口按钮和唯一的新建按钮")
                if placement == .top, visibility != .always {
                    let plus = try XCTUnwrap(f.views(NSButton.self).first { $0.identifier?.rawValue == "new-connection" })
                    XCTAssertTrue(workspaceFrame.intersects(plus.convert(plus.bounds, to: nil)),
                                  "工具栏出现时应覆盖工作区")
                    XCTAssertEqual(workspace.convert(workspace.bounds, to: nil), workspaceFrame)
                }
                XCTAssertEqual(host.convert(host.bounds, to: nil), frame)
                XCTAssertTrue(surface.gridGeometry == grid)
                XCTAssertTrue(f.window.firstResponder === host)
                let target = try f.tabView(other.id)
                if placement == .sidebar {
                    XCTAssertTrue(target === sidebarTab, "左侧工具栏显隐期间应保留同一标签列表")
                }
                try f.click(target.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), to: nil))
                XCTAssertEqual(f.model.tabs.activeTabID, other.id, "悬浮导航仍须命中真正的标签")
                f.model.tabs.activate(tab)

                if visibility == .hover {
                    try exit(tracker(f, id: "toolbar-hover"), f)
                    XCTAssertTrue(f.until { close.isHidden && count() == (placement == .sidebar ? 1 : 0) })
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
        let collapsed = try tracker(f, id: secondTrigger)
        XCTAssertGreaterThan(collapsed.bounds.height, PaneTitleBar.height,
                             "触发区域应一直覆盖胶囊下方")
        try enter(collapsed, f)
        let secondButton = "pane-\(second.id)-split-right"
        XCTAssertTrue(f.until { f.views(PaneActionButton.self).contains { $0.identifier?.rawValue == secondButton } })
        XCTAssertEqual(f.views(PaneActionsHost.self).count, 1)
        let actions = try XCTUnwrap(f.views(PaneActionsHost.self).first)
        XCTAssertTrue(actions.controlsVisible, "未聚焦的窗格也应显示浮层操作")
        let workspace = try XCTUnwrap(f.views(WorkspaceHostView.self).first)
        let secondHost = try XCTUnwrap(workspace.hosts[second.id])
        let paneRect = secondHost.convert(secondHost.bounds, to: nil)
        let label = try XCTUnwrap(f.views(WorkspaceDragSourceView.self, in: secondHost).first)
        let headerRect = label.convert(label.bounds, to: nil).union(actions.convert(actions.bounds, to: nil))
        XCTAssertLessThanOrEqual(headerRect.width, 176, "标题和操作应在紧凑的胶囊内")
        XCTAssertGreaterThan(headerRect.minX, paneRect.minX + 24,
                             "标题和操作应在窗格右上角集中，不应横跨整行")
        XCTAssertLessThan(paneRect.maxX - headerRect.maxX, 32)
        XCTAssertLessThan(paneRect.maxY - headerRect.maxY, 32)
        XCTAssertEqual(tab.activeWorkspacePaneID, first.id)
        XCTAssertTrue(surface.gridGeometry == grid)
        let expanded = try tracker(f, id: secondTrigger)
        XCTAssertEqual(expanded.bounds, collapsed.bounds)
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
        XCTAssertEqual(hiddenBounds.height, bounds.height - PaneTitleBar.hiddenHandleHeight, accuracy: 1)
        XCTAssertTrue(f.window.firstResponder === host)
    }

    func testPaneHeaderCanRevealAfterLeavingToolbarWithoutAnotherEntry() throws {
        let f = try TabWindowFixture()
        defer { f.close() }
        f.model.preferences.tabPlacement = .top
        f.model.preferences.toolbarVisibility = .hover
        f.model.preferences.paneHeaderVisibility = .hover
        let (tab, _) = try f.shell("Hover handoff")
        let paneID = try XCTUnwrap(tab.activeWorkspacePaneID)
        f.settle()

        let paneTrackerID = "pane-header-hover-\(paneID)"
        let paneTracker = try tracker(f, id: paneTrackerID)
        XCTAssertLessThan(try tracker(f, id: "toolbar-hover").bounds.height, 16,
                          "同时开启悬停时应让出窗格上沿的胶囊入口")
        try enter(tracker(f, id: "toolbar-hover"), f)
        XCTAssertTrue(f.until { f.views(NSButton.self).contains { $0.identifier?.rawValue == "new-connection" } })
        XCTAssertGreaterThanOrEqual(try tracker(f, id: "toolbar-hover").bounds.height, 38,
                                   "工具栏浮出后整个工具栏都应保持可操作")
        XCTAssertTrue(try tracker(f, id: paneTrackerID) === paneTracker,
                      "工具栏展开时应保留窗格的原有悬停区域")

        try enter(paneTracker, f)
        f.settle()
        XCTAssertTrue(f.views(PaneActionsHost.self).isEmpty, "工具栏应优先盖住重叠区域内的窗格标题")
        try exit(tracker(f, id: "toolbar-hover"), f)
        XCTAssertTrue(f.until { f.views(PaneActionsHost.self).count == 1 },
                      "离开工具栏后应显示指针下的窗格标题")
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
