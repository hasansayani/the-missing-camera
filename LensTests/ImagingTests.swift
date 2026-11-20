import CoreImage
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Lens

/// Renders one pixel of an image (GPU) for colour assertions.
private func pixel(_ image: CIImage, at point: CGPoint = .zero) -> [Float] {
    var px = [Float](repeating: 0, count: 4)
    GPU.context.render(image, toBitmap: &px, rowBytes: 16, bounds: CGRect(origin: point, size: CGSize(width: 1, height: 1)),
                       format: .RGBAf, colorSpace: nil)
    return px
}

private func solid(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, size: CGSize = CGSize(width: 400, height: 300)) -> CIImage {
    CIImage(color: CIColor(red: r, green: g, blue: b)).cropped(to: CGRect(origin: .zero, size: size))
}

@Suite("Geometry helpers")
struct GeometryTests {
    @Test func centeredRectFitsRatio() {
        let r = centeredRect(in: CGRect(x: 0, y: 0, width: 1920, height: 1080), ratio: 1)
        #expect(r == CGRect(x: 420, y: 0, width: 1080, height: 1080))
        let tall = centeredRect(in: CGRect(x: 0, y: 0, width: 1920, height: 1080), ratio: 9.0 / 16)
        #expect(abs(tall.width - 607.5) < 0.01 && tall.height == 1080)
    }

    @Test func aspectFillCoversTarget() {
        let target = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let filled = aspectFill(solid(1, 0, 0, size: CGSize(width: 500, height: 500)), into: target)
        #expect(filled.extent == target)
    }
}

@Suite("Image pipeline")
struct PipelineTests {
    @Test func defaultPipelineDoesNothing() {
        #expect(!ImagePipeline().altersImage)
    }

    @Test func eachSettingMarksTheImageAltered() {
        var p = ImagePipeline(); p.look = .noir; #expect(p.altersImage)
        p = ImagePipeline(); p.exposure = 0.5; #expect(p.altersImage)
        p = ImagePipeline(); p.zoom = 2; #expect(p.altersImage)
        p = ImagePipeline(); p.output = Dims(width: 100, height: 100); #expect(p.altersImage)
        p = ImagePipeline(); p.background = BackgroundSpec(mode: .blur, color: .black, image: nil, blur: 10, quality: .fast)
        #expect(p.altersImage)
    }

    @Test func zoomKeepsTheFrameSize() {
        var p = ImagePipeline(); p.zoom = 3
        let out = p.apply(solid(0.5, 0.5, 0.5, size: CGSize(width: 1920, height: 1080)))
        #expect(out.extent == CGRect(x: 0, y: 0, width: 1920, height: 1080))
    }

    @Test(arguments: [Dims(width: 1080, height: 1080), Dims(width: 1080, height: 1920), Dims(width: 2560, height: 1080), Dims(width: 640, height: 360)])
    func customOutputHasExactSize(size: Dims) {
        var p = ImagePipeline(); p.output = size
        let out = p.apply(solid(0.2, 0.4, 0.6, size: CGSize(width: 1920, height: 1440)))
        #expect(out.extent == CGRect(x: 0, y: 0, width: Int(size.width), height: Int(size.height)))
    }

    @Test func cropCentreSelectsTheRightSide() {
        // Left half red, right half blue; a square crop pushed fully right must be all blue.
        let left = solid(1, 0, 0, size: CGSize(width: 960, height: 1080))
        let right = solid(0, 0, 1, size: CGSize(width: 960, height: 1080)).transformed(by: CGAffineTransform(translationX: 960, y: 0))
        var p = ImagePipeline(); p.output = Dims(width: 100, height: 100); p.cropCenter = CGPoint(x: 1, y: 0.5)
        let out = p.apply(right.composited(over: left))
        let c = pixel(out, at: CGPoint(x: 50, y: 50))
        #expect(c[2] > 0.9 && c[0] < 0.1)
        p.cropCenter = CGPoint(x: 0, y: 0.5)
        let c2 = pixel(p.apply(right.composited(over: left)), at: CGPoint(x: 50, y: 50))
        #expect(c2[0] > 0.9 && c2[2] < 0.1)
    }

    @Test func monoLookRemovesColour() {
        var p = ImagePipeline(); p.look = .mono
        let c = pixel(p.apply(solid(1, 0, 0)), at: CGPoint(x: 10, y: 10))
        #expect(abs(c[0] - c[1]) < 0.02 && abs(c[1] - c[2]) < 0.02)
    }

    @Test func warmthRaisesRedAndLowersBlue() {
        var p = ImagePipeline(); p.temperature = 1
        let c = pixel(p.apply(solid(0.5, 0.5, 0.5)), at: CGPoint(x: 10, y: 10))
        #expect(c[0] > c[2])
    }

