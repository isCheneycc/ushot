import CoreGraphics
import Foundation

/// Samples one emphasis stroke's single smoothed curve into a dense polyline.
///
/// Knot `i` is the midpoint of samples `i` and `i + 1`, and the last knot is
/// the last sample. Piece `k` runs from knot `k - 1` to knot `k` with sample
/// `k` as its quadratic control point (the last piece is a line). Every piece
/// depends only on its own three neighboring samples—never on whether older
/// samples still exist—so expiring the oldest sample removes the oldest piece
/// and leaves every other piece, and every vertex sampled on it, exactly where
/// it was. While the stroke still has its press origin (`includesStart`), the
/// opening half-segment from the origin to the first knot is sampled too; it
/// expires together with that origin.
///
/// Each vertex carries the fade progress interpolated along the piece and a
/// `retirement` factor that eases a whole piece to zero during the last part
/// of its oldest sample's life, so removing that sample never makes a visible
/// part of the trail vanish at once (even across a pause, where the piece's
/// newer end is still fresh).
public enum LaserPointerStrokeGeometry {
    public struct Vertex: Equatable, Sendable {
        public let location: CGPoint
        /// Fade progress in `0...1` (0 = full strength).
        public let progress: CGFloat
        /// `1` until the piece's oldest sample nears expiry, then eases to `0`.
        public let retirement: CGFloat
        /// Index of the curve piece this vertex belongs to. Consecutive
        /// vertices with the same piece index are joined; a piece's last
        /// vertex and the next piece's first vertex share their location.
        public let piece: Int
    }

    /// Longest polyline segment, in points, used to approximate the curve.
    public static let maximumSegmentLength: CGFloat = 2.5

    /// Fraction of a sample's life during which the piece it ends retires.
    public static let retirementWindow: CGFloat = 0.12

    /// Retirement factor for a piece whose oldest sample has `progress`.
    public static func retirement(forOldestProgress progress: CGFloat) -> CGFloat {
        let remaining = min(max(1 - progress, 0), 1)
        return smoothstep(0, retirementWindow, remaining)
    }

    /// Polyline vertices from tail (oldest) to head (newest).
    ///
    /// - Parameters:
    ///   - points: the stroke's samples, oldest first.
    ///   - progresses: per-sample fade progress, same count as `points`.
    ///   - includesStart: whether the first sample is still the press origin.
    public static func vertices(
        points: [CGPoint],
        progresses: [CGFloat],
        includesStart: Bool,
        maximumSegmentLength: CGFloat = maximumSegmentLength
    ) -> [Vertex] {
        precondition(points.count == progresses.count, "every sample needs a fade progress")
        let last = points.count - 1
        guard last >= 1 else { return [] }
        let clamped = progresses.map { min(max($0, 0), 1) }
        func knot(_ index: Int) -> CGPoint {
            index < last ? mix(points[index], points[index + 1], 0.5) : points[last]
        }
        var result: [Vertex] = []
        result.reserveCapacity(points.count * 4)
        func appendPiece(
            index: Int,
            start: CGPoint,
            control: CGPoint?,
            end: CGPoint,
            progress: (CGFloat) -> CGFloat,
            retirement: CGFloat
        ) {
            // A quadratic's speed never exceeds twice its longer control leg,
            // so this count keeps every chord at most `maximumSegmentLength`.
            let reach: CGFloat
            if let control {
                reach = 2 * max(distance(start, control), distance(control, end))
            } else {
                reach = distance(start, end)
            }
            let count = max(1, Int((reach / maximumSegmentLength).rounded(.up)))
            for step in 0...count {
                let t = CGFloat(step) / CGFloat(count)
                let location = control.map { quadratic(start, $0, end, t) } ?? mix(start, end, t)
                result.append(Vertex(location: location, progress: progress(t), retirement: retirement, piece: index))
            }
        }
        let firstRetirement = retirement(forOldestProgress: clamped[0])
        if includesStart, last >= 2 {
            // The opening half-segment shares the origin sample's progress and
            // expires together with it. (With only two samples the single
            // line piece already starts at the origin.)
            appendPiece(
                index: 0,
                start: points[0],
                control: nil,
                end: knot(0),
                progress: { _ in clamped[0] },
                retirement: firstRetirement
            )
        }
        for piece in 1...last {
            let older = clamped[piece - 1]
            let newer = clamped[piece]
            let start = includesStart && last == 1 ? points[0] : knot(piece - 1)
            appendPiece(
                index: piece,
                start: start,
                control: piece < last ? points[piece] : nil,
                end: knot(piece),
                progress: { older + (newer - older) * $0 },
                retirement: retirement(forOldestProgress: older)
            )
        }
        return result
    }

    /// Diagonal of the bounding box of `locations`.
    public static func extent<S: Sequence>(of locations: S) -> CGFloat where S.Element == CGPoint {
        var minimum: CGPoint?
        var maximum = CGPoint.zero
        for point in locations {
            guard let current = minimum else {
                minimum = point
                maximum = point
                continue
            }
            minimum = CGPoint(x: min(current.x, point.x), y: min(current.y, point.y))
            maximum = CGPoint(x: max(maximum.x, point.x), y: max(maximum.y, point.y))
        }
        guard let minimum else { return 0 }
        return hypot(maximum.x - minimum.x, maximum.y - minimum.y)
    }

    static func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        guard edge1 > edge0 else { return x < edge0 ? 0 : 1 }
        let t = min(max((x - edge0) / (edge1 - edge0), 0), 1)
        return t * t * (3 - 2 * t)
    }

    static func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    static func quadratic(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ t: CGFloat) -> CGPoint {
        mix(mix(p0, p1, t), mix(p1, p2, t), t)
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(b.x - a.x, b.y - a.y)
    }
}
