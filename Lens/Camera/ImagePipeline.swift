import CoreImage
import Foundation
import Metal

/// One GPU device, one command queue, one Core Image context for the whole app.
/// `cacheIntermediates: false` stops Core Image from keeping per-frame intermediates, which matters for video.
nonisolated enum GPU {
    static let device: MTLDevice? = MTLCreateSystemDefaultDevice()
    static let queue: MTLCommandQueue? = device?.makeCommandQueue()
    static let context: CIContext = {
        let options: [CIContextOption: Any] = [.cacheIntermediates: false, .name: "Lens"]
        if let queue { return CIContext(mtlCommandQueue: queue, options: options) }
        return CIContext(options: options)
    }()
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    static let rec709 = CGColorSpace(name: CGColorSpace.itur_709)!
}

/// iOS-style photographic looks, built only from Core Image's built-in GPU filters.
nonisolated enum Look: String, CaseIterable, Codable, Sendable, Identifiable {
    case original, vivid, vividWarm, vividCool, dramatic, dramaticWarm, dramaticCool, mono, silvertone, noir
    var id: Self { self }

    var label: String {
        switch self {
        case .original: "Original"
        case .vivid: "Vivid"
        case .vividWarm: "Vivid Warm"
        case .vividCool: "Vivid Cool"
        case .dramatic: "Dramatic"
        case .dramaticWarm: "Dramatic Warm"
        case .dramaticCool: "Dramatic Cool"
        case .mono: "Mono"
        case .silvertone: "Silvertone"
        case .noir: "Noir"
        }
    }

    func apply(_ image: CIImage) -> CIImage {
        switch self {
        case .original: image
        case .vivid: Self.vivid(image)
        case .vividWarm: colorGain(Self.vivid(image), r: 1.08, g: 1, b: 0.9)
        case .vividCool: colorGain(Self.vivid(image), r: 0.92, g: 1, b: 1.08)
        case .dramatic: Self.dramatic(image)
        case .dramaticWarm: colorGain(Self.dramatic(image), r: 1.08, g: 1, b: 0.9)
        case .dramaticCool: colorGain(Self.dramatic(image), r: 0.92, g: 1, b: 1.08)
        case .mono: image.applyingFilter("CIPhotoEffectMono")
        case .silvertone:
            image.applyingFilter("CIPhotoEffectTonal")
                .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.1, kCIInputBrightnessKey: 0.03])
        case .noir: image.applyingFilter("CIPhotoEffectNoir")
        }
    }

    private static func vivid(_ image: CIImage) -> CIImage {
        image.applyingFilter("CIVibrance", parameters: ["inputAmount": 0.6])
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.12, kCIInputContrastKey: 1.05])
    }

    private static func dramatic(_ image: CIImage) -> CIImage {
        image.applyingFilter("CIHighlightShadowAdjust", parameters: ["inputHighlightAmount": 0.75, "inputShadowAmount": -0.2])
            .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.2, kCIInputSaturationKey: 0.85])
    }
}

/// Per-channel gain. Deterministic warm/cool and white-balance shifts.
nonisolated func colorGain(_ image: CIImage, r: CGFloat, g: CGFloat, b: CGFloat) -> CIImage {
    image.applyingFilter("CIColorMatrix", parameters: [
        "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0),
        "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
        "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0),
    ])
}

/// A 3D .cube LUT (Resolve/Premiere/LUTCalc format) applied by the GPU via CIColorCube.
nonisolated final class CubeLUT: @unchecked Sendable {
    let name: String
    let dimension: Int
    let data: Data

    init(url: URL) throws {
        let text = try String(contentsOf: url, encoding: .utf8)
        var size = 0
        var values: [Float] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("TITLE") || line.hasPrefix("DOMAIN_") { continue }
            if line.hasPrefix("LUT_1D_SIZE") { throw LensError.lutUnsupported }
            if line.hasPrefix("LUT_3D_SIZE") {
                size = Int(line.split(whereSeparator: \.isWhitespace).last ?? "") ?? 0
                values.reserveCapacity(size * size * size * 4)
                continue
            }
            let parts = line.split(whereSeparator: \.isWhitespace).compactMap { Float($0) }
            if parts.count == 3 { values += [parts[0], parts[1], parts[2], 1] }
        }
        guard (2...128).contains(size), values.count == size * size * size * 4 else { throw LensError.lutInvalid }
        dimension = size
        data = values.withUnsafeBufferPointer { Data(buffer: $0) }
        name = url.deletingPathExtension().lastPathComponent
    }

    func apply(_ image: CIImage) -> CIImage {
        image.applyingFilter("CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": dimension,
            "inputCubeData": data,
            "inputColorSpace": GPU.sRGB,
        ])
    }
}