    @Test func compositeUsesTheMatte() {
        // Matte: white (person) on the left half, black on the right. Backdrop: solid green.
        let matte = solid(1, 1, 1, size: CGSize(width: 50, height: 100))
            .composited(over: solid(0, 0, 0, size: CGSize(width: 100, height: 100)))
        var p = ImagePipeline()
        p.background = BackgroundSpec(mode: .color, color: CIColor(red: 0, green: 1, blue: 0), image: nil, blur: 0, quality: .fast)
        let out = p.composite(solid(1, 0, 0, size: CGSize(width: 400, height: 400)), mask: matte)
        #expect(out.extent == CGRect(x: 0, y: 0, width: 400, height: 400))
        let person = pixel(out, at: CGPoint(x: 50, y: 200)), backdrop = pixel(out, at: CGPoint(x: 350, y: 200))
        #expect(person[0] > 0.9 && person[1] < 0.1)
        #expect(backdrop[1] > 0.9 && backdrop[0] < 0.1)
    }

    @Test func transparentBackgroundHasZeroAlpha() {
        let matte = solid(0, 0, 0, size: CGSize(width: 64, height: 64))   // nobody in frame
        var p = ImagePipeline()
        p.background = BackgroundSpec(mode: .transparent, color: .black, image: nil, blur: 0, quality: .fast)
        let c = pixel(p.composite(solid(1, 1, 1), mask: matte), at: CGPoint(x: 100, y: 100))
        #expect(c[3] < 0.01)
    }
}

@Suite("Monitoring overlays")
struct MonitorTests {
    @Test func overlaysKeepTheFrame() {
        let image = solid(0.98, 0.98, 0.98, size: CGSize(width: 640, height: 360))
        #expect(Monitor.zebras(image, level: 0.9).extent == image.extent)
        #expect(Monitor.peaking(image).extent == image.extent)
    }

    @Test func lumaIsGrey() {
        let c = pixel(Monitor.luma(solid(0, 1, 0)), at: CGPoint(x: 5, y: 5))
        #expect(abs(c[0] - c[2]) < 0.001 && c[0] > 0.6)   // green is ~71% luminance (Rec.709)
    }
}

@Suite("LUTs")
struct LUTTests {
    private func write(_ text: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lens-\(UUID().uuidString).cube")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// A 2×2×2 LUT that inverts colours (red varies fastest, as in the .cube spec).
    private let invert = """
    # comment
    TITLE "Invert"
    LUT_3D_SIZE 2
    DOMAIN_MIN 0 0 0
    1 1 1
    0 1 1
    1 0 1
    0 0 1
    1 1 0
    0 1 0
    1 0 0
    0 0 0
    """

    @Test func parsesA3DCube() throws {
        let lut = try CubeLUT(url: write(invert))
        #expect(lut.dimension == 2 && lut.data.count == 8 * 4 * MemoryLayout<Float>.size)
    }

    @Test func appliesOnTheGPU() throws {
        let lut = try CubeLUT(url: write(invert))
        let c = pixel(lut.apply(solid(1, 0, 0)), at: CGPoint(x: 1, y: 1))
        #expect(c[0] < 0.05 && c[1] > 0.95 && c[2] > 0.95)   // red → cyan
    }

    @Test func rejects1DLUTs() throws {
        let url = try write("LUT_1D_SIZE 2\n0 0 0\n1 1 1\n")
        #expect(throws: LensError.self) { try CubeLUT(url: url) }
    }

    @Test func rejectsWrongEntryCount() throws {
        let url = try write("LUT_3D_SIZE 2\n0 0 0\n1 1 1\n")
        #expect(throws: LensError.self) { try CubeLUT(url: url) }
    }
}

@Suite("Photo processing")
struct PhotoProcessingTests {
    private func jpeg(width: Int, height: Int) -> Data {
        GPU.context.jpegRepresentation(of: solid(0.3, 0.5, 0.7, size: CGSize(width: width, height: height)),
                                       colorSpace: GPU.sRGB, options: [:])!
    }

    private func size(of data: Data) -> CGSize {
        let source = CGImageSourceCreateWithData(data as CFData, nil)!
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as! [CFString: Any]
        return CGSize(width: props[kCGImagePropertyPixelWidth] as! Int, height: props[kCGImagePropertyPixelHeight] as! Int)
    }

    @Test func untouchedPhotoIsReturnedAsIs() {
        let data = jpeg(width: 400, height: 300)
        let (out, format) = PhotoProcessor.process(data, format: .jpeg, pipeline: ImagePipeline(), aspect: .native)
        #expect(out == data && format == .jpeg)
    }

    @Test(arguments: [(PhotoAspect.square, CGSize(width: 300, height: 300)), (.sixteenNine, CGSize(width: 400, height: 225))])
    func aspectCrop(aspect: PhotoAspect, expected: CGSize) {
        let (out, _) = PhotoProcessor.process(jpeg(width: 400, height: 300), format: .jpeg, pipeline: ImagePipeline(), aspect: aspect)
        #expect(size(of: out) == expected)
    }

    @Test func pngStaysPNG() {
        var p = ImagePipeline(); p.look = .vivid
        let (out, format) = PhotoProcessor.process(jpeg(width: 200, height: 200), format: .png, pipeline: p, aspect: .native)
        let type = CGImageSourceGetType(CGImageSourceCreateWithData(out as CFData, nil)!) as String?
        #expect(format == .png && type == UTType.png.identifier)
    }
}

@Suite("GPU")
struct GPUTests {
    @Test func metalIsAvailable() {
        #expect(GPU.device != nil && GPU.queue != nil)
    }
}
