import SwiftUI

/// Darkens everything outside `inner` (letterbox for aspect guides and photo crops).
struct MaskOutside: Shape {
    let inner: CGRect
    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        path.addRect(inner)
        return path
    }
}

/// Composition aids drawn in the video rect. Pure SwiftUI vector drawing, cheap to render.
struct GuideOverlay: View {
    @Environment(CameraModel.self) private var model
    let rect: CGRect

    var body: some View {
        ZStack {
            if model.mode == .photo, let ratio = model.prefs.photoAspect.ratio {
                MaskOutside(inner: centeredRect(in: rect, ratio: ratio))
                    .fill(.black.opacity(0.65), style: FillStyle(eoFill: true))
            }
            if model.mode != .photo, let ratio = model.prefs.aspectGuide.ratio {
                let inner = centeredRect(in: rect, ratio: ratio)
                MaskOutside(inner: inner).fill(.black.opacity(0.45), style: FillStyle(eoFill: true))
                Rectangle().path(in: inner).stroke(.white.opacity(0.7), lineWidth: 1)
            }
            if model.prefs.grid {
                Path { p in
                    for i in 1...2 {
                        let x = rect.minX + rect.width * CGFloat(i) / 3
                        let y = rect.minY + rect.height * CGFloat(i) / 3
                        p.move(to: CGPoint(x: x, y: rect.minY)); p.addLine(to: CGPoint(x: x, y: rect.maxY))
                        p.move(to: CGPoint(x: rect.minX, y: y)); p.addLine(to: CGPoint(x: rect.maxX, y: y))
                    }
                }
                .stroke(.white.opacity(0.5), lineWidth: 0.75)
            }
            if model.prefs.safeAreas {
                // Broadcast action-safe (93%) and title-safe (90%).
                Rectangle().path(in: rect.insetBy(dx: rect.width * 0.035, dy: rect.height * 0.035))
                    .stroke(.white.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
                Rectangle().path(in: rect.insetBy(dx: rect.width * 0.05, dy: rect.height * 0.05))
                    .stroke(.yellow.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
        .allowsHitTesting(false)
    }
}

struct HistogramView: View {
    @Environment(\.lensTheme) private var theme
    let bins: [Float]

    var body: some View {
        Canvas { ctx, size in
            guard bins.count > 1 else { return }
            var path = Path()
            path.move(to: CGPoint(x: 0, y: size.height))
            for (i, v) in bins.enumerated() {
                let x = size.width * CGFloat(i) / CGFloat(bins.count - 1)
                path.addLine(to: CGPoint(x: x, y: size.height * (1 - CGFloat(v))))
            }
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            path.closeSubpath()
            ctx.fill(path, with: .color(theme.text.opacity(0.75)))
        }
        .frame(width: 150, height: 56)
        .padding(6)
        .themedSurface(RoundedRectangle(cornerRadius: theme.isGlass ? 12 : 6), classic: .black.opacity(0.45))
        .allowsHitTesting(false)
    }
}

struct FocusBox: View {
    @Environment(\.lensTheme) private var theme
    let indicator: FocusIndicator
    @State private var appeared = false

    var body: some View {
        Rectangle()
            .stroke(theme.accentFill, lineWidth: 1.2)
            .frame(width: 72, height: 72)
            .scaleEffect(appeared ? 1 : 1.4)
            .position(indicator.point)
            .onAppear { withAnimation(.easeOut(duration: 0.2)) { appeared = true } }
            .id(indicator.id)
            .allowsHitTesting(false)
    }
}

/// iOS-style zoom buttons. Zoom is digital (GPU crop), because Mac cameras have no zoom API.
struct ZoomPills: View {
    @Environment(CameraModel.self) private var model
    @Environment(\.lensTheme) private var theme
    private let stops: [Double] = [1, 2, 4]

    var body: some View {
        ThemedGlassGroup(spacing: 6) { pills }
            .padding(4)
            // Classic: a dark track behind the pills. Lagoon: each pill is glass, no track.
            .background(theme.isGlass ? Color.clear : .black.opacity(0.2), in: Capsule())
            .animation(.easeOut(duration: 0.15), value: model.prefs.zoom)
    }

    private var pills: some View {
        HStack(spacing: 6) {
            ForEach(stops, id: \.self) { stop in
                let next = stops.first { $0 > stop } ?? .infinity
                let active = model.prefs.zoom >= stop && model.prefs.zoom < next
                Button { model.setZoom(stop) } label: {
                    Text(active && model.prefs.zoom != stop
                         ? String(format: "%.1f×", model.prefs.zoom)
                         : "\(Int(stop))\(active ? "×" : "")")
                        .font(.system(size: active ? 12 : 11, weight: .semibold))
                        .foregroundStyle(active ? theme.highlight : theme.text)
                        .frame(width: active ? 38 : 30, height: active ? 38 : 30)
                        .themedSurface(Circle(), classic: .black.opacity(0.45), strong: active)
                }
                .buttonStyle(.plain)
            }
        }
    }
}