/// Background replacement settings, resolved for the GPU.
nonisolated struct BackgroundSpec: @unchecked Sendable {
    var mode: BackgroundMode
    var color: CIColor
    var image: CIImage?
    var blur: Double
    var quality: SegmentationQuality
    var transparent: Bool { mode == .transparent }
}

/// Everything that changes the recorded image: background, digital zoom, exposure, white balance,
/// look, LUT and the custom output crop.
nonisolated struct ImagePipeline: @unchecked Sendable {
    var look: Look = .original
    var lut: CubeLUT?
    var exposure: Float = 0       // EV
    var temperature: Float = 0    // -1 (cool) … +1 (warm)
    var tint: Float = 0           // -1 (green) … +1 (magenta)
    var zoom: CGFloat = 1
    /// Custom output size (crop + scale), and where the crop sits (0…1, y = 0 is the top).
    var output: Dims?
    var cropCenter = CGPoint(x: 0.5, y: 0.5)
    var background: BackgroundSpec?

    var altersImage: Bool {
        look != .original || lut != nil || exposure != 0 || temperature != 0 || tint != 0 || zoom > 1.001
            || output != nil || background != nil
    }

    /// Person over the chosen background. `mask` is Vision's person matte at any resolution.
    func composite(_ image: CIImage, mask: CIImage) -> CIImage {
        guard let background else { return image }
        let e = image.extent
        let matte = mask
            .transformed(by: CGAffineTransform(translationX: e.minX, y: e.minY)
                .scaledBy(x: e.width / mask.extent.width, y: e.height / mask.extent.height)
                .translatedBy(x: -mask.extent.minX, y: -mask.extent.minY))
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 1.2)     // soften the edge so hair doesn't look cut out
            .cropped(to: e)
        let backdrop: CIImage
        switch background.mode {
        case .blur:
            // Blur at quarter resolution: ~16× less GPU work, visually identical for a strong blur.
            let quarter = CGAffineTransform(scaleX: 0.25, y: 0.25)
            backdrop = image.transformed(by: quarter).clampedToExtent()
                .applyingGaussianBlur(sigma: background.blur / 4)
                .transformed(by: quarter.inverted())
                .cropped(to: e)
        case .color:
            backdrop = CIImage(color: background.color).cropped(to: e)
        case .image:
            if let picture = background.image { backdrop = aspectFill(picture, into: e) }
            else { backdrop = CIImage(color: .black).cropped(to: e) }
        case .transparent, .off:
            backdrop = CIImage(color: .clear).cropped(to: e)
        }
        return image.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: backdrop, kCIInputMaskImageKey: matte,
        ])
    }

    func apply(_ image: CIImage) -> CIImage {
        let extent = image.extent
        var out = image
        if zoom > 1.001 {
            let w = extent.width / zoom, h = extent.height / zoom
            let crop = CGRect(x: extent.midX - w / 2, y: extent.midY - h / 2, width: w, height: h)
            out = out.cropped(to: crop).transformed(by:
                CGAffineTransform(translationX: extent.minX, y: extent.minY)
                    .scaledBy(x: zoom, y: zoom)
                    .translatedBy(x: -crop.minX, y: -crop.minY))
        }
        if exposure != 0 {
            out = out.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: exposure])
        }
        if temperature != 0 || tint != 0 {
            let t = CGFloat(temperature) * 0.12, g = CGFloat(tint) * 0.08
            out = colorGain(out, r: 1 + t, g: 1 - g, b: 1 - t)
        }
        out = look.apply(out)
        if let lut { out = lut.apply(out) }
        out = out.cropped(to: extent)

        if let output, output.width > 0, output.height > 0 {
            // Largest rect of the target aspect, slid to the crop centre, then scaled to the exact size.
            var rect = centeredRect(in: extent, ratio: CGFloat(output.width) / CGFloat(output.height))
            rect.origin.x = extent.minX + (extent.width - rect.width) * cropCenter.x
            rect.origin.y = extent.minY + (extent.height - rect.height) * (1 - cropCenter.y)
            let scale = CGFloat(output.width) / rect.width
            out = out.cropped(to: rect)
                .transformed(by: CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: -rect.minX, y: -rect.minY))
                .cropped(to: CGRect(x: 0, y: 0, width: Int(output.width), height: Int(output.height)))
        }
        return out
    }
}

nonisolated func aspectFill(_ image: CIImage, into rect: CGRect) -> CIImage {
    let e = image.extent
    guard e.width > 0, e.height > 0 else { return image }
    let s = max(rect.width / e.width, rect.height / e.height)
    let scaled = image.transformed(by: CGAffineTransform(scaleX: s, y: s))
    let dx = rect.midX - scaled.extent.midX, dy = rect.midY - scaled.extent.midY
    return scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy)).cropped(to: rect)
}

