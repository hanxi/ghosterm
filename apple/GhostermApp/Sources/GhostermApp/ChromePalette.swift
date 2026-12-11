import AppKit
import GhostermAppModel
import SwiftUI

/// 导航与标题使用同一份配色。终端颜色取引擎已解析的配置，不再解析主题文件。
struct ChromePalette {
    let background: NSColor
    let foreground: NSColor
    let isDark: Bool

    @MainActor init(model: AppModel) {
        func color(_ key: String, fallback: NSColor) -> NSColor {
            guard let rgb = model.terminalApp?.color(key) else { return fallback }
            return NSColor(srgbRed: CGFloat(rgb.r) / 255, green: CGFloat(rgb.g) / 255,
                           blue: CGFloat(rgb.b) / 255, alpha: 1)
        }
        background = color("background", fallback: .windowBackgroundColor)
        foreground = color("foreground", fallback: .labelColor)
        let rgb = background.usingColorSpace(.sRGB) ?? background
        isDark = 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent < 0.5
    }
    var fill: Color { Color(nsColor: background) }
    var ink: Color { Color(nsColor: foreground) }
    var selection: Color { ink.opacity(isDark ? 0.09 : 0.10) }
    var separator: NSColor { foreground.withAlphaComponent(0.10) }
    var colorScheme: ColorScheme { isDark ? .dark : .light }
}

struct ChromeSurface: ViewModifier {
    let palette: ChromePalette
    var material: InterfaceMaterial = .classic
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        content.foregroundStyle(palette.ink)
            .background {
                if material == .glass && !reduceTransparency {
                    Rectangle()
                        .fill(.thinMaterial)
                        .overlay(palette.fill.opacity(palette.isDark ? 0.30 : 0.22))
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(palette.ink.opacity(0.14)).frame(height: 1)
                        }
                } else {
                    palette.fill
                }
            }
            .environment(\.colorScheme, palette.colorScheme)
    }
}

/// A compact control group over the workspace. Keep the theme's opaque
/// treatment available for Classic and Reduce Transparency.
struct ChromeCapsule: ViewModifier {
    let palette: ChromePalette
    let material: InterfaceMaterial
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        surface(content)
            .foregroundStyle(palette.ink)
            .environment(\.colorScheme, palette.colorScheme)
            .contentShape(Capsule())
    }

    @ViewBuilder
    private func surface(_ content: Content) -> some View {
        if material == .glass && !reduceTransparency {
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                // Apply the material to the background so system vibrancy
                // doesn't recolor connection and program status indicators.
                content.background {
                    Capsule().fill(palette.ink.opacity(0.06))
                        .glassEffect(.regular, in: Capsule())
                        .allowsHitTesting(false)
                }
            } else {
                translucent(content)
            }
            #else
            translucent(content)
            #endif
        } else {
            content.background {
                Capsule()
                    .fill(palette.fill)
                    .overlay { Capsule().fill(palette.ink.opacity(0.08)) }
                    .overlay { Capsule().strokeBorder(palette.ink.opacity(0.20), lineWidth: 1) }
                    .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
            }
        }
    }

    private func translucent(_ content: Content) -> some View {
        content.background {
            Capsule()
                .fill(.regularMaterial)
                .overlay { Capsule().fill(palette.fill.opacity(0.20)) }
                .overlay { Capsule().strokeBorder(palette.ink.opacity(0.16), lineWidth: 1) }
        }
    }
}
