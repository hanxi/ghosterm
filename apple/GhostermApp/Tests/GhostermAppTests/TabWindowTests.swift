import AppKit
import GhostermAppModel
import GhostermTerminal
import XCTest
@testable import GhostermApp

@MainActor final class TabWindowTests: XCTestCase {
    func testNavigationChangesKeepLiveHostsProcessesAndKeyboardFocus() throws {
        let f = try TabWindowFixture(); defer { f.close() }
        let window = f.window, content = f.root
        let (first, surface) = try f.shell("First")
        let (second, secondSurface) = try f.shell("Second")
        XCTAssertTrue(f.until { f.views(TerminalHostView.self).count == 2 })
        let firstHost = try f.terminalHost(for: XCTUnwrap(first.activePane))
        let secondHost = try f.terminalHost(for: XCTUnwrap(second.activePane))
        surface.sendCommandLine("printf 'GT_TAB_PID_%s\\n' $$")
        XCTAssertTrue(f.until { surface.readText()?.range(of: "GT_TAB_PID_[0-9]+", options: .regularExpression) != nil })
        let text = try XCTUnwrap(surface.readText())
        let range = try XCTUnwrap(text.range(of: "GT_TAB_PID_[0-9]+", options: .regularExpression))
        let pid = String(text[range]).replacingOccurrences(of: "GT_TAB_PID_", with: "")
        for placement in [TabPlacement.sidebar, .top, .sidebar, .top] {
            f.model.preferences.tabPlacement = placement
            f.model.tabs.activate(first)
            XCTAssertTrue(f.until { firstHost.paneFocused && !secondHost.paneFocused && window.firstResponder === firstHost },
                          "切到第一页时键盘应落在该页终端")
            f.model.tabs.activate(second)
            XCTAssertTrue(f.until { secondHost.paneFocused && !firstHost.paneFocused && window.firstResponder === secondHost },
                          "切到第二页时键盘应落在该页终端")
            XCTAssertTrue(f.window === window && f.root === content, "导航不得替换窗口或根宿主")
            XCTAssertTrue(try f.terminalHost(for: XCTUnwrap(first.activePane)) === firstHost, "布局切换不得重建终端宿主")
            XCTAssertTrue(try f.terminalHost(for: XCTUnwrap(second.activePane)) === secondHost)
            XCTAssertTrue(first.activePane?.surface === surface)
            XCTAssertTrue(second.activePane?.surface === secondSurface)
        }
        surface.sendCommandLine("printf 'GT_TAB_AGAIN_%s\\n' $$")
        XCTAssertTrue(f.until { surface.readText()?.contains("GT_TAB_AGAIN_\(pid)") == true }, "布局切换后仍须为同一 shell PID")
    }