/// Monitoring aids drawn only on the viewfinder, never recorded.
nonisolated struct MonitorOptions: Sendable, Equatable {
    var zebras = false
    var zebraLevel: Float = 0.95
    var peaking = false
    var histogram = false
    var mirror = true
}

nonisolated enum Monitor {
    static let stripes: CIImage = {
        let filter = CIFilter(name: "CIStripesGenerator", parameters: [
            "inputColor0": CIColor(red: 1, green: 1, blue: 1, alpha: 0.9),
            "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0.9),
            "inputWidth": 5,
        ])
        return (filter?.outputImage ?? CIImage.empty()).transformed(by: CGAffineTransform(rotationAngle: .pi / 4))
    }()

    static func luma(_ image: CIImage) -> CIImage {
        let y = CIVector(x: 0.2126, y: 0.7152, z: 0.0722, w: 0)
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": y, "inputGVector": y, "inputBVector": y,
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        ])
    }

    /// Diagonal stripes over everything brighter than `level` (0…1).
    static func zebras(_ image: CIImage, level: Float) -> CIImage {
        let mask = luma(image).applyingFilter("CIColorThreshold", parameters: ["inputThreshold": level])
        return stripes.cropped(to: image.extent).applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: image, kCIInputMaskImageKey: mask,
        ])
    }

    /// Green highlights on in-focus (high-contrast) edges, computed at half resolution.
    static func peaking(_ image: CIImage) -> CIImage {
        let half = image.transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
        let edges = luma(half)
            .applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: 6])
            .applyingFilter("CIColorThreshold", parameters: ["inputThreshold": 0.35])
            .transformed(by: CGAffineTransform(scaleX: 2, y: 2))
            .cropped(to: image.extent)
        let green = CIImage(color: CIColor(red: 0.15, green: 1, blue: 0.25)).cropped(to: image.extent)
        return green.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: image, kCIInputMaskImageKey: edges,
        ])
    }
}

nonisolated enum PhotoAspect: String, CaseIterable, Codable, Sendable {
    case native, fourThree, sixteenNine, square
    var label: String {
        switch self {
        case .native: "Full"
        case .fourThree: "4:3"
        case .sixteenNine: "16:9"
        case .square: "1:1"
        }
    }
    var ratio: CGFloat? {
        switch self {
        case .native: nil
        case .fourThree: 4.0 / 3
        case .sixteenNine: 16.0 / 9
        case .square: 1
        }
    }
}

/// Largest centered rect of `ratio` (w/h) inside `rect`.
nonisolated func centeredRect(in rect: CGRect, ratio: CGFloat) -> CGRect {
    var size = rect.size
    if size.width / size.height > ratio { size.width = size.height * ratio } else { size.height = size.width / ratio }
    return CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height)
}

/// Applies look/LUT/zoom/exposure and aspect crop to a captured still. Only runs when something changes the image.
nonisolated enum PhotoProcessor {
    /// Returns the encoded photo and its format. A transparent background forces PNG (keeps alpha).
    static func process(_ data: Data, format: PhotoFormat, pipeline: ImagePipeline,
                        aspect: PhotoAspect) -> (Data, PhotoFormat) {
        guard pipeline.altersImage || aspect.ratio != nil,
              var image = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return (data, format) }
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        var format = format
        if pipeline.background != nil, let mask = PersonSegmenter.mask(for: image) {
            image = pipeline.composite(image, mask: mask)
            if pipeline.background?.transparent == true { format = .png }
        }
        image = pipeline.apply(image)
        if let ratio = aspect.ratio {
            // Round to the nearest pixel. `.integral` rounds outward, making e.g. a 16:9 crop
            // of 400×300 come out 400×226 (caught by PhotoProcessingTests.aspectCrop).
            let r = centeredRect(in: image.extent, ratio: ratio)
            let crop = CGRect(x: r.minX.rounded(), y: r.minY.rounded(), width: r.width.rounded(), height: r.height.rounded())
            image = image.cropped(to: crop).transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
        }
        let space = image.colorSpace ?? GPU.sRGB
        let ctx = GPU.context
        let encoded: Data? = switch format {
        case .heic: ctx.heifRepresentation(of: image, format: .RGBA8, colorSpace: space,
                                           options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.9])
        case .jpeg: ctx.jpegRepresentation(of: image, colorSpace: space,
                                           options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.92])
        case .png: ctx.pngRepresentation(of: image, format: .RGBA8, colorSpace: space)
        }
        return encoded.map { ($0, format) } ?? (data, format)
    }
}
