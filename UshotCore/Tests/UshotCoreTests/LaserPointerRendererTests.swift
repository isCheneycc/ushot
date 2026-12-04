import CoreGraphics
import Foundation
import Testing
@testable import UshotCore

struct LaserPointerRendererTests {
    // MARK: Fixtures

    private static func engine(
        width: CGFloat = 8,
        duration: LaserPointerTrailDuration = .medium,
        ripple: Bool = false
    ) -> LaserPointerEngine {
        var engine = LaserPointerEngine(settings: LaserPointerSettings(
            defaultColor: .red,
            thickness: .thick,
            trailDuration: duration,
            showsClickRipple: ripple
        ))
        let steps = Int((width - engine.strokeWidth).rounded())
        if steps != 0 { _ = engine.adjustWidth(steps: steps, at: -10) }
        engine.advance(to: -9)
        #expect(engine.strokeWidth == width)
        return engine
    }

    /// A straight left-to-right drag at `y`, one sample every `interval`.
    private static func straightStroke(
        _ engine: inout LaserPointerEngine,
        from startX: CGFloat = 40,
        to endX: CGFloat = 520,
        y: CGFloat = 60,
        step: CGFloat = 20,
        interval: TimeInterval = 0.025
    ) -> TimeInterval {
        var time: TimeInterval = 0
        engine.pointerPressed(at: CGPoint(x: startX, y: y), at: time)
        var x = startX
        while x < endX {
            x = min(endX, x + step)
            time += interval
            engine.pointerDragged(to: CGPoint(x: x, y: y), at: time)
        }
        engine.pointerReleased(at: CGPoint(x: endX, y: y), at: time)
        return time
    }

    private static func scene(_ engine: LaserPointerEngine, at time: TimeInterval) -> LaserPointerScene {
        var snapshot = engine
        snapshot.advance(to: time)
        return LaserPointerScene(engine: snapshot, at: time)
    }

    /// The reference renderer's 8-bit alpha at a global point.
    private static func alpha(_ scene: LaserPointerScene, _ x: CGFloat, _ y: CGFloat, pixelSize: CGFloat = 1) -> Int {
        Int((scene.sample(at: CGPoint(x: x, y: y), pixelSize: pixelSize).alpha * 255).rounded())
    }

    // MARK: Curve sampling

    @Test func fewerThanTwoSamplesProduceNoVertices() {
        #expect(LaserPointerStrokeGeometry.vertices(points: [], progresses: [], includesStart: true).isEmpty)
        #expect(LaserPointerStrokeGeometry.vertices(points: [.zero], progresses: [0], includesStart: true).isEmpty)
    }

    @Test func subdivisionKeepsEveryChordShortAndPiecesJoined() {
        var generator = SplitMix64(seed: 0xC0FFEE)
        for _ in 0..<100 {
            var point = CGPoint(x: 200, y: 200)
            var points = [point]
            for _ in 0..<Int.random(in: 1...20, using: &generator) {
                point.x += CGFloat.random(in: -90...90, using: &generator)
                point.y += CGFloat.random(in: -90...90, using: &generator)
                points.append(point)
            }
            let vertices = LaserPointerStrokeGeometry.vertices(
                points: points,
                progresses: Array(repeating: 0, count: points.count),
                includesStart: Bool.random(using: &generator)
            )
            for (older, newer) in zip(vertices, vertices.dropFirst()) {
                let chord = hypot(newer.location.x - older.location.x, newer.location.y - older.location.y)
                if older.piece == newer.piece {
                    #expect(chord <= LaserPointerStrokeGeometry.maximumSegmentLength + 0.0001)
                } else {
                    // Consecutive pieces meet exactly: no gaps, no overlaps.
                    #expect(chord < 0.0001)
                }
            }
            #expect(vertices.last?.location == points.last)
        }
    }

