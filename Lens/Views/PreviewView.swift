import AVFoundation
import SwiftUI

/// The default viewfinder. AVCaptureVideoPreviewLayer is composited by the window server straight
/// from the camera's IOSurfaces, so the live preview costs zero app CPU per frame.
struct PreviewView: NSViewRepresentable {
    let session: AVCaptureSession
    var enabled = true
    var mirrored = true
    var cornerRadius: CGFloat = 0
    var onWindow: (NSWindow?) -> Void = { _ in }

    func makeNSView(context: Context) -> PreviewNSView {
        let view = PreviewNSView()
        view.previewLayer.session = session
        if cornerRadius > 0 {
            view.previewLayer.cornerRadius = cornerRadius
            view.previewLayer.masksToBounds = true
            view.previewLayer.videoGravity = .resizeAspectFill
        }
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ view: PreviewNSView, context: Context) {
        view.enabled = enabled
        view.mirrored = mirrored
        view.applyConnectionSettings()
    }
}

final class PreviewNSView: NSView {
    let previewLayer = AVCaptureVideoPreviewLayer()
    var onWindow: ((NSWindow?) -> Void)?
    var enabled = true
    var mirrored = true
    private var observer: NSObjectProtocol?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // The connection is recreated whenever the session's inputs change; reapply settings then.
        observer = NotificationCenter.default.addObserver(forName: AVCaptureSession.didStartRunningNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyConnectionSettings() }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    override func makeBackingLayer() -> CALayer {
        previewLayer.videoGravity = .resizeAspect   // iOS shows the whole sensor frame, no crop
        previewLayer.backgroundColor = .black
        return previewLayer
    }

    /// Lets the floating camera bubble be dragged by its video.
    override var mouseDownCanMoveWindow: Bool { true }

    func applyConnectionSettings() {
        guard let connection = previewLayer.connection else { return }
        // A hidden layer still costs a GPU blit per frame unless its connection is disabled.
        if connection.isEnabled != enabled { connection.isEnabled = enabled }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            if connection.isVideoMirrored != mirrored { connection.isVideoMirrored = mirrored }
        }
    }

    override func layout() {
        super.layout()
        applyConnectionSettings()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindow?(window)
    }
}
