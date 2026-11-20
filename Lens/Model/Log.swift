import os

/// Structured logging via the unified logging system: near-zero cost when not being read,
/// and filterable in Console.app or with:
///   log stream --predicate 'subsystem == "local.dev.Lens"' --level debug
/// File paths are logged `.private` (redacted unless a profile enables private data).
nonisolated enum Log {
    static let subsystem = "local.dev.Lens"

    static let app = Logger(subsystem: subsystem, category: "app")
    static let session = Logger(subsystem: subsystem, category: "session")
    static let device = Logger(subsystem: subsystem, category: "device")
    static let photo = Logger(subsystem: subsystem, category: "photo")
    static let recording = Logger(subsystem: subsystem, category: "recording")
    static let pipeline = Logger(subsystem: subsystem, category: "pipeline")
    static let screen = Logger(subsystem: subsystem, category: "screen")
    static let virtualCamera = Logger(subsystem: subsystem, category: "virtualCamera")
    static let storage = Logger(subsystem: subsystem, category: "storage")

    /// Signposts for Instruments (Points of Interest): frame processing, photo capture.
    static let signposter = OSSignposter(subsystem: subsystem, category: .pointsOfInterest)
}
