import AVKit
import QuickLookThumbnailing
import SwiftUI

nonisolated struct MediaItem: Identifiable, Hashable, Sendable {
    let url: URL
    let date: Date
    var id: URL { url }
    var kind: MediaKind {
        switch url.pathExtension.lowercased() {
        case "mov", "mp4": .video
        case "m4a", "wav": .audio
        default: .photo
        }
    }
    static let extensions: Set<String> = ["heic", "jpg", "jpeg", "png", "mov", "mp4", "m4a", "wav"]
}

@Observable
final class GalleryModel {
    var items: [MediaItem] = []
    var selection: URL?

    func reload(folders: [URL], select: URL? = nil) {
        Task {
            let found = await Task.detached(priority: .utility) { Self.scan(folders) }.value
            items = found
            if let select { selection = select }
            else if selection.map({ url in !found.contains { $0.url == url } }) ?? true { selection = found.first?.url }
        }
    }

    nonisolated private static func scan(_ folders: [URL]) -> [MediaItem] {
        var seen = Set<URL>()
        var items: [MediaItem] = []
        for folder in folders {
            let urls = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles])) ?? []
            for url in urls where MediaItem.extensions.contains(url.pathExtension.lowercased()) && seen.insert(url).inserted {
                let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                items.append(MediaItem(url: url, date: date))
            }
        }
        return items.sorted { $0.date > $1.date }
    }
}

/// In-app gallery: a lazily loaded thumbnail grid, a viewer, and lossless trimming.
struct GalleryView: View {
    @Environment(CameraModel.self) private var camera
    @Environment(\.lensTheme) private var theme
    @State private var gallery = GalleryModel()

    private var folders: [URL] { [camera.prefs.photoFolder, camera.prefs.videoFolder] }

    var body: some View {
        HSplitView {
            grid.frame(minWidth: 260, idealWidth: 340)
            detail.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 760, minHeight: 480)
        .themedWindow(theme)
        .onAppear { gallery.reload(folders: folders, select: camera.gallerySelection) }
        .onChange(of: camera.galleryRevision) { gallery.reload(folders: folders, select: camera.gallerySelection) }
        .onChange(of: folders) { gallery.reload(folders: folders) }
    }

    private var grid: some View {
        ScrollView {
            if camera.prefs.destination == .photos {
                Text("New photos and videos go to the Photos library. This view shows the Lens folders.")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal).padding(.top, 8)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 4)], spacing: 4) {
                ForEach(gallery.items) { item in
                    ThumbnailCell(item: item, selected: gallery.selection == item.url)
                        .onTapGesture { gallery.selection = item.url }
                }
            }
            .padding(6)
            if gallery.items.isEmpty {
                ContentUnavailableView("No Captures Yet", systemImage: "camera",
                                       description: Text("Photos and videos you take with Lens appear here."))
                    .padding(.top, 60)
            }
        }
    }

    @ViewBuilder private var detail: some View {
        if let url = gallery.selection, let item = gallery.items.first(where: { $0.url == url }) {
            MediaDetail(item: item) { newURL in
                gallery.reload(folders: folders, select: newURL)
            }
            .id(item.url)
        } else {
            Color(nsColor: .windowBackgroundColor)
        }
    }
}

private struct ThumbnailCell: View {
    let item: MediaItem
    let selected: Bool
    @State private var image: NSImage?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.secondary.opacity(0.15)
            if let image { Image(nsImage: image).resizable().scaledToFill() }
            if item.kind != .photo {
                Image(systemName: item.kind == .audio ? "waveform" : "video.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(4)
                    .shadow(radius: 2)
            }
        }
        .frame(height: 96)
        .clipped()
        .overlay(Rectangle().stroke(Color.accentColor, lineWidth: selected ? 3 : 0))
        .contentShape(Rectangle())
        .task(id: item.url) { image = await ThumbnailCache.thumbnail(for: item.url) }
    }
}

/// QuickLook thumbnails, cached in a bounded NSCache so memory stays flat with large libraries.
nonisolated enum ThumbnailCache {
    private static let cache: NSCache<NSURL, NSImage> = {
        let cache = NSCache<NSURL, NSImage>()
        cache.countLimit = 400
        return cache
    }()

    static func thumbnail(for url: URL) async -> NSImage? {
        if let cached = cache.object(forKey: url as NSURL) { return cached }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 192, height: 192),
                                                   scale: 2, representationTypes: .thumbnail)
        guard let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) else { return nil }
        let image = rep.nsImage
        cache.setObject(image, forKey: url as NSURL)
        return image
    }
}

private struct MediaDetail: View {
    let item: MediaItem
    let onChange: (URL?) -> Void
    @State private var player = PlayerHolder()
    @State private var image: NSImage?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                if item.kind == .photo {
                    if let image { Image(nsImage: image).resizable().scaledToFit() } else { ProgressView() }
                } else {
                    PlayerRepresentable(url: item.url, holder: player)
                }
                if busy { ProgressView("Trimming…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)) }
            }
            HStack {
                Text(item.url.lastPathComponent).font(.callout).lineLimit(1).truncationMode(.middle)
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
                Spacer()
                if item.kind != .photo {
                    Button { trim() } label: { Label("Trim", systemImage: "timeline.selection") }
                        .disabled(busy)
                        .help("Lossless trim: the result is saved as a new file next to the original")
                }
                ShareLink(item: item.url) { Label("Share", systemImage: "square.and.arrow.up") }
                Button { NSWorkspace.shared.activateFileViewerSelecting([item.url]) } label: {
                    Label("Show in Finder", systemImage: "folder")
                }
                Button(role: .destructive) {
                    try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
                    onChange(nil)
                } label: { Label("Move to Trash", systemImage: "trash") }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .padding(10)
        }
        .task(id: item.url) {
            guard item.kind == .photo else { return }
            let url = item.url
            image = await Task.detached(priority: .userInitiated) {
                Thumbnailer.image(at: url, maxPixel: 2400).map { NSImage(cgImage: $0, size: .zero) }
            }.value
        }
    }

    private func trim() {
        guard let view = player.view, view.canBeginTrimming else { return }
        view.beginTrimming { result in
            guard result == .okButton, let playerItem = view.player?.currentItem else { return }
            let start = playerItem.reversePlaybackEndTime.isValid ? playerItem.reversePlaybackEndTime : .zero
            let end = playerItem.forwardPlaybackEndTime.isValid ? playerItem.forwardPlaybackEndTime : playerItem.duration
            busy = true
            error = nil
            let source = item.url
            Task { @MainActor in
                do {
                    let output = try await MediaSaver.trim(source, from: start, to: end)
                    onChange(output)
                } catch {
                    self.error = error.localizedDescription
                }
                busy = false
            }
        }
    }
}

@Observable
final class PlayerHolder {
    @ObservationIgnored weak var view: AVPlayerView?
}

private struct PlayerRepresentable: NSViewRepresentable {
    let url: URL
    let holder: PlayerHolder

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.showsFrameSteppingButtons = true
        view.showsSharingServiceButton = false
        view.player = AVPlayer(url: url)
        holder.view = view
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {}

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
        view.player = nil
    }
}
