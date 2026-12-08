import AppKit
import SwiftUI

/// Tracks the edge while collapsed and the whole bar once expanded. The tracking
/// view leaves pointer events to the terminal and to the actual bar controls.
struct ChromeHoverRegion: View {
    static let edgeDepth: CGFloat = 6

    @Binding var isPresented: Bool
    let identifier: String
    var width: CGFloat? = nil
    var height: CGFloat? = nil
    @State private var containsPointer = false

    var body: some View {
        Color.clear
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, maxHeight: height == nil ? .infinity : nil)
            .background(HoverTracking(hovering: $containsPointer, identifier: identifier, keyWindowOnly: true))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: containsPointer) {
                if containsPointer {
                    isPresented = true
                } else if isPresented {
                    // Keep controls available while crossing into the bar or
                    // dragging a tab, window, or pane past its bounds.
                    do {
                        try await Task.sleep(for: .milliseconds(180))
                        while NSEvent.pressedMouseButtons != 0 {
                            try await Task.sleep(for: .milliseconds(100))
                        }
                        isPresented = false
                    } catch {
                        return
                    }
                }
            }
            .onDisappear { isPresented = false }
    }
}
