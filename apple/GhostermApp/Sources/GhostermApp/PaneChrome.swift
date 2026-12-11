// PaneChrome — 有间距时恢复细边框，当前分屏由顶部贯穿蓝线标示。
// 描边和焦点线都是不参与布局、命中的覆盖层，标题隐藏时仍然有效。
import GhostermAppModel
import SwiftUI

/// 窗格外观由窗口传入各 AppKit 宿主。
struct PaneChromeOptions {
    var gap: Int = PaneGap.defaultValue
    var visibility: ChromeVisibility = .always
    var material: InterfaceMaterial = .classic
    var revealedPaneID: UUID?
    var suppressHover = false
    var showsTitleBar: Bool { visibility == .always }
    var reservedHeaderHeight: CGFloat {
        switch visibility {
        case .always: return PaneTitleBar.height
        case .hover: return 0
        case .hidden: return PaneTitleBar.hiddenHandleHeight
        }
    }
}

enum PaneHeaderGeometry {
    static let top = DS.Padding.m
    static let trailing = DS.Padding.s
    static let trackingHeight = WindowChrome.hoverToolbarDepth + DS.Padding.s
}

struct PaneHeaderLayout<Title: View, HiddenHandle: View>: ViewModifier {
    let opts: PaneChromeOptions
    let paneID: UUID
    let isVisible: Bool
    var onDismiss: () -> Void = {}
    @ViewBuilder var title: (Bool) -> Title
    @ViewBuilder var hiddenHandle: () -> HiddenHandle
    @State private var hovering = false

    private var revealed: Bool { opts.revealedPaneID == paneID }
    private var floating: Bool {
        isVisible && !opts.showsTitleBar && (revealed || (hovering && !opts.suppressHover))
    }

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            if opts.showsTitleBar { title(false) }
            if opts.visibility == .hidden { hiddenHandle() }
            content
        }
        .overlay(alignment: .topTrailing) {
            FloatingChrome(isPresented: floating) { title(true) }
                .padding(.top, PaneHeaderGeometry.top)
                .padding(.trailing, PaneHeaderGeometry.trailing)
        }
        .overlay(alignment: .top) {
            // Keep the tracking area installed while the toolbar obscures the
            // header, so leaving the toolbar can reveal the pane under the pointer.
            if isVisible && !opts.showsTitleBar && (opts.visibility == .hover || floating) {
                ChromeHoverRegion(isPresented: $hovering,
                                  identifier: "pane-header-hover-\(paneID)",
                                  height: PaneHeaderGeometry.trackingHeight)
            }
        }
        .onChange(of: floating) { if !$0 { onDismiss() } }
    }
}

/// A title and its actions share the same control surface in every pane.
/// Docked titles use the available row; a floating title fits its contents.
struct PaneHeaderRow<Label: View>: View {
    let palette: ChromePalette
    let material: InterfaceMaterial
    let floating: Bool
    let actions: PaneActionsView
    let dragProvider: (() -> NSItemProvider)?
    var onTitleDoubleClick: (() -> Void)? = nil
    @ViewBuilder var label: () -> Label

    var body: some View {
        var visibleActions = actions
        visibleActions.revealed = floating || actions.revealed
        return HStack(spacing: DS.Padding.xs) {
            if let onTitleDoubleClick {
                title.onTapGesture(count: 2, perform: onTitleDoubleClick)
            } else {
                title
            }
            visibleActions
                .layoutPriority(1)
        }
        .padding(.leading, DS.Padding.s)
        .padding(.trailing, floating ? DS.Padding.s : DS.Padding.xs)
        .frame(height: floating ? 30 : PaneTitleBar.height)
        .modifier(PaneHeaderSurface(palette: palette, material: material, floating: floating))
        .contextMenu { PaneContextMenu(actions: actions) }
    }

    private var title: some View {
        HStack(spacing: DS.Padding.xs) {
            label()
            if !floating { Spacer(minLength: 0) }
        }
        .frame(maxWidth: floating ? 80 : .infinity, alignment: .leading)
        .frame(minHeight: 20)
        .contentShape(Rectangle())
        .modifier(WorkspaceTitleDrag(provider: dragProvider))
    }
}

private struct PaneHeaderSurface: ViewModifier {
    let palette: ChromePalette
    let material: InterfaceMaterial
    let floating: Bool

    func body(content: Content) -> some View {
        if floating {
            content.modifier(ChromeCapsule(palette: palette, material: material))
        } else {
            content.modifier(ChromeSurface(palette: palette, material: material))
        }
    }
}

/// 终端和文件窗格共用边界；贴边时只保留工作区的共享分隔线。
struct PaneCard<Content: View>: View {
    let gap: Int
    let isFocused: Bool
    let isSplit: Bool
    let palette: ChromePalette
    @ViewBuilder var content: () -> Content

    var body: some View {
        let radius = PaneGap.cornerRadius(gap: gap)
        let focused = PaneFocusChrome.showsFocus(isFocused: isFocused, isSplit: isSplit)
        content()
            .overlay {
                if gap > 0 {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(focused ? Color.accentColor.opacity(0.45)
                                              : palette.ink.opacity(0.15), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .top) {
                if focused {
                    Rectangle().fill(Color.accentColor).frame(height: 2)
                        .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .padding(CGFloat(gap) / 2)
    }
}

/// 窗格标题栏：状态点 · 进程/目录 · 程序角标 · 右侧操作按钮。
struct PaneTitleBarView: View {
    @ObservedObject var pane: TerminalPane
    /// 进程与目录都拿不到时回落到它（标签页标题）。
    let fallbackTitle: String
    let palette: ChromePalette
    let isFocused: Bool
    let actions: PaneActionsView
    var material: InterfaceMaterial = .classic
    var floating = false
    var dragProvider: (() -> NSItemProvider)? = nil

    var body: some View {
        let title = pane.displayTitle(fallback: fallbackTitle)
        PaneHeaderRow(palette: palette, material: material, floating: floating,
                      actions: actions, dragProvider: dragProvider) {
            StatusDot(status: pane.status)
            Text(title.name)
                .font(DS.Font.captionEmphasis)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(isFocused ? Color.primary : Color.secondary)
            if !floating, let detail = title.detail {
                Text(detail)
                    .font(DS.Font.caption)
                    .lineLimit(1)
                    .truncationMode(.head)      // 目录太长时砍前面，留下末级目录
                    .foregroundStyle(.secondary)
            }
            if !floating, let badge = ProgramStatusBadge(record: pane.programStatus.summary,
                                              terminalName: title.name) {
                ProgramStatusBadgeView(badge: badge)
            }
        }
    }

}
