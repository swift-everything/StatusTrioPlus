// Modified by SwiftEverything for Status Trio Plus.
import AppKit
import SwiftUI

/// A non-activating notice with a mouse exit independent of the status panel.
@MainActor
final class CleaningKeyboardHint {
    /// Gap between the menu bar and the notice.
    static let topInset: CGFloat = 12

    private var panel: NSPanel?

    /// Center of the top edge of the usable area, below the menu bar.
    static func frame(
        for size: CGSize,
        in visibleFrame: CGRect,
        topInset: CGFloat = topInset
    ) -> CGRect {
        CGRect(
            x: (visibleFrame.midX - size.width / 2).rounded(),
            y: (visibleFrame.maxY - size.height - topInset).rounded(),
            width: size.width,
            height: size.height
        )
    }

    func show(text: String, unlock: String, onUnlock: @escaping () -> Void) {
        guard let screen else { return }
        let panel = panel ?? makePanel()
        let host = NSHostingView(rootView: CleaningKeyboardHintView(
            text: text, unlock: unlock,
            onUnlock: onUnlock))
        let size = host.fittingSize
        host.frame.size = size
        panel.contentView = host
        panel.setFrame(Self.frame(for: size, in: screen.visibleFrame), display: true)
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
        panel?.contentView = nil
    }

    /// The screen the user is looking at: the one under the pointer, falling
    /// back to the main screen.
    private var screen: NSScreen? {
        NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        self.panel = panel
        return panel
    }
}

struct CleaningKeyboardHintView: View {
    let text: String
    let unlock: String
    let onUnlock: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "keyboard")
            Text(text)
            Button(unlock, action: onUnlock)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(.black.opacity(0.84), in: Capsule())
        .environment(\.colorScheme, .dark)
        .fixedSize()
    }
}