    func testBothNavigationsSelectAndReorderByIdentity() throws {
        let f = try TabWindowFixture(); defer { f.close() }
        let a = TerminalTab(kind: .localFiles), b = TerminalTab(kind: .localFiles), c = TerminalTab(kind: .localFiles)
        for tab in [a, b, c] { tab.title = "Duplicate"; f.model.tabs.add(tab) }
        for placement in TabPlacement.allCases {
            f.model.preferences.tabPlacement = placement; f.settle()
            f.model.tabs.activate(b); f.settle()
            let target = try f.tabView(a.id)
            try f.click(target.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), to: nil))
            XCTAssertEqual(f.model.tabs.activeTabID, a.id, "点击实际标签必须按 UUID 选中（\(placement)）")
            TabDropDelegate.move(c.id, onto: a.id, in: f.model.tabs); f.settle()
            XCTAssertEqual(f.model.tabs.tabs.map(\.id).first, c.id, "重排必须更新同一标签清单")
            let views = try f.model.tabs.tabs.map { tab -> (UUID, CGRect) in
                let view = try f.tabView(tab.id)
                return (tab.id, view.convert(view.bounds, to: nil))
            }
            let ordered = views.sorted { placement == .top ? $0.1.minX < $1.1.minX : $0.1.maxY > $1.1.maxY }
            XCTAssertEqual(ordered.map(\.0), f.model.tabs.tabs.map(\.id), "真实导航顺序必须跟随模型")
            let before = f.model.tabs.tabs.map(\.id)
            TabDropDelegate.move(UUID(), onto: a.id, in: f.model.tabs)
            XCTAssertEqual(f.model.tabs.tabs.map(\.id), before, "失效拖动不得回落到当前标签")
            f.model.tabs.move(a, to: 0)
        }
    }

    func testTopTabBodyAndEmptySpaceRouteToDifferentDragTargets() throws {
        let window = DragRecordingWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 600),
                                         styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                                         backing: .buffered, defer: false)
        let f = try TabWindowFixture(window: window); defer { f.close() }
        f.model.preferences.tabPlacement = .top
        XCTAssertFalse(window.isMovable, "系统标题栏不能自行发起窗口拖动")
        let tab = TerminalTab(kind: .localFiles)
        let other = TerminalTab(kind: .localFiles)
        f.model.tabs.add(tab)
        f.model.tabs.add(other)
        f.settle()

        let hover = try f.tabView(tab.id)
        let body = hover.convert(NSPoint(x: hover.bounds.midX, y: hover.bounds.midY), to: nil)
        let frameView = try XCTUnwrap(f.root.superview)
        let hit = frameView.hitTest(frameView.superview?.convert(body, from: nil) ?? body)
        let source = try XCTUnwrap(hit as? TabDragSourceView.DragView, "标签正文必须命中原生拖动源")
        XCTAssertEqual(source.tabID, tab.id)
        XCTAssertFalse(source.mouseDownCanMoveWindow, "标题栏不能劫持标签拖动")

        let plus = try XCTUnwrap(f.views(NSButton.self).first { $0.identifier?.rawValue == "new-connection" })
        let plusFrame = plus.convert(plus.bounds, to: nil)
        let lastTab = try f.tabView(other.id)
        let tabFrame = lastTab.convert(lastTab.bounds, to: nil)
        let blank = NSPoint(x: (tabFrame.maxX + plusFrame.minX) / 2, y: body.y)
        func send(_ type: NSEvent.EventType, at point: NSPoint) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point,
                                                       modifierFlags: [], timestamp: 0,
                                                       windowNumber: window.windowNumber, context: nil,
                                                       eventNumber: 1, clickCount: 1, pressure: 1))
            NSApp.sendEvent(event)
        }
        try send(.leftMouseDown, at: body)
        XCTAssertNil(window.dragStart, "窗口拖动路由必须放行标签正文")
        try send(.leftMouseUp, at: body)

        // 模拟原生标题栏覆盖可见标签，导致 AppKit 命中其它视图。
        let coveringView = TitleBarHitView(frame: hover.convert(hover.bounds, to: frameView))
        frameView.addSubview(coveringView, positioned: .above, relativeTo: nil)
        defer { coveringView.removeFromSuperview() }
        XCTAssertTrue(frameView.hitTest(frameView.superview?.convert(body, from: nil) ?? body) === coveringView)
        f.model.tabs.activate(other)
        f.settle()
        try send(.leftMouseDown, at: body)
        let jitter = NSPoint(x: body.x + 2, y: body.y)
        try send(.leftMouseDragged, at: jitter)
        try send(.leftMouseUp, at: jitter)
        XCTAssertEqual(f.model.tabs.activeTabID, tab.id, "标题栏覆盖时，标签按下、拖动和抬起仍须交给标签")
        XCTAssertNil(window.dragStart)
        coveringView.removeFromSuperview()

        let target = lastTab.convert(NSPoint(x: lastTab.bounds.midX, y: lastTab.bounds.midY), to: nil)
        let originalFrame = window.frame
        try send(.leftMouseDown, at: body)
        try send(.leftMouseDragged, at: target)
        XCTAssertTrue(f.until {
            guard let moving = try? f.tabView(tab.id) else { return false }
            let center = moving.convert(NSPoint(x: moving.bounds.midX, y: moving.bounds.midY), to: nil)
            return abs(center.x - target.x) < 1
        }, "松手前拖动标签必须随指针移动")
        XCTAssertTrue(f.until {
            guard let displaced = try? f.tabView(other.id) else { return false }
            let center = displaced.convert(NSPoint(x: displaced.bounds.midX, y: displaced.bounds.midY), to: nil)
            return abs(center.x - body.x) < 1
        }, "松手前相邻标签必须滑动让位")
        XCTAssertEqual(f.model.tabs.tabs.map(\.id), [tab.id, other.id], "预览期间保持模型顺序")
        try send(.leftMouseUp, at: NSPoint(x: target.x, y: target.y - 100))
        XCTAssertTrue(f.until {
            guard let moving = try? f.tabView(tab.id), let displaced = try? f.tabView(other.id) else { return false }
            let movingCenter = moving.convert(NSPoint(x: moving.bounds.midX, y: moving.bounds.midY), to: nil)
            let displacedCenter = displaced.convert(NSPoint(x: displaced.bounds.midX, y: displaced.bounds.midY), to: nil)
            return abs(movingCenter.x - body.x) < 1 && abs(displacedCenter.x - target.x) < 1
        }, "移出标签栏松手后必须撤销拖动预览")
        XCTAssertEqual(f.model.tabs.tabs.map(\.id), [tab.id, other.id])

        try send(.leftMouseDown, at: body)
        try send(.leftMouseDragged, at: target)
        try send(.leftMouseUp, at: target)
        XCTAssertEqual(f.model.tabs.tabs.map(\.id), [other.id, tab.id], "实际拖放必须重排顶部标签")
        XCTAssertEqual(window.frame, originalFrame, "拖动顶部标签期间窗口坐标必须保持不变")
        XCTAssertNil(window.dragStart)

        XCTAssertGreaterThan(plusFrame.minX, tabFrame.maxX, "必须采样真实空白")
        try send(.leftMouseDown, at: blank)
        XCTAssertEqual(window.dragStart, blank, "最后一个标签与加号之间的空白必须交给窗口")
    }

    func testCloseButtonConfirmsTheTargetAndKeepsAnEmptyWindow() throws {
        let f = try TabWindowFixture(); defer { f.close() }
        let target = TerminalTab(kind: .sftp(RemoteTarget(pattern: "test", user: "u", host: "example.test", port: 22)))
        let other = TerminalTab(kind: .localFiles)
        target.title = "Duplicate"; other.title = "Duplicate"
        f.model.tabs.add(target); f.model.tabs.add(other)
        for placement in TabPlacement.allCases {
            f.model.preferences.tabPlacement = placement; f.settle()
            let view = try f.tabView(target.id)
            let entered = try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [],
                                                              timestamp: 0, windowNumber: f.window.windowNumber, context: nil,
                                                              eventNumber: 0, trackingNumber: 0, userData: nil))
            view.mouseEntered(with: entered); f.settle()
            let local = NSPoint(x: view.bounds.maxX - 12, y: view.bounds.midY)
            try f.click(view.convert(local, to: nil))
            XCTAssertEqual(f.model.tabs.closeRequest?.id, target.id, "关闭必须询问被点击的标签")
            XCTAssertEqual(f.model.tabs.activeTabID, other.id, "关闭后台标签不能顺便激活它")
            XCTAssertNotNil(f.window.attachedSheet, "目标确认必须在唯一窗口呈现")
            f.model.tabs.cancelClose(); f.settle()
            XCTAssertEqual(f.model.tabs.tabs.count, 2)
        }
        f.model.tabs.requestClose(target)
        f.model.tabs.confirmClose(); f.settle()
        XCTAssertEqual(f.model.tabs.tabs.map(\.id), [other.id])
        f.model.tabs.requestClose(other); f.settle()
        XCTAssertTrue(f.model.tabs.tabs.isEmpty)
        XCTAssertTrue(f.window.isVisible, "最后一页关闭后保留空工作区")
        XCTAssertEqual(f.views(NSButton.self).filter { $0.identifier?.rawValue == "new-connection" }.count, 1)
    }

    func testTmuxSheetStaysOnTheSameWindowAcrossNavigationChanges() throws {
        let f = try TabWindowFixture(); defer { f.close() }
        let first = TerminalTab(kind: .localFiles), second = TerminalTab(kind: .localFiles)
        f.model.tabs.add(first); f.model.tabs.add(second)
        f.model.showTmux(for: .localShell)
        XCTAssertTrue(f.until { f.window.attachedSheet != nil })
        let sheet = try XCTUnwrap(f.window.attachedSheet)
        f.model.tabs.activate(first)
        f.model.preferences.tabPlacement = .top
        f.settle(0.4)
        XCTAssertNotNil(f.model.tmuxChooser, "切换标签不能取消 tmux 操作")
        XCTAssertTrue(f.window.attachedSheet === sheet, "切换布局和标签不重开或迁移 sheet")
    }

    func testWindowCloseUsesTheApplicationExitRoute() throws {
        var requested = 0
        let f = try TabWindowFixture(requestClose: { requested += 1 }); defer { f.close() }
        f.window.performClose(nil)
        XCTAssertEqual(requested, 1, "窗口关闭必须走统一的退出确认入口")
        XCTAssertTrue(f.window.isVisible, "退出裁决前不能先销毁工作区")
    }
}

private final class TitleBarHitView: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) {}
}

private final class DragRecordingWindow: NSWindow {
    private(set) var dragStart: NSPoint?

    override func performDrag(with event: NSEvent) {
        dragStart = event.locationInWindow
    }
}
