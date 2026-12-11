import GhostermAppModel
import SwiftUI

private let tabSpacing: CGFloat = 4

/// 顶部和侧边读取同一个 TabManager，窗口没有第二份标签列表或选中状态。
struct TabStrip: View {
    @ObservedObject var model: AppModel
    @ObservedObject var tabs: TabManager
    var material: InterfaceMaterial = .classic
    var floating = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragPreview: TabDragPreview?

    private var reorderAnimation: Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.16)
    }

    var body: some View {
        let palette = ChromePalette(model: model)
        if floating || material == .glass {
            bar.modifier(ChromeCapsule(palette: palette, material: material))
                .padding(.horizontal, 4)
        } else {
            bar.modifier(ChromeSurface(palette: palette))
        }
    }

    private var bar: some View {
        NavigationBar {
            Color.clear.frame(width: WindowChrome.trafficLightsWidth, height: 1)
            ScrollViewReader { scroller in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: tabSpacing) {
                        ForEach(tabs.tabs) { tab in
                            let dragging = dragPreview?.tabID == tab.id
                            let displacement = dragPreview?.displacement(for: tab.id) ?? 0
                            TabChip(tab: tab, isActive: tab.id == tabs.activeTabID, tabsForDrag: tabs,
                                    selection: ChromePalette(model: model).selection,
                                    isDragging: dragging)
                                .id(tab.id)
                                .modifier(TabInteraction(model: model, tabs: tabs, tab: tab, usesDragHandle: false))
                                .offset(x: displacement)
                                .animation(dragging ? nil : reorderAnimation, value: displacement)
                                .zIndex(dragging ? 1 : 0)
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
        .background(TitleBarDragMonitor(preview: $dragPreview, animation: reorderAnimation))
    }
}

struct TabChip: View {
    @ObservedObject var tab: TerminalTab
    let isActive: Bool
    let tabsForDrag: TabManager?
    var selection: Color = Color.primary.opacity(0.12)
    var isDragging = false
    @State private var hovering = false

    init(tab: TerminalTab, isActive: Bool, tabsForDrag: TabManager? = nil,
         selection: Color = Color.primary.opacity(0.12), isDragging: Bool = false) {
        _tab = ObservedObject(wrappedValue: tab)
        self.isActive = isActive
        self.tabsForDrag = tabsForDrag
        self.selection = selection
        self.isDragging = isDragging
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
                .fill(isDragging ? Color(nsColor: .windowBackgroundColor) : Color.clear)
                .overlay(Capsule().fill(isActive || isDragging ? selection : Color.clear))
                .shadow(color: .black.opacity(isDragging ? 0.22 : 0), radius: 3, y: 1)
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

private struct TabDragPreview {
    let tabID: UUID
    let offset: CGFloat
    let displaced: Set<UUID>
    let gapOffset: CGFloat

    func displacement(for id: UUID) -> CGFloat {
        if id == tabID { return offset }
        return displaced.contains(id) ? gapOffset : 0
    }
}

/// 顶栏横向滚动视口也会接收空白处的点击。按原生命中目标分派整个鼠标序列。
private struct TitleBarDragMonitor: NSViewRepresentable {
    @Binding var preview: TabDragPreview?
    let animation: Animation?

    func makeNSView(context: Context) -> MonitorView { MonitorView() }
    func updateNSView(_ nsView: MonitorView, context: Context) {
        nsView.preview = $preview
        nsView.animation = animation
    }

    final class MonitorView: NSView {
        private struct Slot {
            let id: UUID
            let frame: NSRect
        }

        var preview: Binding<TabDragPreview?>?
        var animation: Animation?
        private var eventMonitor: Any?
        private var resignKeyObserver: NSObjectProtocol?
        private weak var dragSource: TabDragSourceView.DragView?
        private var downPoint = NSPoint.zero
        private var slots: [Slot] = []
        private var viewport = NSRect.zero

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
            if let resignKeyObserver { NotificationCenter.default.removeObserver(resignKeyObserver) }
            eventMonitor = nil
            resignKeyObserver = nil
            dragSource = nil
            guard let window else { return }
            resignKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.cancelDrag() }
            }
            eventMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown]
            ) { [weak self] event in
                self?.route(event) == true ? nil : event
            }
        }

        deinit {
            if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
            if let resignKeyObserver { NotificationCenter.default.removeObserver(resignKeyObserver) }
        }

        private func cancelDrag() {
            dragSource = nil
            if preview?.wrappedValue != nil {
                withAnimation(animation) { preview?.wrappedValue = nil }
            }
        }

        private func route(_ event: NSEvent) -> Bool {
            guard let window, event.window === window else { return false }
            let point = event.locationInWindow
            if event.type == .keyDown, event.keyCode == 53, dragSource != nil {
                cancelDrag()
                return true
            }
            if event.type == .leftMouseDragged, dragSource != nil {
                if preview?.wrappedValue != nil ||
                    hypot(point.x - downPoint.x, point.y - downPoint.y) >= TabDragSourceView.DragView.dragThreshold {
                    updatePreview(at: point)
                }
                return true
            }
            if event.type == .leftMouseUp, let dragSource {
                self.dragSource = nil
                if preview?.wrappedValue != nil {
                    withAnimation(animation) {
                        if viewport.contains(point), let target = destination(at: point, from: dragSource.tabID) {
                            TabDropDelegate.move(dragSource.tabID, onto: target, in: dragSource.tabs)
                        }
                        preview?.wrappedValue = nil
                    }
                } else {
                    dragSource.activateTab()
                }
                return true
            }

            guard event.type == .leftMouseDown else { return false }
            cancelDrag()
            guard bounds.contains(convert(point, from: nil)),
                  let content = window.contentView,
                  let frame = content.superview else { return false }
            let hit = frame.hitTest(frame.superview?.convert(point, from: nil) ?? point)
            if hit is NSButton { return false }
            // 标题栏或 SwiftUI 宿主可能先命中。按可见标签范围接管鼠标序列，
            // 避免把标签事件交回 AppKit 的标题栏移动逻辑。
            if let source = (hit as? TabDragSourceView.DragView) ?? tabSource(at: point, in: content) {
                guard !source.excludesCloseButton(at: point) else { return false }
                dragSource = source
                downPoint = point
                let chipFrame = source.convert(source.bounds, to: nil)
                let scrollFrame = source.enclosingScrollView.map { $0.contentView.convert($0.contentView.bounds, to: nil) }
                let strip = scrollFrame ?? convert(bounds, to: nil)
                viewport = NSRect(x: strip.minX, y: chipFrame.minY, width: strip.width, height: chipFrame.height)
                slots = tabSources(in: content).map {
                    Slot(id: $0.tabID, frame: $0.convert($0.bounds, to: nil))
                }.sorted { $0.frame.minX < $1.frame.minX }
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
            tabSources(in: view).first {
                $0.bounds.intersection($0.visibleRect).contains($0.convert(point, from: nil))
            }
        }

        private func tabSources(in view: NSView) -> [TabDragSourceView.DragView] {
            if let source = view as? TabDragSourceView.DragView,
               !source.isHiddenOrHasHiddenAncestor {
                return [source]
            }
            return view.subviews.flatMap { tabSources(in: $0) }
        }

        private func destination(at point: NSPoint, from id: UUID) -> UUID? {
            guard let origin = slots.firstIndex(where: { $0.id == id }) else { return nil }
            let initialCenter = slots[origin].frame.midX
            let center = initialCenter + point.x - downPoint.x
            if center >= initialCenter {
                return slots.dropFirst(origin + 1).last {
                    $0.frame.midX <= center && $0.frame.intersects(viewport)
                }?.id
            }
            return slots.prefix(origin).first {
                $0.frame.midX >= center && $0.frame.intersects(viewport)
            }?.id
        }

        private func updatePreview(at point: NSPoint) {
            guard let id = dragSource?.tabID,
                  let origin = slots.firstIndex(where: { $0.id == id }) else { return }
            let target = destination(at: point, from: id)
                .flatMap { id in slots.firstIndex { $0.id == id } } ?? origin
            let neighbors = target < origin ? slots[target..<origin] : slots[(origin + 1)..<(target + 1)]
            let width = slots[origin].frame.width + tabSpacing
            preview?.wrappedValue = TabDragPreview(tabID: id, offset: point.x - downPoint.x,
                                                   displaced: Set(neighbors.map(\.id)),
                                                   gapOffset: target < origin ? width : -width)
        }
    }
}
