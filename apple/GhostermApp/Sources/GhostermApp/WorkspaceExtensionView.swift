import AppKit
import GhostermAppModel
import SwiftUI

struct WorkspaceExtensionView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var tab: TerminalTab
    @ObservedObject var instance: ExtensionInstanceModel
    let isFocused: Bool
    let isVisible: Bool
    let opts: PaneChromeOptions
    var showsActions = false

    private var actions: PaneActionsView {
        PaneActionsView(model: model, tab: tab, paneID: instance.id,
                        revealed: isFocused || showsActions, isAvailable: isVisible)
    }
    var body: some View {
        PaneCard(gap: opts.gap, isFocused: isFocused, isSplit: tab.isSplit,
                 palette: ChromePalette(model: model)) {
            ScrollView {
                ExtensionRunView(model: instance).padding(DS.Padding.m)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
            .modifier(PaneHeaderLayout(opts: opts, paneID: instance.id, isVisible: isVisible) { floating in
                title(floating: floating)
            } hiddenHandle: {
                WorkspaceHiddenHandle(tab: tab, paneID: instance.id)
                    .contextMenu { PaneContextMenu(actions: actions) }
            })
        }
        .accessibilityIdentifier("workspace-extension-\(instance.id)")
    }
    private func title(floating: Bool) -> some View {
        PaneHeaderRow(palette: ChromePalette(model: model), material: opts.material, floating: floating,
                      actions: actions, dragProvider: {
            tab.zoomedPaneID = nil
            return workspaceDragProvider(tab: tab, paneID: instance.id)
        }, onTitleDoubleClick: {
            model.toggleZoom(tabID: tab.id, paneID: instance.id)
        }) {
            Image(systemName: "puzzlepiece.extension").font(DS.Font.captionEmphasis)
            Text(instance.extensionRun?.command ?? "插件")
                .font(DS.Font.captionEmphasis).lineLimit(1).truncationMode(.middle)
        }
    }
}
