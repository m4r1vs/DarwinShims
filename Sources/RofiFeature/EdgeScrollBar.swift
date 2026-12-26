import AppKit
import SwiftUI

/// Where the list is scrolled to. Observed by the bar alone, so that scrolling draws no rows again.
@Observable
final class ListScroll {
    struct Metrics: Equatable {
        var offset: CGFloat = 0
        var content: CGFloat = 0
        var visible: CGFloat = 0

        var range: CGFloat { max(0, content - visible) }
        var progress: CGFloat { range > 0 ? min(max(offset / range, 0), 1) : 0 }
    }

    var metrics = Metrics()
    var position = ScrollPosition()
}

/// The line the bar runs on: down the right side of the panel, around the corner, and a bit along the
/// bottom, everywhere `inset` away from the edge.
struct EdgeTrack {
    private(set) var points: [CGPoint] = []
    /// The way from the start to each point
    private var distances: [CGFloat] = []

    var length: CGFloat { distances.last ?? 0 }

    /// How much of a side a continuous corner takes, in radii
    private static let reach: CGFloat = 1.52866498

    /// - Parameter top: where the line starts, measured from the top of the panel
    init(panel: CGSize, radius: CGFloat, inset: CGFloat, top: CGFloat) {
        let corner = panel.height - Self.reach * radius
        guard top < corner else { return }
        append(CGPoint(x: panel.width - inset, y: top))

        // A smaller corner of the same kind would come closer to the edge in the middle of the curve. So
        // this goes along the panel's own corner and steps inwards
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: panel.width - x * radius, y: panel.height - y * radius)
        }
        let curves = [
            [at(0, Self.reach), at(0, 1.08849296), at(0, 0.86840694), at(0.07491139, 0.63149379)],
            [at(0.07491139, 0.63149379), at(0.16905956, 0.37282383), at(0.37282383, 0.16905956), at(0.63149379, 0.07491139)],
            [at(0.63149379, 0.07491139), at(0.86840694, 0), at(1.08849296, 0), at(Self.reach, 0)],
        ]
        let steps = 12
        for curve in curves {
            for step in 0...steps {
                let t = CGFloat(step) / CGFloat(steps), u = 1 - t
                func bezier(_ value: (CGPoint) -> CGFloat) -> (position: CGFloat, slope: CGFloat) {
                    let p = curve.map(value)
                    return (
                        u * u * u * p[0] + 3 * u * u * t * p[1] + 3 * u * t * t * p[2] + t * t * t * p[3],
                        u * u * (p[1] - p[0]) + 2 * u * t * (p[2] - p[1]) + t * t * (p[3] - p[2])
                    )
                }
                let x = bezier(\.x), y = bezier(\.y)
                let slope = hypot(x.slope, y.slope)
                append(CGPoint(x: x.position - y.slope / slope * inset, y: y.position + x.slope / slope * inset))
            }
        }
    }

    private mutating func append(_ point: CGPoint) {
        guard let last = points.last else {
            points = [point]
            distances = [0]
            return
        }
        let step = hypot(point.x - last.x, point.y - last.y)
        guard step > 0.001 else { return }
        points.append(point)
        distances.append(length + step)
    }

    private func point(at distance: CGFloat) -> CGPoint {
        guard let next = distances.firstIndex(where: { $0 >= distance }), next > 0 else {
            return distance <= 0 ? points[0] : points[points.count - 1]
        }
        let part = (distance - distances[next - 1]) / (distances[next] - distances[next - 1])
        let a = points[next - 1], b = points[next]
        return CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part)
    }

    func path(from start: CGFloat, to end: CGFloat) -> Path {
        Path { path in
            guard points.count > 1 else { return }
            path.move(to: point(at: start))
            for (point, distance) in zip(points, distances) where distance > start && distance < end {
                path.addLine(to: point)
            }
            path.addLine(to: point(at: end))
        }
    }

    /// How far along the line the pointer is, and how far away from it
    func nearest(to target: CGPoint) -> (gap: CGFloat, distance: CGFloat) {
        var best = (gap: CGFloat.infinity, distance: CGFloat(0))
        for index in points.indices.dropFirst() {
            let a = points[index - 1], b = points[index]
            let step = distances[index] - distances[index - 1]
            let along = ((target.x - a.x) * (b.x - a.x) + (target.y - a.y) * (b.y - a.y)) / step
            let part = min(max(along, 0), step)
            let x = a.x + (b.x - a.x) * part / step, y = a.y + (b.y - a.y) * part / step
            let gap = hypot(target.x - x, target.y - y)
            if gap < best.gap { best = (gap, distances[index - 1] + part) }
        }
        return best
    }

    /// Where the thumb starts and how long it is
    func thumb(for metrics: ListScroll.Metrics) -> (start: CGFloat, length: CGFloat) {
        guard metrics.content > 0 else { return (0, length) }
        let thumb = min(length, max(36, length * metrics.visible / metrics.content))
        return ((length - thumb) * metrics.progress, thumb)
    }

    /// Where a press on the line holds the thumb. Beside it, the press brings its middle there, as far as
    /// the ends of the line allow.
    func grip(at pointer: CGFloat, of thumb: (start: CGFloat, length: CGFloat)) -> CGFloat {
        if thumb.start...thumb.start + thumb.length ~= pointer { return pointer - thumb.start }
        return pointer - min(max(pointer - thumb.length / 2, 0), length - thumb.length)
    }

    /// The offset of the list that puts the start of the thumb there
    func offset(forThumbAt start: CGFloat, metrics: ListScroll.Metrics) -> CGFloat {
        let room = length - thumb(for: metrics).length
        return room > 0 ? min(max(start / room, 0), 1) * metrics.range : 0
    }
}

