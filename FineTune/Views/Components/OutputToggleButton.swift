// FineTune/Views/Components/OutputToggleButton.swift
import SwiftUI

/// Includes an output device in, or removes it from, the list the
/// "Toggle Output Device" hotkey cycles between.
/// Filled accent icon = included; outlined icon = not included.
struct OutputToggleButton: View {
    let isIncluded: Bool
    let action: () -> Void

    @State private var isHovered = false

    private var helpText: String {
        isIncluded
            ? "Remove from the Toggle Output Device shortcut"
            : "Include in the Toggle Output Device shortcut"
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: isIncluded
                  ? "arrow.left.arrow.right.circle.fill"
                  : "arrow.left.arrow.right.circle")
                .font(.system(size: 14))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(iconColor)
                .frame(
                    minWidth: DesignTokens.Dimensions.minTouchTarget,
                    minHeight: DesignTokens.Dimensions.minTouchTarget
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(helpText)
        .accessibilityLabel(helpText)
        .animation(DesignTokens.Animation.hover, value: isHovered)
        .animation(DesignTokens.Animation.hover, value: isIncluded)
    }

    private var iconColor: Color {
        if isIncluded { return DesignTokens.Colors.accentPrimary }
        return isHovered ? DesignTokens.Colors.interactiveHover : DesignTokens.Colors.textTertiary
    }
}
