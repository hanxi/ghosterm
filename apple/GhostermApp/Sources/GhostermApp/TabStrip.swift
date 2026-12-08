import GhostermAppModel
import SwiftUI

/// 顶部和侧边读取同一个 TabManager，窗口没有第二份标签列表或选中状态。
struct TabStrip: View {
    @ObservedObject var model: AppModel
    @ObservedObject var tabs: TabManager

    var body: some View {
        NavigationBar {
            Color.clear.frame(width: WindowChrome.trafficLightsWidth, height: 1)
            ScrollViewReader { scroller in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(tabs.tabs) { tab in
                            TabChip(tab: tab, isActive: tab.id == tabs.activeTabID, tabsForDrag: tabs,
                                    selection: ChromePalette(model: model).selection)
                                .id(tab.id)
                                .modifier(TabInteraction(model: model, tabs: tabs, tab: tab, usesDragHandle: false))
                        }
                    }
                    .padding(.vertical, 2)
                    .background(WheelScrollsHorizontally())
                }
                .modifier(NoBounceWhenFits())
                .frame(maxWidth: .infinity)
                .onChange(of: tabs.activeTabID) { id in if let id { scroller.scrollTo(id) } }
                .onAppear { if let id = tabs.activeTabID { scroller.scrollTo(id) } }
            }
            NewConnectionButton(tint: ChromePalette(model: model).foreground).frame(width: DS.controlSize, height: DS.controlSize)
        }
        .background(TitleBarDragMonitor())
        .modifier(ChromeSurface(palette: ChromePalette(model: model)))
    }
}

struct TabChip: View {
    @ObservedObject var tab: TerminalTab
    let isActive: Bool
    let tabsForDrag: TabManager?
    var selection: Color = Color.primary.opacity(0.12)
    @State private var hovering = false

    init(tab: TerminalTab, isActive: Bool, tabsForDrag: TabManager? = nil,
         selection: Color = Color.primary.opacity(0.12)) {
        _tab = ObservedObject(wrappedValue: tab)
        self.isActive = isActive
        self.tabsForDrag = tabsForDrag
        self.selection = selection
    }

    var body: some View {
        HStack(spacing: DS.Padding.xs) {
            StatusDot(status: tab.status)
            Text(tab.title).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity)
            if let badge = ProgramStatusBadge(record: tab.programStatusSummary,
                                              terminalName: tab.title) {
                ProgramStatusBadgeView(badge: badge)
            }
            // 上一条命令失败（OSC 133 报了非 0 退出码）：一个小红点。
            // 「没报退出码」不画——三态不折叠（未知 ≠ 失败）。
            if let lc = tab.lastCommandSummary, lc.failed {
                Circle()
                    .fill(Color.red)
                    .frame(width: 6, height: 6)
                    .help("上一条命令失败（退出码 \(lc.exitCode ?? 0)）")
                    .accessibilityLabel("上一条命令失败，退出码 \(lc.exitCode ?? 0)")
            }
            if tab.isLocked {
                Image(systemName: "lock.fill").font(DS.Font.captionSmall)
                    .foregroundStyle(.secondary)
            }
            if tab.isSplit {
                Text("\(tab.workspacePanes.count)")
                    .font(DS.Font.captionSmall)
                    .padding(.horizontal, 4)
                    .background(Capsule().fill(Color.secondary.opacity(0.2)))
                    .help("\(tab.workspacePanes.count) 个分屏窗格")
            }
            Color.clear.frame(width: 16, height: 16).accessibilityHidden(true)
        }
        .padding(.horizontal, DS.Padding.s)
        .padding(.vertical, DS.Padding.xs)
        .frame(minWidth: 120, idealWidth: 180, maxWidth: 200)
        .background(
            Capsule()
                .fill(isActive ? selection
                               : Color.clear)
        )
        .overlay {
            if let tabsForDrag {
                TabDragSourceView(tabID: tab.id, tabs: tabsForDrag, excludesCloseButton: hovering)
            }
        }
        .overlay(alignment: .trailing) {
            TabCloseButton(tab: tab, visible: hovering)
                .padding(.trailing, DS.Padding.s)
        }
        .contentShape(Rectangle())
        .background(HoverTracking(hovering: $hovering, identifier: "tab-\(tab.id)"))
        .help("\(tab.title) · \(tab.subtitle)\n\(tab.status.label)")
        .accessibilityLabel("\(tab.title)，\(tab.subtitle)，\(tab.status.label)")
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
    }
}

