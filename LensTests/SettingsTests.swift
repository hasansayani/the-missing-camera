import AVFoundation
import Foundation
import Testing
@testable import Lens

@Suite("Bitrate ladder")
struct BitrateTests {
    @Test func autoLetsTheEncoderChoose() {
        #expect(targetBitrate(width: 1920, height: 1080, fps: 30, codec: .h264, preset: .auto) == nil)
    }

    @Test func standard1080p30H264IsAbout9Mbps() throws {
        let bits = try #require(targetBitrate(width: 1920, height: 1080, fps: 30, codec: .h264, preset: .standard))
        #expect(abs(bits - 9_331_200) < 1_000)
    }

    @Test func hevcUses60PercentOfH264() throws {
        let h264 = try #require(targetBitrate(width: 3840, height: 2160, fps: 30, codec: .h264, preset: .high))
        let hevc = try #require(targetBitrate(width: 3840, height: 2160, fps: 30, codec: .hevc, preset: .high))
        #expect(abs(Double(hevc) / Double(h264) - 0.6) < 0.001)
    }

    @Test func presetsIncreaseMonotonically() throws {
        let values = try [BitratePreset.low, .standard, .high, .max].map {
            try #require(targetBitrate(width: 1920, height: 1080, fps: 30, codec: .h264, preset: $0))
        }
        #expect(values == values.sorted() && Set(values).count == values.count)
    }

    @Test func frameRateScalesBySquareRoot() throws {
        let at30 = try #require(targetBitrate(width: 1920, height: 1080, fps: 30, codec: .h264, preset: .standard))
        let at120 = try #require(targetBitrate(width: 1920, height: 1080, fps: 120, codec: .h264, preset: .standard))
        #expect(abs(Double(at120) / Double(at30) - 2) < 0.001)   // sqrt(120/30) = 2
    }

    @Test func clampsToSaneRange() throws {
        let tiny = try #require(targetBitrate(width: 16, height: 16, fps: 1, codec: .hevc, preset: .low))
        let huge = try #require(targetBitrate(width: 8192, height: 8192, fps: 240, codec: .h264, preset: .max))
        #expect(tiny == 1_000_000)
        #expect(huge == 400_000_000)
    }
}

@Suite("Dims")
struct DimsTests {
    @Test(arguments: [
        (Dims(width: 7680, height: 4320), "8K"), (Dims(width: 3840, height: 2160), "4K"),
        (Dims(width: 1920, height: 1080), "HD"), (Dims(width: 1280, height: 720), "720p"),
        (Dims(width: 640, height: 480), "640×480"),
    ])
    func labels(dims: Dims, label: String) {
        #expect(dims.label == label)
    }

    @Test func comparesByArea() {
        #expect(Dims(width: 1280, height: 720) < Dims(width: 1920, height: 1080))
        #expect(Dims(width: 1920, height: 1080).detail == "1920×1080")
    }
}

@Suite("Codecs")
struct CodecTests {
    @Test(arguments: [
        (VideoCodec.h264, "avc1"), (.hevc, "hvc1"), (.hevcAlpha, "muxa"), (.proRes422, "apcn"), (.proRes4444, "ap4h"),
    ])
    func fourCCMatchesVideoToolbox(codec: VideoCodec, code: String) {
        let expected = code.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        #expect(codec.fourCC == expected)
    }

    @Test func capabilityFlags() {
        #expect(VideoCodec.proRes422.isProRes && !VideoCodec.hevcAlpha.isProRes)
        #expect(!VideoCodec.proRes422HQ.supportsBitrate && VideoCodec.hevcAlpha.supportsBitrate)
        #expect(VideoCodec.h264.supportsMP4 && !VideoCodec.hevcAlpha.supportsMP4 && !VideoCodec.proRes4444.supportsMP4)
        #expect(VideoCodec.hevcAlpha.supportsAlpha && VideoCodec.proRes4444.supportsAlpha && !VideoCodec.hevc.supportsAlpha)
    }

    @Test func thisMacHasAtLeastH264() {
        #expect(CaptureEngine.encoders[.h264] != nil)
    }
}

@Suite("Preferences")
struct PreferencesTests {
    private func makeDefaults() -> UserDefaults {
        let name = "LensTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func roundTrips() {
        let defaults = makeDefaults()
        var prefs = Preferences()
        prefs.mode = .slowMo
        prefs.customOutput = Dims(width: 1080, height: 1920)
        prefs.background = .transparent
        prefs.mutedCostNotes = ["histogram"]
        prefs.save(to: defaults)
        #expect(Preferences.load(from: defaults) == prefs)
    }

    @Test func missingKeysFallBackToDefaultsWithoutLosingOthers() throws {
        let defaults = makeDefaults()
        // An "old version" blob with only two keys.
        let old = try JSONSerialization.data(withJSONObject: ["mode": "video", "fps": 24.0])
        defaults.set(old, forKey: "preferences.v1")
        let prefs = Preferences.load(from: defaults)
        #expect(prefs.mode == .video && prefs.fps == 24)
        #expect(prefs.background == .off && prefs.codec == .hevc)   // new keys get defaults
    }

    @Test func corruptDataGivesDefaults() {
        let defaults = makeDefaults()
        defaults.set(Data("not json".utf8), forKey: "preferences.v1")
        #expect(Preferences.load(from: defaults) == Preferences())
    }
}

@Suite("Enums & notes")
struct EnumTests {
    @Test func timeLapseIntervals() {
        #expect(TimeLapseInterval.auto.seconds == nil && TimeLapseInterval.half.seconds == 0.5)
        #expect(TimeLapseInterval.thirty.label == "30 s" && TimeLapseInterval.half.label == "½ s")
    }

    @Test func aspectGuides() {
        #expect(AspectGuide.off.ratio == nil && AspectGuide.scope.ratio == 2.39 && AspectGuide.square.ratio == 1)
    }

    @Test func flashMapsToAVFoundation() {
        #expect(FlashSetting.off.avMode == .off && FlashSetting.auto.avMode == .auto && FlashSetting.on.avMode == .on)
    }

    @Test func photoQualityOrderingMatchesAVFoundation() {
        let raw = PhotoQuality.allCases.map(\.avValue.rawValue)
        #expect(raw == raw.sorted())
    }

    @Test func everyCostNoteHasText() {
        for note in CostNote.allCases {
            #expect(!note.title.isEmpty && note.message.count > 40, "\(note)")
        }
        #expect(Set(CostNote.allCases.map(\.title)).count == CostNote.allCases.count)
    }

    @Test func modeProperties() {
        #expect(CaptureMode.allCases.filter(\.isVideo) == [.timeLapse, .slowMo, .video])
        #expect(!CaptureMode.photo.records && CaptureMode.screen.records)
        #expect(Set(CaptureMode.allCases.map(\.title)).count == CaptureMode.allCases.count)
    }

    @Test func reactionTableIsComplete() {
        #expect(ReactionInfo.all.count == 8)
        #expect(Set(ReactionInfo.all.map(\.raw)).count == 8)
    }
}
