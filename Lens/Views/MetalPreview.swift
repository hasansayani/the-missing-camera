import CoreImage
import QuartzCore
import SwiftUI

/// Viewfinder for processed frames (filters, LUTs, zoom, zebras, peaking).
/// Frames are rendered straight from the video queue into a CAMetalLayer, so the main thread is never involved.
struct MetalPreview: NSViewRepresentable {
    let processor: FrameProcessor

    func makeNSView(context: Context) -> MetalPreviewNSView {
        let view = MetalPreviewNSView()
        view.processor = processor
        processor.setDisplay(view)
        return view
    }

    func updateNSView(_ view: MetalPreviewNSView, context: Context) {}

    static func dismantleNSView(_ view: MetalPreviewNSView, coordinator: ()) {
        view.detach()
    }

    func makeCoordinator() {}
}

final class MetalPreviewNSView: NSView, FrameDisplay {
    nonisolated(unsafe) private let metalLayer = CAMetalLayer()
    nonisolated(unsafe) weak var processor: FrameProcessor?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func makeBackingLayer() -> CALayer {
        metalLayer.device = GPU.device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = false        // Core Image writes into the drawable
        metalLayer.colorspace = GPU.sRGB
        metalLayer.isOpaque = true
        metalLayer.maximumDrawableCount = 2        // lowest latency and memory
        return metalLayer
    }

    override func layout() {
        super.layout()
        metalLayer.drawableSize = convertToBacking(bounds).size
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        metalLayer.contentsScale = window?.backingScaleFactor ?? 2
        metalLayer.drawableSize = convertToBacking(bounds).size
    }

    func detach() { processor?.clearDisplay(self) }

    /// Shown behind transparent (background-removed) video.
    nonisolated private static let checkerboard = CIFilter(name: "CICheckerboardGenerator", parameters: [
        "inputColor0": CIColor(red: 0.42, green: 0.42, blue: 0.44),
        "inputColor1": CIColor(red: 0.30, green: 0.30, blue: 0.32),
        "inputWidth": 24,
    ])?.outputImage ?? CIImage(color: .gray)

    nonisolated func display(_ image: CIImage, mirrored: Bool, checkerboard: Bool) {
        let size = metalLayer.drawableSize
        guard size.width > 1, size.height > 1, !image.extent.isEmpty,
              let queue = GPU.queue, let drawable = metalLayer.nextDrawable(),
              let buffer = queue.makeCommandBuffer() else { return }

        let extent = image.extent
        let scale = min(size.width / extent.width, size.height / extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: mirrored ? -scale : scale, y: scale))
        let x = (size.width - scaled.extent.width) / 2, y = (size.height - scaled.extent.height) / 2
        let placed = scaled.transformed(by: CGAffineTransform(translationX: x - scaled.extent.minX, y: y - scaled.extent.minY))
        let bounds = CGRect(origin: .zero, size: size)
        let black = CIImage(color: .black).cropped(to: bounds)
        let backdrop = checkerboard ? Self.checkerboard.cropped(to: placed.extent).composited(over: black) : black
        let frame = placed.composited(over: backdrop)

        let destination = CIRenderDestination(mtlTexture: drawable.texture, commandBuffer: buffer)
        destination.isFlipped = MetalPreviewNSView.flipForMetal
        destination.colorSpace = GPU.sRGB
        _ = try? GPU.context.startTask(toRender: frame, to: destination)
        buffer.present(drawable)
        buffer.commit()
    }

    /// Core Image's origin is bottom-left; a Metal texture's is top-left.
    nonisolated static let flipForMetal = true
}
