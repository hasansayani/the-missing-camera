import CoreImage
import Vision

/// Person segmentation with Vision. Runs on the Neural Engine; the CPU only schedules it.
/// A sequence handler lets Vision smooth the matte between frames, so edges don't flicker.
nonisolated final class PersonSegmenter: @unchecked Sendable {
    private let handler = VNSequenceRequestHandler()
    private let request: VNGeneratePersonSegmentationRequest = {
        let request = VNGeneratePersonSegmentationRequest()
        // Half-float is the matte's native format: asking for 8-bit made Vision convert every
        // matte on the CPU (vConvert_Planar16F…). Core Image reads half-float directly on the GPU.
        request.outputPixelFormat = kCVPixelFormatType_OneComponent16Half
        request.qualityLevel = .balanced
        return request
    }()
    private var quality: SegmentationQuality = .balanced
    private var lastMask: CIImage?
    private var frame = 0

    /// `every`: run Vision on every Nth frame and reuse the matte in between (used above 30 fps).
    func mask(for buffer: CVPixelBuffer, quality: SegmentationQuality, every: Int) -> CIImage? {
        if quality != self.quality {
            request.qualityLevel = Self.level(quality)
            self.quality = quality
            lastMask = nil
        }
        frame &+= 1
        if frame % max(every, 1) != 0, let lastMask { return lastMask }
        do {
            try handler.perform([request], on: buffer)
            if let result = request.results?.first { lastMask = CIImage(cvPixelBuffer: result.pixelBuffer) }
        } catch {
            // Keep the previous matte for this frame rather than flashing the background.
        }
        return lastMask
    }

    func reset() { lastMask = nil }

    /// Highest-quality matte for a still photo.
    static func mask(for image: CIImage) -> CIImage? {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .accurate
        request.outputPixelFormat = kCVPixelFormatType_OneComponent16Half
        try? VNImageRequestHandler(ciImage: image).perform([request])
        return request.results?.first.map { CIImage(cvPixelBuffer: $0.pixelBuffer) }
    }

    private static func level(_ q: SegmentationQuality) -> VNGeneratePersonSegmentationRequest.QualityLevel {
        switch q {
        case .fast: .fast
        case .balanced: .balanced
        case .accurate: .accurate
        }
    }
}
