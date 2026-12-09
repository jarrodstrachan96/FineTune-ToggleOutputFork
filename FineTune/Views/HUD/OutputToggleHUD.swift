// FineTune/Views/HUD/OutputToggleHUD.swift
import AppKit
import KeyboardShortcuts
import SwiftUI

/// What the Toggle Output Device pop-up shows.
struct OutputToggleHUDContent {
    let symbol: String
    let color: Color
    let title: String
    let detail: String?
}

/// Pill-shaped pop-up in the style of AVInputToggle: a coloured circle with a
/// white symbol, then a title and a detail line.
struct OutputToggleHUDView: View {
    let content: OutputToggleHUDContent

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: content.symbol)
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .background(content.color.gradient, in: Circle())
                .shadow(color: content.color.opacity(0.4), radius: 6, y: 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(content.title)
                    .font(.system(size: 15, weight: .semibold))
                if let detail = content.detail {
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize()
            Spacer(minLength: 0)
        }
        .padding(.leading, 14)
        .padding(.trailing, 26)
        .padding(.vertical, 12)
        .frame(minWidth: 250)
    }
}

/// Shows the Toggle Output Device pop-up at the bottom centre of every display,
/// slightly see-through so it doesn't hide what's underneath. It can't be
/// clicked and doesn't take focus.
///
/// Every pop-up gets new windows (one per display), measured before their sizing
/// options are cleared (a hosting view with no sizing options measures 0 × 0).
/// Timers, not animation completion handlers, make them fully visible and close them.
@MainActor
final class OutputToggleHUD {
    /// Seconds the pop-up stays up (AVInputToggle's default).
    static let holdSeconds = 5.0
    /// How opaque the pop-up is when fully shown; below 1 so screen content shows through.
    static let opacity: CGFloat = 0.78

    private var panels: [NSPanel] = []
    private var generation = 0
    private let fadeIn = 0.15, fadeOut = 0.3

    /// After switching the Mac's output to `deviceName`.
    func showSwitched(to deviceName: String, symbol: String?) {
        let detail = Self.shortcutText().map { "Output device · Press \($0) for the next one" } ?? "Output device"
        show(OutputToggleHUDContent(
            symbol: symbol ?? "hifispeaker.fill",
            color: .blue,
            title: deviceName,
            detail: detail
        ))
    }

    /// When fewer than two devices are chosen for the shortcut.
    func showNeedsDevices() {
        show(OutputToggleHUDContent(
            symbol: "exclamationmark.triangle.fill",
            color: .orange,
            title: "Choose two or more output devices",
            detail: "Click the toggle icon next to each device in the FinerTune menu"
        ))
    }

    /// The recorded Toggle Output Device shortcut, e.g. "⇧⌘E".
    private static func shortcutText() -> String? {
        KeyboardShortcuts.getShortcut(for: KeyboardShortcuts.Name("toggle-output-device"))?.description
    }

    func show(_ content: OutputToggleHUDContent) {
        generation += 1
        let current = generation
        let wasShowing = !panels.isEmpty
        dismiss()

        // Measure once; every display gets the same size.
        let fitting = NSHostingView(rootView: OutputToggleHUDView(content: content)).fittingSize
        let width = fitting.width.isFinite && fitting.width > 0 ? ceil(max(fitting.width, 250)) : 300
        let height = fitting.height.isFinite && fitting.height > 0 ? ceil(fitting.height) : 70

        let screens = NSScreen.screens
        let areas = screens.isEmpty ? [NSRect(x: 0, y: 0, width: 1440, height: 900)] : screens.map(\.visibleFrame)
        let opacity = Self.opacity
        panels = areas.map { area in
            // A hosting view can only live in one window, so each display gets its own.
            let host = NSHostingView(rootView: OutputToggleHUDView(content: content))
            host.sizingOptions = []
            let frame = NSRect(x: round(area.midX - width / 2), y: round(area.minY + 90), width: width, height: height)
            return makePanel(frame: frame, host: host)
        }

        for panel in panels {
            // Straight swap if one was already up, so a quick second press doesn't flicker
            panel.alphaValue = wasShowing ? opacity : 0
            panel.orderFrontRegardless()
        }
        if !wasShowing {
            let shown = panels
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = fadeIn
                for panel in shown { panel.animator().alphaValue = opacity }
            }
        }

        let hold = Self.holdSeconds
        after(fadeIn + 0.1) { [weak self] in
            guard let self, self.generation == current else { return }
            for panel in self.panels { panel.alphaValue = opacity }
        }
        after(hold) { [weak self] in
            guard let self, self.generation == current else { return }
            let shown = self.panels
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = self.fadeOut
                for panel in shown { panel.animator().alphaValue = 0 }
            }
        }
        after(hold + fadeOut + 0.1) { [weak self] in
            guard let self, self.generation == current else { return }
            self.dismiss()
        }
    }

    private func dismiss() {
        for panel in panels {
            panel.orderOut(nil)
            panel.close()
        }
        panels = []
    }

    private func after(_ seconds: Double, _ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated { work() } }
    }

    private func makePanel(frame: NSRect, host: NSHostingView<OutputToggleHUDView>) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.sharingType = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let bounds = NSRect(origin: .zero, size: frame.size)
        let effect = NSVisualEffectView(frame: bounds)
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.autoresizingMask = [.width, .height]
        effect.maskImage = Self.mask(radius: frame.height / 2)

        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        effect.addSubview(host)
        panel.contentView = effect
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
        return panel
    }

    private static func mask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}