struct TabCloseButton: View {
    @ObservedObject var tab: TerminalTab
    let visible: Bool

    var body: some View {
        Button {
            NotificationCenter.default.post(name: .ghostermRequestCloseTab, object: tab.id)
        } label: {
            Image(systemName: "xmark")
                .font(DS.Font.captionSmall)
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .help("关闭标签页")
        .accessibilityLabel("关闭标签页")
        .accessibilityHidden(!visible)
    }
}

extension Notification.Name {
    /// 标签胶囊上的关闭按钮 → 交给 TabManager 发确认请求
    /// （视图不直接改 tabs：TabManager 是结构的唯一写入者）。
    static let ghostermRequestCloseTab = Notification.Name("Ghosterm.requestCloseTab")
}


/// 顶栏横向滚动视口也会接收空白处的点击。按原生命中目标分派整个鼠标序列。
private struct TitleBarDragMonitor: NSViewRepresentable {
    func makeNSView(context: Context) -> MonitorView { MonitorView() }
    func updateNSView(_ nsView: MonitorView, context: Context) {}

    final class MonitorView: NSView {
        private var eventMonitor: Any?
        private weak var dragSource: TabDragSourceView.DragView?
        private var downPoint = NSPoint.zero
        private var didDragTab = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
            eventMonitor = nil
            dragSource = nil
            guard window != nil else { return }
            eventMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
            ) { [weak self] event in
                self?.route(event) == true ? nil : event
            }
        }

        deinit {
            if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        }

        private func route(_ event: NSEvent) -> Bool {
            guard let window, event.window === window else { return false }
            let point = event.locationInWindow
            if event.type == .leftMouseDragged, dragSource != nil {
                if hypot(point.x - downPoint.x, point.y - downPoint.y) >= TabDragSourceView.DragView.dragThreshold {
                    didDragTab = true
                }
                return true
            }
            if event.type == .leftMouseUp, let dragSource {
                self.dragSource = nil
                if didDragTab {
                    if let content = window.contentView, let target = tabSource(at: point, in: content) {
                        TabDropDelegate.move(dragSource.tabID, onto: target.tabID, in: dragSource.tabs)
                    }
                } else {
                    dragSource.activateTab()
                }
                return true
            }

            guard event.type == .leftMouseDown,
                  bounds.contains(convert(point, from: nil)),
                  let content = window.contentView,
                  let frame = content.superview else { return false }
            dragSource = nil
            let hit = frame.hitTest(frame.superview?.convert(point, from: nil) ?? point)
            if hit is NSButton { return false }
            // 标题栏或 SwiftUI 宿主可能先命中。按可见标签范围接管鼠标序列，
            // 避免把标签事件交回 AppKit 的标题栏移动逻辑。
            if let source = (hit as? TabDragSourceView.DragView) ?? tabSource(at: point, in: content) {
                guard !source.excludesCloseButton(at: point) else { return false }
                dragSource = source
                downPoint = point
                didDragTab = false
                return true
            }
            if event.clickCount == 2 {
                WindowChrome.performDoubleClickAction(on: window)
            } else {
                window.performDrag(with: event)
            }
            return true
        }

        private func tabSource(at point: NSPoint, in view: NSView) -> TabDragSourceView.DragView? {
            if let source = view as? TabDragSourceView.DragView,
               !source.isHiddenOrHasHiddenAncestor,
               source.bounds.intersection(source.visibleRect).contains(source.convert(point, from: nil)) {
                return source
            }
            for subview in view.subviews {
                if let source = tabSource(at: point, in: subview) { return source }
            }
            return nil
        }
    }
}
