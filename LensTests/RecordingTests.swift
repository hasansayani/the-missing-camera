import AVFoundation
import Foundation
import Testing
@testable import Lens

private func frame(width: Int = 128, height: Int = 128) -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    let attrs: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]]
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attrs as CFDictionary, &buffer)
    return buffer!
}

private func tempURL(_ ext: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("lens-test-\(UUID().uuidString).\(ext)")
}

private let h264: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.h264]

private func pts(_ i: Int, fps: Int32) -> CMTime { CMTime(value: CMTimeValue(i), timescale: fps) }

/// Feeds `count` frames at `fps`, appending only those the recorder wants. Returns how many were kept.
@discardableResult
private func feed(_ recorder: AssetRecorder, count: Int, fps: Int32) -> Int {
    let buffer = frame()
    var kept = 0
    for i in 0..<count where recorder.wantsFrame(at: pts(i, fps: fps)) {
        recorder.appendVideo(buffer, pts: pts(i, fps: fps))
        kept += 1
        Thread.sleep(forTimeInterval: 0.002)   // let the encoder keep up (real-time input)
    }
    return kept
}

private func duration(_ url: URL) async throws -> Double {
    try await AVURLAsset(url: url).load(.duration).seconds
}

@Suite("Recorder", .serialized)
struct RecorderTests {
    @Test func decimates30To24ExactlyWithoutDrift() throws {
        let recorder = try AssetRecorder(url: tempURL("mov"), fileType: .mov, videoSettings: h264, audioSettings: nil,
                                         timing: .realtime, frameRateLimit: 24)
        var kept = 0
        for i in 0..<300 where recorder.wantsFrame(at: pts(i, fps: 30)) { kept += 1 }   // 10 s of 30 fps
        #expect(abs(kept - 240) <= 1)   // 10 s × 24 fps
    }

    @Test func noLimitKeepsEveryFrame() throws {
        let recorder = try AssetRecorder(url: tempURL("mov"), fileType: .mov, videoSettings: h264, audioSettings: nil, timing: .realtime)
        #expect((0..<90).allSatisfy { recorder.wantsFrame(at: pts($0, fps: 30)) })
    }

    @Test func realtimeRecordingHasTheRightDuration() async throws {
        let url = tempURL("mov")
        let recorder = try AssetRecorder(url: url, fileType: .mov, videoSettings: h264, audioSettings: nil, timing: .realtime)
        feed(recorder, count: 60, fps: 30)   // 2 s
        let error = await recorder.finish()
        #expect(error == nil)
        #expect(abs(try await duration(url) - 2) < 0.1)
    }

    @Test func fixedIntervalTimeLapseKeepsOneFramePerSecond() async throws {
        let url = tempURL("mov")
        let recorder = try AssetRecorder(url: url, fileType: .mov, videoSettings: h264, audioSettings: nil,
                                         timing: .timeLapse(interval: 1))
        let kept = feed(recorder, count: 300, fps: 30)   // 10 s of capture
        #expect(kept == 10)
        _ = await recorder.finish()
        #expect(abs(try await duration(url) - 10.0 / 30) < 0.05)   // 10 frames played at 30 fps
    }

    @Test func slowMotionStretchesTime() async throws {
        let url = tempURL("mov")
        let recorder = try AssetRecorder(url: url, fileType: .mov, videoSettings: h264, audioSettings: nil,
                                         timing: .slowMotion(factor: 4))
        feed(recorder, count: 120, fps: 120)   // 1 s at 120 fps
        _ = await recorder.finish()
        #expect(abs(try await duration(url) - 4) < 0.1)   // plays 4× slower
    }

    @Test func emptyRecordingReportsNothingRecorded() async throws {
        let recorder = try AssetRecorder(url: tempURL("mov"), fileType: .mov, videoSettings: h264, audioSettings: nil, timing: .realtime)
        let error = await recorder.finish()
        #expect((error as? LensError).map { if case .nothingRecorded = $0 { true } else { false } } == true)
    }

    @Test func noFramesAcceptedAfterFinish() async throws {
        let recorder = try AssetRecorder(url: tempURL("mov"), fileType: .mov, videoSettings: h264, audioSettings: nil, timing: .realtime)
        feed(recorder, count: 10, fps: 30)
        _ = await recorder.finish()
        #expect(!recorder.wantsFrame(at: pts(11, fps: 30)))
    }

    @Test func alphaRecordingUsesBGRABuffers() throws {
        let recorder = try AssetRecorder(url: tempURL("mov"), fileType: .mov,
                                         videoSettings: [AVVideoCodecKey: AVVideoCodecType.proRes4444],
                                         audioSettings: nil, timing: .realtime, alpha: true)
        let buffer = try #require(recorder.makePixelBuffer(width: 64, height: 64, pts: .zero))
        #expect(CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA)
    }
}

@Suite("Saving & editing", .serialized)
struct MediaSaverTests {
    private func makeMovie(seconds: Int = 2) async throws -> URL {
        let url = tempURL("mov")
        let recorder = try AssetRecorder(url: url, fileType: .mov, videoSettings: h264, audioSettings: nil, timing: .realtime)
        feed(recorder, count: seconds * 30, fps: 30)
        _ = await recorder.finish()
        return url
    }

    @Test func uniqueNamesNeverOverwrite() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lens-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let first = MediaSaver.uniqueURL(in: folder, ext: "heic")
        try Data().write(to: first)
        let second = MediaSaver.uniqueURL(in: folder, ext: "heic")
        #expect(first != second && second.lastPathComponent.hasSuffix(" 2.heic"))
        #expect(first.lastPathComponent.hasPrefix("Lens "))
    }

    @Test func storeMovesIntoTheFolder() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lens-\(UUID().uuidString)")
        let temp = tempURL("jpg")
        try Data([0xFF, 0xD8, 0xFF]).write(to: temp)
        let saved = try #require(try await MediaSaver.store(temp, kind: .photo,
                                                            target: SaveTarget(destination: .folder, photoFolder: folder, videoFolder: folder)))
        #expect(FileManager.default.fileExists(atPath: saved.path) && !FileManager.default.fileExists(atPath: temp.path))
    }

    @Test func remuxToMP4KeepsDuration() async throws {
        let mov = try await makeMovie()
        let mp4 = try await MediaSaver.remuxToMP4(mov)
        #expect(mp4.pathExtension == "mp4" && !FileManager.default.fileExists(atPath: mov.path))
        #expect(abs(try await duration(mp4) - 2) < 0.1)
    }

    @Test func losslessTrimShortensTheClip() async throws {
        let mov = try await makeMovie(seconds: 3)
        let trimmed = try await MediaSaver.trim(mov, from: CMTime(seconds: 1, preferredTimescale: 600),
                                                to: CMTime(seconds: 2, preferredTimescale: 600))
        #expect(trimmed.lastPathComponent.contains("(Trimmed)"))
        #expect(abs(try await duration(trimmed) - 1) < 0.15)
    }

    @Test func thumbnailsAreSmall() async throws {
        let movie = try await makeMovie()
        let thumb = try #require(await Thumbnailer.movieFrame(at: movie))
        #expect(max(thumb.width, thumb.height) <= Thumbnailer.maxPixel)
    }
}
