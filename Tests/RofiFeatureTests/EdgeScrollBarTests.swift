import SwiftUI
import Testing
@testable import RofiFeature

struct EdgeScrollBarTests {
    private let panel = CGSize(width: 640, height: 420)
    private var track: EdgeTrack { EdgeTrack(panel: panel, radius: PickerRootView.panelRadius, inset: 5, top: 90) }

    /// Against the shape that really clips the panel, so that a change of its corners is noticed.
    @Test func keepsItsDistanceToThePanelsEdge() {
        // To the nearest of many points on the outline
        let outline = PickerRootView.panelShape.path(in: CGRect(origin: .zero, size: panel)).cgPath
            .copy(dashingWithPhase: 0, lengths: [0.05, 0.05])
        var edge: [CGPoint] = []
        outline.applyWithBlock { element in
            if element.pointee.type == .moveToPoint { edge.append(element.pointee.points[0]) }
        }
        #expect(edge.count > 10_000)
        for point in track.points {
            let distance = edge.map { hypot($0.x - point.x, $0.y - point.y) }.min() ?? 0
            #expect(abs(distance - 5) < 0.1, "\(distance) at \(point)")
        }
    }

    @Test func runsFromTheListAroundTheCorner() throws {
        let start = try #require(track.points.first), end = try #require(track.points.last)
        #expect(start == CGPoint(x: 635, y: 90))
        #expect(abs(end.y - 415) < 0.01 && end.x < 610)
    }

    @Test func thumbReachesBothEnds() {
        var metrics = ListScroll.Metrics(offset: 0, content: 3000, visible: 330)
        let thumb = track.thumb(for: metrics)
        #expect(thumb.start == 0 && thumb.length >= 36)
        metrics.offset = metrics.range
        #expect(abs(track.thumb(for: metrics).start + thumb.length - track.length) < 0.01)
        // The list bounces beyond its end
        metrics.offset += 50
        #expect(abs(track.thumb(for: metrics).start + thumb.length - track.length) < 0.01)
    }

    @Test(arguments: [0, 0.3, 0.97, 1] as [CGFloat])
    func draggingIsTheReverseOfDrawing(progress: CGFloat) {
        var metrics = ListScroll.Metrics(offset: 0, content: 3000, visible: 330)
        metrics.offset = metrics.range * progress
        let start = track.thumb(for: metrics).start
        #expect(abs(track.offset(forThumbAt: start, metrics: metrics) - metrics.offset) < 0.01)
    }

    @Test func findsThePointerOnTheCurve() {
        for way in stride(from: 0, through: track.length, by: 7) {
            let point = track.path(from: way, to: track.length).cgPath.firstPoint
            #expect(abs(track.nearest(to: point).distance - way) < 0.1)
        }
        #expect(track.nearest(to: CGPoint(x: 700, y: 0)).distance == 0)
        #expect(track.nearest(to: CGPoint(x: 500, y: 500)).distance == track.length)
    }

    @Test func takesTheMouseOnlyOnTheBar() {
        let view = BarMouseView(frame: CGRect(origin: .zero, size: panel))
        view.track = track
        // Without a superview, the origin is at the bottom
        func hit(_ x: CGFloat, _ y: CGFloat) -> Bool { view.hitTest(CGPoint(x: x, y: panel.height - y)) === view }
        #expect(hit(636, 200) && hit(630, 410), "The bar")
        #expect(!hit(628, 200) && !hit(620, 400), "Rows")
        #expect(!hit(636, 30), "The input field")
    }

    @Test func pressingHoldsTheThumbWhereItIs() {
        let track = track, thumb = (start: CGFloat(100), length: CGFloat(80))
        #expect(track.grip(at: 110, of: thumb) == 10)
        #expect(track.grip(at: 250, of: thumb) == 40, "Its middle comes to the pointer")
        #expect(track.grip(at: 15, of: thumb) == 15, "Not beyond the ends")
        #expect(abs(track.grip(at: track.length - 5, of: thumb) - 75) < 0.01)
    }

    @Test func hasNoLineInAPanelWithoutRoom() {
        #expect(EdgeTrack(panel: CGSize(width: 640, height: 56), radius: 24, inset: 5, top: 60).length == 0)
    }
}

private extension CGPath {
    var firstPoint: CGPoint {
        var first: CGPoint?
        applyWithBlock { if first == nil { first = $0.pointee.points[0] } }
        return first ?? .zero
    }
}