    @Test func openingHalfSegmentIsSampledOnlyWhileTheOriginRemains() {
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 30, y: 0), CGPoint(x: 60, y: 0), CGPoint(x: 90, y: 0)]
        let progresses: [CGFloat] = [0, 0, 0, 0]
        let withOrigin = LaserPointerStrokeGeometry.vertices(points: points, progresses: progresses, includesStart: true)
        let withoutOrigin = LaserPointerStrokeGeometry.vertices(points: points, progresses: progresses, includesStart: false)
        #expect(withOrigin.first?.location == points[0])
        #expect(withoutOrigin.first?.location == CGPoint(x: 15, y: 0))
        #expect(abs(LaserPointerStrokeGeometry.extent(of: withOrigin.map(\.location)) - 90) < 0.001)
        #expect(abs(LaserPointerStrokeGeometry.extent(of: withoutOrigin.map(\.location)) - 75) < 0.001)
        // Two samples that still have their origin are one line from it.
        let dash = LaserPointerStrokeGeometry.vertices(
            points: [CGPoint(x: 100, y: 0), CGPoint(x: 140, y: 0)],
            progresses: [0, 0],
            includesStart: true
        )
        #expect(dash.first?.location == CGPoint(x: 100, y: 0))
        #expect(dash.last?.location == CGPoint(x: 140, y: 0))
    }

    @Test func expiringTheOldestSampleNeverMovesTheRemainingCurve() {
        let points = [
            CGPoint(x: 0, y: 0), CGPoint(x: 30, y: 10), CGPoint(x: 50, y: 40),
            CGPoint(x: 90, y: 35), CGPoint(x: 120, y: 70)
        ]
        let progresses: [CGFloat] = [0.9, 0.7, 0.5, 0.3, 0.1]
        let whole = LaserPointerStrokeGeometry.vertices(points: points, progresses: progresses, includesStart: false)
        let pruned = LaserPointerStrokeGeometry.vertices(
            points: Array(points.dropFirst()),
            progresses: Array(progresses.dropFirst()),
            includesStart: false
        )
        let surviving = whole.filter { $0.piece >= 2 }
        #expect(surviving.count == pruned.count)
        for (a, b) in zip(surviving, pruned) {
            #expect(a.location == b.location)
            #expect(a.progress == b.progress)
        }
    }

    @Test func progressIsContinuousAndRetirementEasesTheOldestPieceOut() {
        let vertices = LaserPointerStrokeGeometry.vertices(
            points: [CGPoint(x: 0, y: 0), CGPoint(x: 40, y: 0), CGPoint(x: 80, y: 0), CGPoint(x: 120, y: 0)],
            progresses: [0.95, 0.6, 0.3, 0],
            includesStart: false
        )
        for (older, newer) in zip(vertices, vertices.dropFirst()) where older.piece == newer.piece {
            #expect(newer.progress <= older.progress + 0.000_001)
            #expect(older.progress - newer.progress < 0.2)
        }
        #expect(LaserPointerStrokeGeometry.retirement(forOldestProgress: 0.5) == 1)
        #expect(LaserPointerStrokeGeometry.retirement(forOldestProgress: 1) == 0)
        var previous: CGFloat = 1
        for step in 0...100 {
            let value = LaserPointerStrokeGeometry.retirement(forOldestProgress: 0.85 + CGFloat(step) * 0.0015)
            #expect(value <= previous + 0.000_001)
            previous = value
        }
        // Only the piece whose oldest sample is nearly expired retires.
        #expect(vertices.filter { $0.piece == 1 }.allSatisfy { $0.retirement < 0.5 })
        #expect(vertices.filter { $0.piece > 1 }.allSatisfy { $0.retirement == 1 })
    }

    @Test func extentMeasuresTheDrawnCurveNotTheSamples() {
        // A quick reversal: samples span 26 pt, but the curve turns at x ≈ 104.33.
        let reversal = LaserPointerStrokeGeometry.vertices(
            points: [CGPoint(x: 126, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 113, y: 0)],
            progresses: [0, 0, 0],
            includesStart: false
        )
        #expect(abs(LaserPointerStrokeGeometry.extent(of: reversal.map(\.location)) - (113 - 104 - 1.0 / 3)) < 0.05)
        // Jitter in place stays small however many samples it has.
        let jitter = (0..<40).map { CGPoint(x: 100 + CGFloat($0 % 2) * 3, y: 50 + CGFloat($0 % 3)) }
        let vertices = LaserPointerStrokeGeometry.vertices(
            points: jitter,
            progresses: Array(repeating: 0, count: jitter.count),
            includesStart: false
        )
        #expect(LaserPointerStrokeGeometry.extent(of: vertices.map(\.location)) < 4)
    }

    // MARK: Appearance

    @Test func strokeTapersToAPointAndFadesToNothing() {
        var previousRadius = CGFloat.infinity
        var previousIntensity = CGFloat.infinity
        for step in 0...100 {
            let progress = CGFloat(step) / 100
            let radius = LaserPointerScene.strokeRadius(width: 8, progress: progress)
            let intensity = LaserPointerScene.strokeIntensity(progress: progress)
            #expect(radius < previousRadius)
            #expect(intensity < previousIntensity || intensity == 0)
            previousRadius = radius
            previousIntensity = intensity
        }
        #expect(LaserPointerScene.strokeRadius(width: 8, progress: 1) == 0)
        #expect(LaserPointerScene.strokeIntensity(progress: 1) == 0)
        // No blunt floor: the tail is a needle long before it disappears.
        #expect(LaserPointerScene.strokeRadius(width: 8, progress: 0.95) < 8 * 0.75 * 0.15)
    }

    @Test func glowIsWindowedToExactlyZeroAtItsReach() {
        let sigma: CGFloat = 6
        #expect(LaserPointerScene.glow(beyond: LaserPointerScene.glowReach * sigma, sigma: sigma) == 0)
        var previous = CGFloat.infinity
        for step in 0...200 {
            let value = LaserPointerScene.glow(beyond: CGFloat(step) * 0.1, sigma: sigma)
            #expect(value <= previous)
            previous = value
        }
        let capsule = LaserPointerScene.Capsule(
            start: CGPoint(x: 0, y: 0),
            end: CGPoint(x: 40, y: 0),
            startRadius: 6,
            endRadius: 6,
            startIntensity: 1,
            endIntensity: 1,
            startGlowSigma: sigma,
            endGlowSigma: sigma,
            coreFraction: 1.0 / 3,
            glowStrength: 0.5
        )
        // Nothing reaches the capsule's bounds, so its quad never clips.
        for point in [CGPoint(x: 20, y: capsule.reach), CGPoint(x: -capsule.reach, y: 0), CGPoint(x: 40 + capsule.reach, y: 0)] {
            let value = capsule.field(at: point, pixelSize: 0.5)
            #expect(value.color == 0 && value.core == 0)
        }
    }

    /// Along a straight fading stroke the center line must brighten
    /// smoothly from tail to head: no beads, no bands, no steps.
    @Test func fadingStrokeBrightensSmoothlyAlongItsCenterLine() {
        var engine = Self.engine()
        let end = Self.straightStroke(&engine)
        let scene = Self.scene(engine, at: end + 0.2)
        #expect(scene.groups.count == 1)
        var previous = 0
        var largestStep = 0
        for x in stride(from: CGFloat(20), through: 518, by: 0.5) {
            let value = Self.alpha(scene, x, 60, pixelSize: 0.5)
            #expect(value + 1 >= previous, "dip at x=\(x)")
            // Past the oldest sample's rounded end, the trail interior.
            if x >= 48 { largestStep = max(largestStep, value - previous) }
            previous = max(previous, value)
        }
        #expect(previous > 230)
        // A 20-band layout jumped by tens of levels; the analytic field
        // changes by at most a few levels per half point.
        #expect(largestStep <= 4)
    }

    @Test func pointerDotMeltsIntoTheHeadOfItsStroke() {
        var engine = Self.engine(width: 6)
        engine.pointerPressed(at: CGPoint(x: 40, y: 60), at: 0)
        var time: TimeInterval = 0
        for step in 1...20 {
            time += 0.01
            engine.pointerDragged(to: CGPoint(x: 40 + CGFloat(step) * 10, y: 60), at: time)
        }
        let scene = LaserPointerScene(engine: engine, at: time)
        // One group: stroke and dot share one max-combined field.
        #expect(scene.groups.count == 1)
        #expect(scene.groups.first?.capsules.last?.start == CGPoint(x: 240, y: 60))
        var previous = 0
        for x in stride(from: CGFloat(150), through: 240, by: 0.5) {
            let value = Self.alpha(scene, x, 60, pixelSize: 0.5)
            #expect(value + 1 >= previous, "seam at x=\(x)")
            previous = max(previous, value)
        }
        // A different pointer color is its own group above the stroke.
        engine.selectColor(.blue, at: time)
        let recolored = LaserPointerScene(engine: engine, at: time)
        #expect(recolored.groups.map(\.color) == [.red, .blue])
    }

    @Test func colorGroupsFollowDrawingOrder() {
        var engine = Self.engine()
        engine.setShiftHeld(true, at: 0)
        for (index, color) in [LaserPointerColor.red, .blue, .red].enumerated() {
            engine.selectColor(color, at: 0)
            let y = 40 + CGFloat(index) * 40
            engine.pointerPressed(at: CGPoint(x: 20, y: y), at: 0)
            engine.pointerDragged(to: CGPoint(x: 120, y: y), at: 0.01)
            engine.pointerReleased(at: CGPoint(x: 120, y: y), at: 0.01)
        }
        let scene = LaserPointerScene(engine: engine, at: 0.02)
        #expect(scene.groups.map(\.color) == [.red, .blue, .red])
        #expect(scene.rings.count == 1, "the Shift hold ring")
    }

    // MARK: No second dot, no reappearance

    /// After a pause outlasts the trail, two fresh samples 1 pt apart must not
    /// linger as a bright blob once the button is released.
    @Test func shortRemainingMarkDrawsNoSecondDot() {
        var engine = Self.engine(width: 16, duration: .short, ripple: true)
        engine.pointerPressed(at: CGPoint(x: 40, y: 60), at: 0)
        engine.pointerDragged(to: CGPoint(x: 80, y: 60), at: 0.01)
        engine.pointerDragged(to: CGPoint(x: 120, y: 60), at: 0.02)
        engine.pointerDragged(to: CGPoint(x: 121, y: 60), at: 1.5)
        engine.pointerDragged(to: CGPoint(x: 122, y: 60), at: 1.51)
        engine.pointerReleased(at: CGPoint(x: 122, y: 60), at: 1.52)
        engine.advance(to: 1.53)
        #expect(engine.strokes.first?.points.count == 2)
        #expect(engine.ripples.isEmpty)
        #expect(LaserPointerScene(engine: engine, at: 1.53).isEmpty)
    }

    /// A short mark hidden while held stays hidden while it fades.
    @Test func shortHeldMarkNeverAppearsWhileFading() {
        var engine = Self.engine(width: 16, ripple: true)
        engine.setShiftHeld(true, at: 0)
        engine.pointerPressed(at: CGPoint(x: 100, y: 60), at: 0)
        engine.pointerDragged(to: CGPoint(x: 111, y: 60), at: 0.01)
        engine.pointerDragged(to: CGPoint(x: 122, y: 60), at: 0.02)
        engine.pointerReleased(at: CGPoint(x: 122, y: 60), at: 0.03)
        engine.pointerMoved(to: CGPoint(x: 230, y: 110), at: 0.04)
        engine.setShiftHeld(false, at: 1)
        for time in [0.5, 1.05, 1.125, 1.2, 1.4, 1.7] {
            #expect(Self.scene(engine, at: time).isEmpty, "visible at \(time)")
        }
    }

    /// A single 40 pt drag held with Shift is two samples; it is drawn from
    /// the press origin, not filtered as a 20 pt half-segment.
    @Test func shortTwoSampleDashIsDrawnFromItsOrigin() {
        var engine = Self.engine(width: 16, ripple: true)
        engine.setShiftHeld(true, at: 0)
        engine.pointerPressed(at: CGPoint(x: 100, y: 60), at: 0.6)
        engine.pointerDragged(to: CGPoint(x: 140, y: 60), at: 0.61)
        engine.pointerReleased(at: CGPoint(x: 140, y: 60), at: 0.62)
        engine.setShiftHeld(false, at: 0.63)
        engine.pointerMoved(to: CGPoint(x: 230, y: 110), at: 0.64)
        #expect(engine.strokes.first?.retainsStart == true)
        let scene = Self.scene(engine, at: 0.65)
        for x: CGFloat in [104, 120, 136] {
            #expect(Self.alpha(scene, x, 60) > 100, "missing at x=\(x)")
        }
    }

    /// Samples 126 → 100 → 113 right after a pause: the hook is only about
    /// 8.7 pt wide and never stays behind as a second dot.
    @Test func quickReversalAfterAPauseLeavesNoSecondDot() {
        var engine = Self.engine(width: 16, ripple: true)
        engine.pointerPressed(at: CGPoint(x: 113, y: 60), at: 0)
        engine.pointerDragged(to: CGPoint(x: 117, y: 60), at: 0.01)
        engine.pointerDragged(to: CGPoint(x: 126, y: 60), at: 0.85)
        engine.pointerDragged(to: CGPoint(x: 100, y: 60), at: 0.86)
        engine.pointerDragged(to: CGPoint(x: 113, y: 60), at: 0.87)
        engine.pointerReleased(at: CGPoint(x: 113, y: 60), at: 0.88)
        engine.pointerMoved(to: CGPoint(x: 230, y: 110), at: 0.89)
        for time in [0.9, 1.0, 1.2, 1.5] {
            #expect(Self.scene(engine, at: time).isEmpty, "visible at \(time)")
        }
    }

    /// A fresh flick after a long pause continues the old, faded trail: it
    /// must never be brighter than that trail, so it cannot read as a dot.
    @Test func flickAfterAPauseFadesWithTheTrailItContinues() {
        var engine = Self.engine(width: 10)
        engine.pointerPressed(at: CGPoint(x: 80, y: 60), at: 0)
        var time: TimeInterval = 0
        for step in 1...20 {
            time += 0.01
            engine.pointerDragged(to: CGPoint(x: 80 + CGFloat(step) * 20, y: 60), at: time)
        }
        time += 0.7
        engine.pointerDragged(to: CGPoint(x: 486, y: 62), at: time)
        engine.pointerDragged(to: CGPoint(x: 492, y: 64), at: time + 0.01)
        engine.pointerReleased(at: CGPoint(x: 492, y: 64), at: time + 0.02)
        let scene = Self.scene(engine, at: time + 0.03)
        // The flick is no brighter than the newest part of the old trail.
        let flick = Self.alpha(scene, 490, 63)
        let trail = Self.alpha(scene, 470, 60)
        #expect(flick <= trail + 2)
        #expect(flick < 120)
    }

    @Test func lastRemainingSampleDrawsNoIsolatedDot() {
        var engine = Self.engine(duration: .short)
        engine.pointerPressed(at: CGPoint(x: 40, y: 60), at: 0)
        engine.pointerDragged(to: CGPoint(x: 80, y: 60), at: 0.01)
        engine.pointerDragged(to: CGPoint(x: 120, y: 60), at: 0.02)
        engine.pointerDragged(to: CGPoint(x: 160, y: 60), at: 0.5)
        engine.pointerReleased(at: CGPoint(x: 160, y: 60), at: 0.5)
        let time = engine.trailDuration + 0.05
        engine.advance(to: time)
        #expect(engine.strokes.first?.points.count == 1)
        #expect(LaserPointerScene(engine: engine, at: time).isEmpty)
    }

    /// Over random strokes, the drawn field only ever fades: no location
    /// brightens, the bounds never grow and an empty scene stays empty.
    @Test func fadingNeverBrightensOrReappearsOverRandomStrokes() {
        var generator = SplitMix64(seed: 0x5EED)
        for _ in 0..<60 {
            var engine = LaserPointerEngine(settings: LaserPointerSettings(
                defaultColor: .red,
                thickness: .thick,
                trailDuration: .short,
                showsClickRipple: false
            ))
            var time: TimeInterval = 0
            var point = CGPoint(x: 100, y: 100)
            engine.pointerPressed(at: point, at: time)
            for _ in 0..<Int.random(in: 2...14, using: &generator) {
                time += Double.random(in: 0.005...0.4, using: &generator)
                point.x += CGFloat.random(in: -24...24, using: &generator)
                point.y += CGFloat.random(in: -24...24, using: &generator)
                engine.pointerDragged(to: point, at: time)
            }
            engine.pointerReleased(at: point, at: time)
            engine.pointerMoved(to: CGPoint(x: -500, y: -500), at: time)
            let width = engine.strokeWidth
            let initial = Self.scene(engine, at: time)
            var probes: [CGPoint] = []
            for capsule in initial.groups.flatMap(\.capsules) {
                for offset: CGFloat in [0, width * 0.5, width * 1.5, width * 3] {
                    probes.append(CGPoint(x: capsule.start.x, y: capsule.start.y + offset))
                    probes.append(CGPoint(x: capsule.start.x + offset, y: capsule.start.y))
                }
            }
            var previousValues = probes.map { initial.sample(at: $0, pixelSize: 0.5).alpha }
            var previousBounds = initial.bounds
            var sampleTime = time
            while sampleTime < time + 0.7 {
                sampleTime += 0.01
                let scene = Self.scene(engine, at: sampleTime)
                let values = probes.map { scene.sample(at: $0, pixelSize: 0.5).alpha }
                for (index, value) in values.enumerated() {
                    #expect(value <= previousValues[index] + 0.002, "brightened at \(probes[index])")
                }
                if let bounds = scene.bounds {
                    #expect(previousBounds != nil, "reappeared")
                    if let previousBounds {
                        #expect(previousBounds.insetBy(dx: -0.001, dy: -0.001).contains(bounds), "grew")
                    }
                }
                previousValues = values
                previousBounds = scene.bounds
            }
        }
    }

    // MARK: Metal

    /// The GPU output must match the CPU reference: same field, same
    /// composite, at a non-zero viewport origin and Retina scale.
    @Test func metalRendererMatchesTheReferenceScene() throws {
        guard let harness = try LaserPointerMetalHarness.make() else { return }
        var engine = Self.engine(width: 6, ripple: true)
        let origin = CGPoint(x: 1000, y: 500)
        engine.setShiftHeld(true, at: 0)
        engine.pointerPressed(at: CGPoint(x: origin.x + 30, y: origin.y + 40), at: 0)
        var time: TimeInterval = 0
        for step in 1...30 {
            time += 0.008
            let t = CGFloat(step) / 30
            engine.pointerDragged(to: CGPoint(x: origin.x + 30 + 200 * t, y: origin.y + 40 + 60 * sin(t * .pi)), at: time)
        }
        engine.pointerReleased(at: CGPoint(x: origin.x + 230, y: origin.y + 40), at: time)
        engine.setShiftHeld(false, at: time)
        engine.selectColor(.blue, at: time)
        engine.pointerPressed(at: CGPoint(x: origin.x + 260, y: origin.y + 120), at: time + 0.01)
        engine.pointerReleased(at: CGPoint(x: origin.x + 260, y: origin.y + 120), at: time + 0.02)
        engine.pointerPressed(at: CGPoint(x: origin.x + 60, y: origin.y + 130), at: time + 0.03)
        for step in 1...10 {
            engine.pointerDragged(to: CGPoint(x: origin.x + 60 + CGFloat(step) * 12, y: origin.y + 130 - CGFloat(step) * 3), at: time + 0.03 + Double(step) * 0.01)
        }
        let renderTime = time + 0.2
        let scene = LaserPointerScene(engine: engine, at: renderTime)
        #expect(scene.groups.count == 2)
        #expect(!scene.rings.isEmpty)
        let viewport = CGRect(x: origin.x, y: origin.y, width: 320, height: 180)
        let scale: CGFloat = 2
        let image = try harness.render(scene, viewport: viewport, scale: scale)
        var worst = 0
        var visible = 0
        for y in stride(from: 0, to: image.height, by: 3) {
            for x in stride(from: 0, to: image.width, by: 3) {
                let point = CGPoint(
                    x: viewport.minX + (CGFloat(x) + 0.5) / scale,
                    y: viewport.maxY - (CGFloat(y) + 0.5) / scale
                )
                let expected = scene.sample(at: point, pixelSize: 1 / scale)
                let actual = image.pixel(x: x, y: y)
                let channels: [(CGFloat, UInt8)] = [
                    (expected.alpha, actual.alpha),
                    (expected.red, actual.red),
                    (expected.green, actual.green),
                    (expected.blue, actual.blue)
                ]
                for (reference, gpu) in channels {
                    worst = max(worst, abs(Int((reference * 255).rounded()) - Int(gpu)))
                }
                if actual.alpha > 0 { visible += 1 }
            }
        }
        #expect(visible > 500)
        #expect(worst <= 3, "largest GPU/CPU difference: \(worst)")
    }

    /// GPU center line of a fading stroke: monotonic, no steps, and the tail
    /// fades out to nothing instead of ending in a blunt cap.
    @Test func metalFadingStrokeIsContinuousAndEndsInANeedle() throws {
        guard let harness = try LaserPointerMetalHarness.make() else { return }
        var engine = Self.engine()
        let end = Self.straightStroke(&engine, from: 20, to: 580, step: 10, interval: 0.02)
        var snapshot = engine
        snapshot.advance(to: end + 0.2)
        let image = try harness.render(snapshot, at: end + 0.2, size: CGSize(width: 600, height: 120), scale: 2)
        // y = 60 pt lies between pixel rows 119 and 120 at scale 2.
        var previous = 0
        var largestStep = 0
        var firstVisible: Int?
        for x in 0..<(580 * 2) {
            let value = max(image.alpha(x: x, y: 119), image.alpha(x: x, y: 120))
            if value > 0, firstVisible == nil { firstVisible = x }
            #expect(value + 1 >= previous, "dip at pixel \(x)")
            largestStep = max(largestStep, value - previous)
            previous = max(previous, value)
        }
        #expect(previous > 200)
        #expect(largestStep <= 4)
        // The faded tail is a needle: near its visible end the stroke is
        // both faint and narrower than one point.
        guard let tail = firstVisible else {
            Issue.record("stroke not drawn")
            return
        }
        let near = tail + 20
        let column = (0..<image.height).map { image.alpha(x: near, y: $0) }
        #expect((column.max() ?? 255) < 40)
        #expect(column.filter { $0 > 8 }.count <= 2)
    }

    /// No square glow edges: the alpha just inside a lone capsule's quad is
    /// zero all the way around.
    @Test func metalGlowHasNoSquareClippingEdge() throws {
        guard let harness = try LaserPointerMetalHarness.make() else { return }
        let capsule = LaserPointerScene.Capsule(
            start: CGPoint(x: 60, y: 60),
            end: CGPoint(x: 140, y: 100),
            startRadius: 6,
            endRadius: 6,
            startIntensity: 1,
            endIntensity: 1,
            startGlowSigma: 7,
            endGlowSigma: 7,
            coreFraction: 1.0 / 3,
            glowStrength: 0.5
        )
        let scene = LaserPointerScene(groups: [.init(color: .red, capsules: [capsule])], rings: [])
        let image = try harness.render(scene, viewport: CGRect(x: 0, y: 0, width: 200, height: 160), scale: 2)
        let reach = capsule.reach
        var outsideReach = 0
        var nearReach = 0
        for y in 0..<image.height {
            for x in 0..<image.width {
                let point = CGPoint(x: (CGFloat(x) + 0.5) / 2, y: 160 - (CGFloat(y) + 0.5) / 2)
                let value = image.alpha(x: x, y: y)
                let distance = Self.distance(from: point, toSegment: capsule.start, capsule.end)
                if distance > reach, value > 0 { outsideReach += 1 }
                if distance > reach - 2, value > 2 { nearReach += 1 }
            }
        }
        #expect(outsideReach == 0)
        #expect(nearReach == 0)
    }

    @Test func metalEmptySceneClearsTheTarget() throws {
        guard let harness = try LaserPointerMetalHarness.make() else { return }
        let image = try harness.render(
            LaserPointerScene(groups: [], rings: []),
            viewport: CGRect(x: 0, y: 0, width: 64, height: 64),
            scale: 2
        )
        #expect(!image.hasVisiblePixel)
        // Content entirely outside the viewport draws nothing either.
        var engine = Self.engine()
        let end = Self.straightStroke(&engine)
        let offscreen = try harness.render(
            LaserPointerScene(engine: engine, at: end),
            viewport: CGRect(x: 2000, y: 2000, width: 64, height: 64),
            scale: 2
        )
        #expect(!offscreen.hasVisiblePixel)
    }

    private static func distance(from point: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let t = min(max(((point.x - a.x) * dx + (point.y - a.y) * dy) / (dx * dx + dy * dy), 0), 1)
        return hypot(point.x - (a.x + dx * t), point.y - (a.y + dy * t))
    }
}

/// Deterministic generator so the randomized tests are reproducible.
private struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
