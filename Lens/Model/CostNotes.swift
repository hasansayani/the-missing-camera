import Foundation

/// Features with a measurable CPU/memory cost. The numbers are measured on this Mac
/// (Release build, iPhone via Continuity Camera; see REPORT.md), not estimates.
nonisolated enum CostNote: String, CaseIterable, Sendable, Identifiable {
    case backgroundRemoval, imageProcessing, histogram, monitoring, retimedRecording, customFrameRate, virtualCamera

    var id: String { rawValue }

    var title: String {
        switch self {
        case .backgroundRemoval: "Background removal is the heaviest feature"
        case .imageProcessing: "Looks, LUTs, adjustments, zoom & custom size use the GPU pipeline"
        case .histogram: "The histogram needs camera frames"
        case .monitoring: "Zebras and focus peaking draw every frame"
        case .retimedRecording: "Time-lapse and Slo-mo process frames in Lens"
        case .customFrameRate: "This frame rate isn’t native to the camera"
        case .virtualCamera: "Lens Camera sends every frame to other apps"
        }
    }

    var message: String {
        switch self {
        case .backgroundRemoval:
            "A person-segmentation model runs on the video. Measured: about +35% CPU and +100 MB memory (≈55–60% CPU total with an iPhone camera). The system’s Portrait or Background Replacement (Effects chip) costs Lens far less."
        case .imageProcessing:
            "The viewfinder switches from the zero-cost preview layer to Lens’s Metal renderer, and video records through the processed path. Measured: about +15% CPU and +25 MB."
        case .histogram:
            "Frames are delivered to Lens and analysed on the GPU 6× a second. Measured: about +10% CPU."
        case .monitoring:
            "The overlays are rendered on the GPU for every frame, using the Metal viewfinder. Measured: about +15% CPU."
        case .retimedRecording:
            "Frames go through Lens’s own recorder instead of the hardware movie writer. Measured: about +10% CPU while this mode is open."
        case .customFrameRate:
            "The camera runs at the next native rate and Lens keeps exactly the frames you asked for, so recording uses the processed path: about +10% CPU."
        case .virtualCamera:
            "Each frame is scaled on the GPU and handed to the extension: about +10–15% CPU, and the camera stays on while Lens is hidden."
        }
    }
}
