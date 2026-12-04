import CoreGraphics
import Foundation

/// Everything a laser-pointer frame draws, resolved for one instant.
///
/// Strokes and the pointer dot become analytic capsules grouped by color.
/// Within a group the renderer combines capsules with a per-pixel maximum
/// (never source-over), so adjacent capsules that meet at a shared vertex
/// produce exactly the same value there: a continuous trail with no beads,
/// steps or brightened joints, and a pointer dot that melts into the head of
/// a same-colored stroke instead of sitting on it as a second dot. Ripples,
/// the Shift hold ring and the width-limit pulse are analytic rings drawn on
/// top. `sample(at:pixelSize:)` is the exact CPU reference of the GPU shader.
public struct LaserPointerScene: Equatable, Sendable {
    /// One tapered segment of an intensity field. Values are linearly
    /// interpolated by the projection of a pixel onto the segment.
    public struct Capsule: Equatable, Sendable {
        public var start: CGPoint
        public var end: CGPoint
        /// Radius of the solid colored body.
        public var startRadius: CGFloat
        public var endRadius: CGFloat
        /// Field strength in `0...1`.
        public var startIntensity: CGFloat
        public var endIntensity: CGFloat
        /// Gaussian deviation of the colored glow outside the body.
        public var startGlowSigma: CGFloat
        public var endGlowSigma: CGFloat
        /// Radius of the white core as a fraction of the body radius.
        public var coreFraction: CGFloat
        /// Glow strength at the body's edge.
        public var glowStrength: CGFloat
        /// Width, in points, over which body and core edges fade; edges are
        /// never sharper than one pixel. The pointer dot uses a soft edge.
        public var edgeSoftness: CGFloat = 0

        /// Farthest distance from the segment that the capsule can touch.
        public var reach: CGFloat {
            max(startRadius, endRadius) + LaserPointerScene.glowReach * max(startGlowSigma, endGlowSigma)
                + edgeSoftness / 2
        }

        public var bounds: CGRect {
            let pad = reach
            return CGRect(
                x: min(start.x, end.x) - pad,
                y: min(start.y, end.y) - pad,
                width: abs(end.x - start.x) + pad * 2,
                height: abs(end.y - start.y) + pad * 2
            )
        }

