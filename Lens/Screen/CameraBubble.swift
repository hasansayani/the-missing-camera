import AVFoundation
import SwiftUI

nonisolated enum BubbleSize: String, CaseIterable, Codable, Sendable {
    case small, medium, large
    var points: CGFloat { self == .small ? 160 : self == .medium ? 240 : 320 }
    var label: String { rawValue.capitalized }
}

nonisolated enum BubbleShape: String, CaseIterable, Codable, Sendable {
    case circle, rounded
    var label: String { self == .circle ? "Circle" : "Rounded" }
}

/// A floating, draggable camera window. Screen recording captures it like any other window,
/// so camera + screen are combined at zero extra cost. It reuses the same capture session.
final class CameraBubble {
    private var panel: NSPanel?

    var windowID: CGWindowID? { panel.map { CGWindowID($0.windowNumber) } }

    func show(session: AVCaptureSession, size: BubbleSize, shape: BubbleShape, mirrored: Bool,
              inside area: CGRect?, start: Date, onStop: @escaping () -> Void) {
        hide()
        let side = size.points
        let screen = NSScreen.main?.visibleFrame ?? .zero
        let container = area ?? screen
        let origin = CGPoint(x: container.maxX - side - 24, y: container.minY + 24)
        let panel = NSPanel(contentRect: CGRect(origin: origin, size: CGSize(width: side, height: side)),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: BubbleView(session: session, side: side, shape: shape,
                                                               mirrored: mirrored, start: start, onStop: onStop))
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

private struct BubbleView: View {
    let session: AVCaptureSession
    let side: CGFloat
    let shape: BubbleShape
    let mirrored: Bool
    let start: Date
    let onStop: () -> Void
    @State private var hovering = false

    var body: some View {
        ZStack(alignment: .bottom) {
            PreviewView(session: session, mirrored: mirrored, cornerRadius: shape == .circle ? side / 2 : 22)
            if hovering {
                HStack(spacing: 8) {
                    RecordingTimer(start: start)
                    Button(action: onStop) {
                        Image(systemName: "stop.fill")
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(.red, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Stop screen recording")
                }
                .padding(.bottom, shape == .circle ? side * 0.12 : 10)
            }
        }
        .frame(width: side, height: side)
        .onHover { hovering = $0 }
        .environment(\.colorScheme, .dark)
    }
}