/// The scroll bar of the list. The system's is straight, and the panel's corner would cut it off.
struct EdgeScrollBar: View {
    let scroll: ListScroll
    let panel: CGSize
    let radius: CGFloat
    /// Where the list starts in the panel
    let top: CGFloat

    @State private var isHovered = false
    /// Where on the thumb the pointer holds it
    @State private var grip: CGFloat?

    /// Both fit between the panel's edge and the rows
    private static let inset: CGFloat = 5
    private var width: CGFloat { isHovered || grip != nil ? 6 : 4 }

    var body: some View {
        let metrics = scroll.metrics
        let track = EdgeTrack(panel: panel, radius: radius, inset: Self.inset, top: top + 10)
        if metrics.range > 1, track.length > 0 {
            let thumb = track.thumb(for: metrics)
            let isActive = isHovered || grip != nil
            ZStack {
                track.path(from: 0, to: track.length)
                    .stroke(.primary.opacity(isActive ? 0.10 : 0.06), style: stroke)
                track.path(from: thumb.start, to: thumb.start + thumb.length)
                    .stroke(.primary.opacity(grip != nil ? 0.55 : isActive ? 0.45 : 0.32), style: stroke)
            }
            .animation(.easeOut(duration: 0.12), value: isActive)
            .overlay {
                BarMouse(track: track, onHover: { isHovered = $0 }, onDrag: { location in
                    guard let location else {
                        grip = nil
                        return
                    }
                    let pointer = track.nearest(to: location).distance
                    let thumb = track.thumb(for: scroll.metrics)
                    let grip = grip ?? track.grip(at: pointer, of: thumb)
                    self.grip = grip
                    scroll.position.scrollTo(y: track.offset(forThumbAt: pointer - grip, metrics: scroll.metrics))
                })
            }
            // The list itself can be scrolled by VoiceOver
            .accessibilityHidden(true)
        }
    }

    private var stroke: StrokeStyle { StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }
}

/// Takes the mouse on the bar and leaves the rest of the panel alone. SwiftUI's gestures would keep the
/// scroll wheel from the list too.
private struct BarMouse: NSViewRepresentable {
    let track: EdgeTrack
    let onHover: (Bool) -> Void
    /// Without a location once the button is released
    let onDrag: (CGPoint?) -> Void

    func makeNSView(context: Context) -> BarMouseView { BarMouseView() }

    func updateNSView(_ view: BarMouseView, context: Context) {
        view.track = track
        view.onHover = onHover
        view.onDrag = onDrag
    }
}

final class BarMouseView: NSView {
    var track: EdgeTrack?
    var onHover: ((Bool) -> Void)?
    var onDrag: ((CGPoint?) -> Void)?
    private var isHovered = false {
        didSet { if isHovered != oldValue { onHover?(isHovered) } }
    }

    override var isFlipped: Bool { true }

    private func isOnBar(_ point: CGPoint) -> Bool {
        // Up to the panel's edge, and not into the rows
        (track?.nearest(to: point).gap ?? .infinity) <= 5.5
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        isOnBar(convert(point, from: superview)) ? self : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self
        ))
    }

    override func mouseMoved(with event: NSEvent) { isHovered = isOnBar(convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func mouseDown(with event: NSEvent) { onDrag?(convert(event.locationInWindow, from: nil)) }
    override func mouseDragged(with event: NSEvent) { onDrag?(convert(event.locationInWindow, from: nil)) }
    override func mouseUp(with event: NSEvent) { onDrag?(nil) }

    override func scrollWheel(with event: NSEvent) {
        func list(in view: NSView) -> NSScrollView? {
            (view as? NSScrollView) ?? view.subviews.lazy.compactMap(list).first
        }
        window?.contentView.flatMap(list)?.scrollWheel(with: event)
    }
}

/// Where the list is, for the bar, which is drawn over the whole panel.
struct ListBoundsKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

/// Connects a scroll view to the bar. A modifier of its own, so that dragging the bar evaluates only this.
struct ReportsScroll: ViewModifier {
    @Bindable var scroll: ListScroll

    func body(content: Content) -> some View {
        content
            // `hidden` would still show it with a mouse
            .scrollIndicators(.never)
            .scrollPosition($scroll.position)
            .onScrollGeometryChange(for: ListScroll.Metrics.self) { geometry in
                .init(
                    offset: geometry.contentOffset.y,
                    content: geometry.contentSize.height,
                    visible: geometry.containerSize.height
                )
            } action: { _, metrics in
                scroll.metrics = metrics
            }
            .anchorPreference(key: ListBoundsKey.self, value: .bounds) { $0 }
    }
}