        /// Colored (`color`) and white-core (`core`) field values at `point`.
        public func field(at point: CGPoint, pixelSize: CGFloat) -> (color: CGFloat, core: CGFloat) {
            let dx = end.x - start.x
            let dy = end.y - start.y
            let lengthSquared = dx * dx + dy * dy
            let t = lengthSquared > 1e-8
                ? min(max(((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared, 0), 1)
                : 0
            let distance = hypot(point.x - (start.x + dx * t), point.y - (start.y + dy * t))
            let radius = startRadius + (endRadius - startRadius) * t
            let intensity = startIntensity + (endIntensity - startIntensity) * t
            let sigma = max(startGlowSigma + (endGlowSigma - startGlowSigma) * t, 0.001)
            let edge = max(pixelSize, edgeSoftness)
            let body = LaserPointerScene.coverage(distance: distance, radius: radius, pixelSize: edge)
            let core = LaserPointerScene.coverage(distance: distance, radius: radius * coreFraction, pixelSize: edge)
            let glow = glowStrength * LaserPointerScene.glow(beyond: max(distance - radius, 0), sigma: sigma)
            return (intensity * max(body, glow), intensity * core)
        }
    }

    /// Capsules of one color, combined with a per-pixel maximum and then
    /// composited (source-over) above the earlier groups.
    public struct Group: Equatable, Sendable {
        public var color: LaserPointerColor
        public var capsules: [Capsule]
    }

    /// A circle outline: an optional colored band with glow and a white band.
    public struct Ring: Equatable, Sendable {
        public var center: CGPoint
        public var radius: CGFloat
        public var color: LaserPointerColor
        /// Full width of the colored band; zero draws no colored band.
        public var colorWidth: CGFloat
        public var colorAlpha: CGFloat
        public var whiteWidth: CGFloat
        public var whiteAlpha: CGFloat
        /// Gaussian deviation of the colored glow; zero draws no glow.
        public var glowSigma: CGFloat
        public var glowAlpha: CGFloat

        public var reach: CGFloat {
            radius + max(colorWidth, whiteWidth) / 2 + LaserPointerScene.glowReach * glowSigma
        }

        public var bounds: CGRect {
            let pad = reach
            return CGRect(x: center.x - pad, y: center.y - pad, width: pad * 2, height: pad * 2)
        }

        /// Premultiplied sRGB color at `point`.
        public func sample(at point: CGPoint, pixelSize: CGFloat) -> Premultiplied {
            let distance = abs(hypot(point.x - center.x, point.y - center.y) - radius)
            let halfColor = colorWidth / 2
            var colorCoverage = colorWidth > 0
                ? LaserPointerScene.coverage(distance: distance, radius: halfColor, pixelSize: pixelSize)
                : 0
            if glowSigma > 0 {
                colorCoverage = max(
                    colorCoverage,
                    glowAlpha * LaserPointerScene.glow(beyond: max(distance - halfColor, 0), sigma: glowSigma)
                )
            }
            let colorA = colorAlpha * colorCoverage
            let whiteA = whiteAlpha * LaserPointerScene.coverage(distance: distance, radius: whiteWidth / 2, pixelSize: pixelSize)
            return Premultiplied.whiteOver(color: color, colorAlpha: colorA, whiteAlpha: whiteA)
        }
    }

    /// A premultiplied sRGB color.
    public struct Premultiplied: Equatable, Sendable {
        public var red: CGFloat
        public var green: CGFloat
        public var blue: CGFloat
        public var alpha: CGFloat

        public static let clear = Premultiplied(red: 0, green: 0, blue: 0, alpha: 0)

        /// White at `whiteAlpha` over `color` at `colorAlpha`.
        static func whiteOver(color: LaserPointerColor, colorAlpha: CGFloat, whiteAlpha: CGFloat) -> Premultiplied {
            let colorA = min(max(colorAlpha, 0), 1)
            let whiteA = min(max(whiteAlpha, 0), 1)
            let rgb = color.rgb
            let keep = colorA * (1 - whiteA)
            return Premultiplied(
                red: whiteA + rgb.red * keep,
                green: whiteA + rgb.green * keep,
                blue: whiteA + rgb.blue * keep,
                alpha: whiteA + keep
            )
        }

        func over(_ below: Premultiplied) -> Premultiplied {
            let keep = 1 - alpha
            return Premultiplied(
                red: red + below.red * keep,
                green: green + below.green * keep,
                blue: blue + below.blue * keep,
                alpha: alpha + below.alpha * keep
            )
        }
    }

    /// Glow extent as a multiple of its Gaussian deviation. The glow is
    /// windowed to exactly zero there, so a capsule's quad never clips it.
    public static let glowReach: CGFloat = 2.6
    /// Where the glow's smooth cut-off window starts, as a fraction of its reach.
    public static let glowWindowStart: CGFloat = 0.45

    public private(set) var groups: [Group]
    public private(set) var rings: [Ring]

    public var isEmpty: Bool { groups.isEmpty && rings.isEmpty }

    /// Union of everything the scene can touch, or `nil` when empty.
    public var bounds: CGRect? {
        var result: CGRect?
        for group in groups {
            for capsule in group.capsules {
                result = result.map { $0.union(capsule.bounds) } ?? capsule.bounds
            }
        }
        for ring in rings {
            result = result.map { $0.union(ring.bounds) } ?? ring.bounds
        }
        return result
    }

    public init(groups: [Group], rings: [Ring]) {
        self.groups = groups
        self.rings = rings
    }

    public init(engine: LaserPointerEngine, at now: TimeInterval) {
        var groups: [Group] = []
        func append(_ capsules: [Capsule], color: LaserPointerColor) {
            guard !capsules.isEmpty else { return }
            if let last = groups.last, last.color == color {
                groups[groups.count - 1].capsules.append(contentsOf: capsules)
            } else {
                groups.append(Group(color: color, capsules: capsules))
            }
        }
        for stroke in engine.strokes {
            append(Self.capsules(for: stroke, engine: engine, at: now), color: stroke.color)
        }
        var rings: [Ring] = []
        if engine.showsPointerIndicator, let pointer = engine.pointerLocation {
            let dotOpacity = engine.pointerDotOpacity(at: now)
            if dotOpacity > 0 {
                append([Self.pointerCapsule(at: pointer, width: engine.strokeWidth, opacity: dotOpacity)], color: engine.color)
            }
            rings.append(contentsOf: Self.pointerRings(engine, at: pointer, dotOpacity: dotOpacity, now: now))
        }
        for ripple in engine.ripples {
            if let ring = Self.ring(for: ripple, engine: engine, at: now) { rings.append(ring) }
        }
        self.groups = groups
        self.rings = rings
    }

    /// Premultiplied sRGB color at `point`: the CPU reference of the shader.
    public func sample(at point: CGPoint, pixelSize: CGFloat) -> Premultiplied {
        var result = Premultiplied.clear
        for group in groups {
            var color: CGFloat = 0
            var core: CGFloat = 0
            for capsule in group.capsules where capsule.bounds.contains(point) {
                let value = capsule.field(at: point, pixelSize: pixelSize)
                color = max(color, value.color)
                core = max(core, value.core)
            }
            guard color > 0 || core > 0 else { continue }
            result = Premultiplied.whiteOver(color: group.color, colorAlpha: color, whiteAlpha: core).over(result)
        }
        for ring in rings where ring.bounds.contains(point) {
            result = ring.sample(at: point, pixelSize: pixelSize).over(result)
        }
        return result
    }

    // MARK: Appearance

    /// Body radius of a stroke: it tapers smoothly to a point as it fades.
    public static func strokeRadius(width: CGFloat, progress: CGFloat) -> CGFloat {
        width * 0.75 * taper(progress)
    }

    /// Stroke strength: full at progress 0 and exactly zero at progress 1.
    public static func strokeIntensity(progress: CGFloat) -> CGFloat {
        pow(1 - min(max(progress, 0), 1), 1.3)
    }

    static func taper(_ progress: CGFloat) -> CGFloat {
        pow(1 - min(max(progress, 0), 1), 0.7)
    }

    static func strokeGlowSigma(width: CGFloat, progress: CGFloat) -> CGFloat {
        (width * 0.55 + 2) * (0.5 + 0.5 * taper(progress))
    }

    static let strokeCoreFraction: CGFloat = 1.0 / 3.0
    static let strokeGlowStrength: CGFloat = 0.5

    public static func pointerRadius(width: CGFloat) -> CGFloat { max(4, width * 1.1) }
    /// Visual radius of the dot including its glow.
    public static func pointerGlowRadius(width: CGFloat) -> CGFloat { pointerRadius(width: width) * 2.6 }

    /// A stroke whose remaining curve has a bounding-box diagonal no larger
    /// than this draws nothing: it would only read as a second dot.
    public static func minimumMarkExtent(width: CGFloat) -> CGFloat { width * 1.5 }
    /// Length behind the head over which a stroke's brightest part is
    /// measured; see `capsules(for:engine:at:)`.
    public static func fullMarkExtent(width: CGFloat) -> CGFloat { width * 2.5 }

    // MARK: Strokes

    /// A stroke's capsules.
    ///
    /// Every polyline vertex gets the stroke's fade intensity (eased to zero
    /// by its piece's retirement) and a radius that tapers to a point. To
    /// keep the only dot on screen at the pointer, no part of a stroke may be
    /// brighter or wider than the point `fullMarkExtent` behind its head
    /// (measured as the bounding-box diagonal of the curve from there to the
    /// head): a short fresh flick after a pause therefore fades with the old
    /// trail it continues instead of lingering as a bright blob. A stroke
    /// whose entire curve is shorter than that still grows in from its press
    /// origin with a smooth strength ramp, but once any sample has expired
    /// (`retainsStart == false`) it draws nothing. Positions never move and
    /// progress only grows, so every one of these limits only decreases over
    /// time: a fading mark can vanish but never pop back into view.
    static func capsules(
        for stroke: LaserPointerEngine.Stroke,
        engine: LaserPointerEngine,
        at now: TimeInterval
    ) -> [Capsule] {
        guard stroke.points.count >= 2 else { return [] }
        let vertices = LaserPointerStrokeGeometry.vertices(
            points: stroke.points.map(\.location),
            progresses: stroke.points.map { engine.fadeProgress(of: $0, at: now) },
            includesStart: stroke.retainsStart
        )
        return capsules(vertices: vertices, width: stroke.width, retainsStart: stroke.retainsStart)
    }

    static func capsules(
        vertices: [LaserPointerStrokeGeometry.Vertex],
        width: CGFloat,
        retainsStart: Bool
    ) -> [Capsule] {
        guard vertices.count >= 2 else { return [] }
        let raw = vertices.map { strokeIntensity(progress: $0.progress) * $0.retirement }
        let total = LaserPointerStrokeGeometry.extent(of: vertices.lazy.map(\.location))
        let full = fullMarkExtent(width: width)
        var limitIntensity = raw[0]
        var limitProgress = vertices[0].progress
        var strength: CGFloat = 1
        if total >= full {
            // Walk back from the head until the suffix reaches `full`.
            let head = vertices[vertices.count - 1].location
            var minimum = head
            var maximum = head
            var newerExtent: CGFloat = 0
            for index in stride(from: vertices.count - 2, through: 0, by: -1) {
                let location = vertices[index].location
                minimum = CGPoint(x: min(minimum.x, location.x), y: min(minimum.y, location.y))
                maximum = CGPoint(x: max(maximum.x, location.x), y: max(maximum.y, location.y))
                let extent = hypot(maximum.x - minimum.x, maximum.y - minimum.y)
                guard extent >= full else {
                    newerExtent = extent
                    continue
                }
                let fraction = extent > newerExtent ? (full - newerExtent) / (extent - newerExtent) : 1
                limitIntensity = raw[index + 1] + (raw[index] - raw[index + 1]) * fraction
                limitProgress = vertices[index + 1].progress
                    + (vertices[index].progress - vertices[index + 1].progress) * fraction
                break
            }
        } else if retainsStart {
            strength = LaserPointerStrokeGeometry.smoothstep(minimumMarkExtent(width: width), full, total)
        } else {
            return []
        }
        guard strength > 0, limitIntensity > 0 else { return [] }

        var result: [Capsule] = []
        result.reserveCapacity(vertices.count)
        var previous: (vertex: LaserPointerStrokeGeometry.Vertex, intensity: CGFloat, radius: CGFloat, sigma: CGFloat)?
        for (index, vertex) in vertices.enumerated() {
            let progress = max(vertex.progress, limitProgress)
            let intensity = min(raw[index], limitIntensity) * strength
            let radius = strokeRadius(width: width, progress: progress)
            let sigma = strokeGlowSigma(width: width, progress: progress)
            defer { previous = (vertex, intensity, radius, sigma) }
            guard let previous, previous.vertex.piece == vertex.piece else { continue }
            guard previous.vertex.location != vertex.location else { continue }
            guard previous.intensity > 0 || intensity > 0 else { continue }
            result.append(Capsule(
                start: previous.vertex.location,
                end: vertex.location,
                startRadius: previous.radius,
                endRadius: radius,
                startIntensity: previous.intensity,
                endIntensity: intensity,
                startGlowSigma: previous.sigma,
                endGlowSigma: sigma,
                coreFraction: strokeCoreFraction,
                glowStrength: strokeGlowStrength
            ))
        }
        return result
    }

    // MARK: Pointer

    static func pointerCapsule(at pointer: CGPoint, width: CGFloat, opacity: CGFloat) -> Capsule {
        let radius = pointerRadius(width: width)
        let sigma = radius * 0.6
        return Capsule(
            start: pointer,
            end: pointer,
            startRadius: radius,
            endRadius: radius,
            startIntensity: opacity,
            endIntensity: opacity,
            startGlowSigma: sigma,
            endGlowSigma: sigma,
            coreFraction: 0.55,
            glowStrength: 0.45,
            edgeSoftness: radius * 0.3
        )
    }

    static func pointerRings(
        _ engine: LaserPointerEngine,
        at pointer: CGPoint,
        dotOpacity: CGFloat,
        now: TimeInterval
    ) -> [Ring] {
        var rings: [Ring] = []
        let core = pointerRadius(width: engine.strokeWidth)
        if engine.isShiftHeld {
            // Hold mode: one thin, clearly separate ring around the dot.
            // Without the dot it is tinted so it stays visible on light
            // backgrounds.
            let tinted = dotOpacity < 1
            rings.append(Ring(
                center: pointer,
                radius: pointerGlowRadius(width: engine.strokeWidth) + 3,
                color: engine.color,
                colorWidth: tinted ? 2.5 : 0,
                colorAlpha: tinted ? 0.9 * (1 - dotOpacity) : 0,
                whiteWidth: 1.25,
                whiteAlpha: 0.9,
                glowSigma: 0,
                glowAlpha: 0
            ))
        }
        if let progress = engine.limitFeedbackProgress(at: now), progress < 1 {
            rings.append(Ring(
                center: pointer,
                radius: core * (1.2 + 1.8 * progress),
                color: engine.color,
                colorWidth: 0,
                colorAlpha: 0,
                whiteWidth: 1.5,
                whiteAlpha: 0.8 * (1 - progress),
                glowSigma: 0,
                glowAlpha: 0
            ))
        }
        return rings
    }

    static let rippleExpansion: CGFloat = 36

    static func ring(for ripple: LaserPointerEngine.Ripple, engine: LaserPointerEngine, at now: TimeInterval) -> Ring? {
        let progress = engine.progress(of: ripple, at: now)
        guard progress < 1 else { return nil }
        let eased = 1 - pow(1 - progress, 3)
        let alpha = 1 - progress
        let lineWidth = max(2, ripple.width * 0.6) * (1 - 0.5 * progress)
        return Ring(
            center: ripple.center,
            radius: ripple.width + rippleExpansion * eased,
            color: ripple.color,
            colorWidth: lineWidth,
            colorAlpha: alpha,
            whiteWidth: max(1, lineWidth * 0.35),
            whiteAlpha: alpha * 0.8,
            glowSigma: 4,
            glowAlpha: 0.55
        )
    }

    // MARK: Shared field math (mirrored by the Metal shader)

    /// Anti-aliased coverage of a disc or band of `radius` at `distance`.
    /// Bands thinner than one pixel fade out instead of staying one pixel
    /// wide, so a tapering tail becomes fainter all the way to nothing.
    static func coverage(distance: CGFloat, radius: CGFloat, pixelSize: CGFloat) -> CGFloat {
        guard radius > 0 else { return 0 }
        let effective = max(radius, pixelSize * 0.5)
        return min(max((effective - distance) / pixelSize + 0.5, 0), 1) * (radius / effective)
    }

    /// Gaussian glow `beyond` the body edge, smoothly windowed to exactly zero
    /// at `glowReach` deviations so it never shows a cut edge.
    static func glow(beyond distance: CGFloat, sigma: CGFloat) -> CGFloat {
        let reach = glowReach * sigma
        let window = 1 - LaserPointerStrokeGeometry.smoothstep(glowWindowStart * reach, reach, distance)
        return exp(-0.5 * distance * distance / (sigma * sigma)) * window
    }
}
