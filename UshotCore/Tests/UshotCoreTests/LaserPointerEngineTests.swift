import CoreGraphics
import Foundation
import Testing
@testable import UshotCore

struct LaserPointerEngineTests {
    private func engine(
        duration: LaserPointerTrailDuration = .medium,
        ripple: Bool = true,
        color: LaserPointerColor = .red,
        thickness: LaserPointerThickness = .medium
    ) -> LaserPointerEngine {
        LaserPointerEngine(settings: LaserPointerSettings(
            defaultColor: color,
            thickness: thickness,
            trailDuration: duration,
            showsClickRipple: ripple
        ))
    }

    /// Presses at `start`, drags through `points` 10 ms apart and releases.
    @discardableResult
    private func drawStroke(
        _ engine: inout LaserPointerEngine,
        from start: CGPoint,
        through points: [CGPoint],
        at time: TimeInterval
    ) -> LaserPointerEngine.ReleaseOutcome? {
        engine.pointerPressed(at: start, at: time)
        var current = time
        for point in points {
            current += 0.01
            engine.pointerDragged(to: point, at: current)
        }
        return engine.pointerReleased(at: points.last ?? start, at: current + 0.01)
    }

    // MARK: Plain movement and the pointer dot

    @Test
    func plainMovementDrawsNothingAndNeverAnimates() {
        var engine = engine()
        for index in 0..<50 {
            engine.pointerMoved(to: CGPoint(x: Double(index) * 7, y: 3), at: 10 + Double(index) * 0.008)
            #expect(!engine.showsPointerIndicator)
            #expect(!engine.needsAnimation)
        }
        #expect(engine.pointerLocation == CGPoint(x: 343, y: 3))
        #expect(!engine.showsPointerDot)
        #expect(engine.pointerDotOpacity(at: 11) == 0)
        #expect(!engine.hasVisibleContent)
        #expect(engine.strokes.isEmpty)
        #expect(engine.ripples.isEmpty)
    }

    @Test
    func dotIsVisibleOnlyWhileTheLeftButtonIsDown() {
        var engine = engine(ripple: false)
        engine.pointerMoved(to: .zero, at: 0)
        engine.pointerPressed(at: .zero, at: 0.1)
        #expect(engine.showsPointerDot)
        #expect(engine.showsPointerIndicator)
        #expect(engine.pointerDotOpacity(at: 5) == 1)
        engine.pointerDragged(to: CGPoint(x: 40, y: 0), at: 0.2)
        #expect(engine.showsPointerDot)
        engine.pointerReleased(at: CGPoint(x: 40, y: 0), at: 0.3)
        #expect(!engine.showsPointerDot)
        #expect(!engine.showsPointerIndicator)
        #expect(engine.pointerDotOpacity(at: 0.3) == 0)
        // Only the fading emphasis stroke remains.
        #expect(engine.strokes.count == 1)
    }

    @Test
    func idleColorChangePreviewsTheDotThenFades() throws {
        var engine = engine()
        engine.pointerMoved(to: CGPoint(x: 30, y: 30), at: 0)
        engine.selectColor(.green, at: 1)
        #expect(engine.color == .green)
        #expect(engine.showsPointerDot)
        #expect(engine.showsPointerIndicator)
        #expect(engine.needsAnimation)
        #expect(engine.pointerDotOpacity(at: 1) == 1)
        let midway = engine.pointerDotOpacity(at: 1 + LaserPointerEngine.Timing.pointerPreviewLifetime / 2)
        #expect(midway > 0 && midway < 1)

        engine.advance(to: 1 + LaserPointerEngine.Timing.pointerPreviewLifetime - 0.01)
        #expect(engine.showsPointerDot)
        engine.advance(to: 1 + LaserPointerEngine.Timing.pointerPreviewLifetime + 0.001)
        #expect(!engine.showsPointerDot)
        #expect(!engine.showsPointerIndicator)
        #expect(!engine.needsAnimation)
        #expect(engine.pointerPreviewStart == nil)
    }

    @Test
    func idleWidthChangePreviewsAndLimitPulseOverlaysIt() {
        var engine = engine(thickness: .thick)
        engine.pointerMoved(to: .zero, at: 0)
        #expect(engine.adjustWidth(steps: 1, at: 1) == .changed(9))
        #expect(engine.pointerPreviewStart == 1)
        #expect(engine.limitFeedbackStart == nil)
        for _ in 0..<10 { engine.adjustWidth(steps: 1, at: 2) }
        #expect(engine.adjustWidth(steps: 1, at: 3) == .atLimit(16))
        #expect(engine.pointerPreviewStart == 3)
        #expect(engine.limitFeedbackStart == 3)
        #expect(engine.showsPointerDot)
        // Sub-step Option-scroll input changes nothing and starts no preview.
        engine.advance(to: 10)
        #expect(engine.adjustWidth(scrollDelta: 3, hasPreciseDeltas: true, at: 10) == nil)
        #expect(engine.pointerPreviewStart == nil)
        #expect(!engine.needsAnimation)
    }

    @Test
    func pressedAdjustmentsNeverLeaveAPreviewAfterRelease() {
        var engine = engine()
        engine.selectColor(.blue, at: 0)
        engine.pointerPressed(at: .zero, at: 0.1)
        #expect(engine.pointerPreviewStart == nil)
        engine.selectColor(.purple, at: 0.2)
        engine.adjustWidth(steps: 1, at: 0.25)
        #expect(engine.pointerPreviewStart == nil)
        engine.pointerReleased(at: .zero, at: 0.3)
        #expect(!engine.showsPointerDot)
        #expect(engine.color == .purple)
    }

    @Test
    func idleShiftShowsOnlyAStaticHoldRing() {
        var engine = engine()
        engine.pointerMoved(to: CGPoint(x: 5, y: 5), at: 0)
        engine.setShiftHeld(true, at: 1)
        #expect(engine.showsPointerIndicator)
        #expect(!engine.showsPointerDot)
        #expect(engine.pointerDotOpacity(at: 1) == 0)
        #expect(!engine.needsAnimation)
        engine.pointerMoved(to: CGPoint(x: 50, y: 5), at: 2)
        #expect(engine.showsPointerIndicator)
        #expect(!engine.needsAnimation)
        engine.setShiftHeld(false, at: 3)
        #expect(!engine.showsPointerIndicator)
        #expect(!engine.hasVisibleContent)
    }

    // MARK: Emphasis strokes

    @Test(arguments: LaserPointerTrailDuration.allCases)
    func emphasisStrokeFadesWithConfiguredDuration(duration: LaserPointerTrailDuration) throws {
        var engine = engine(duration: duration)
        let outcome = drawStroke(
            &engine,
            from: CGPoint(x: 0, y: 0),
            through: [CGPoint(x: 10, y: 0)],
            at: 100
        )
        #expect(outcome == .stroke)
        #expect(engine.strokes.count == 1)
        #expect(engine.ripples.isEmpty)
        // Both points were stamped when the drag crossed the threshold.
        let stamped = 100.01
        engine.advance(to: stamped + duration.seconds - 0.01)
        #expect(engine.strokes.count == 1)
        let point = try #require(engine.strokes.first?.points.first)
        let progress = engine.fadeProgress(of: point, at: stamped + duration.seconds / 2)
        #expect(abs(progress - 0.5) < 0.001)
        engine.advance(to: stamped + duration.seconds + 0.001)
        #expect(engine.strokes.isEmpty)
        #expect(!engine.needsAnimation)
    }

    @Test
    func strokeTailFadesBeforeItsHead() throws {
        var engine = engine(duration: .short)
        engine.pointerPressed(at: CGPoint(x: 0, y: 0), at: 0)
        engine.pointerDragged(to: CGPoint(x: 10, y: 0), at: 0.0)
        engine.pointerDragged(to: CGPoint(x: 20, y: 0), at: 0.4)
        engine.advance(to: 0.65)
        let points = try #require(engine.strokes.first?.points)
        #expect(points.map(\.location) == [CGPoint(x: 20, y: 0)])
        #expect(engine.isPressed)
    }

    @Test
    func consecutiveStrokesFadeIndependently() {
        var engine = engine(duration: .medium)
        drawStroke(&engine, from: .zero, through: [CGPoint(x: 30, y: 0)], at: 0)
        drawStroke(&engine, from: CGPoint(x: 0, y: 50), through: [CGPoint(x: 30, y: 50)], at: 0.5)
        #expect(engine.strokes.count == 2)
        #expect(engine.strokes[0].id != engine.strokes[1].id)

        engine.advance(to: 1.02)
        #expect(engine.strokes.count == 1)
        #expect(engine.strokes.first?.points.first?.location == CGPoint(x: 0, y: 50))
        engine.advance(to: 1.52)
        #expect(engine.strokes.isEmpty)
    }

    // MARK: Click ripple

    @Test
    func clickWithinThresholdProducesRipple() throws {
        var engine = engine()
        engine.pointerPressed(at: CGPoint(x: 100, y: 100), at: 5)
        engine.pointerDragged(to: CGPoint(x: 102, y: 102), at: 5.01)
        let outcome = engine.pointerReleased(at: CGPoint(x: 102.5, y: 102.5), at: 5.02)
        #expect(outcome == .click(producedRipple: true))
        #expect(engine.strokes.isEmpty)
        let ripple = try #require(engine.ripples.first)
        #expect(ripple.center == CGPoint(x: 100, y: 100))
        #expect(ripple.color == .red)
        #expect(engine.needsAnimation)

        engine.advance(to: 5.02 + 0.44)
        #expect(engine.ripples.count == 1)
        engine.advance(to: 5.02 + 0.451)
        #expect(engine.ripples.isEmpty)
    }

    @Test
    func rapidClicksStackRipples() {
        var engine = engine()
        for index in 0..<3 {
            let time = Double(index) * 0.1
            engine.pointerPressed(at: CGPoint(x: 10, y: 10), at: time)
            engine.pointerReleased(at: CGPoint(x: 10, y: 10), at: time + 0.02)
        }
        #expect(engine.ripples.count == 3)
        #expect(Set(engine.ripples.map(\.id)).count == 3)
    }

    @Test
    func disabledRippleSettingProducesNoRipple() {
        var engine = engine(ripple: false)
        engine.pointerPressed(at: .zero, at: 0)
        #expect(engine.pointerReleased(at: .zero, at: 0.05) == .click(producedRipple: false))
        #expect(engine.ripples.isEmpty)
        #expect(!engine.needsAnimation)
    }

    @Test
    func dragPastThresholdNeverProducesRipple() {
        var engine = engine()
        engine.pointerPressed(at: .zero, at: 0)
        engine.pointerDragged(to: CGPoint(x: 4, y: 0), at: 0.01)
        #expect(engine.pointerReleased(at: .zero, at: 0.02) == .stroke)
        #expect(engine.ripples.isEmpty)
        #expect(engine.strokes.first?.points.first?.location == .zero)
    }

    // MARK: Shift holding

    @Test
    func shiftHoldsEveryStrokeDrawnWhileDown() throws {
        var engine = engine(duration: .short)
        engine.setShiftHeld(true, at: 0)
        drawStroke(&engine, from: .zero, through: [CGPoint(x: 20, y: 0)], at: 0)
        drawStroke(&engine, from: CGPoint(x: 0, y: 30), through: [CGPoint(x: 20, y: 30)], at: 1)
        engine.pointerMoved(to: CGPoint(x: 100, y: 100), at: 2)
        engine.pointerMoved(to: CGPoint(x: 150, y: 100), at: 2.01)

        engine.advance(to: 30)
        #expect(engine.strokes.count == 2)
        #expect(engine.strokes.allSatisfy { $0.isHeld })
        #expect(!engine.showsPointerDot)
        let point = try #require(engine.strokes.first?.points.first)
        #expect(engine.fadeProgress(of: point, at: 30) == 0)
        // Static held strokes alone do not keep the display link running.
        #expect(!engine.needsAnimation)
        #expect(engine.hasVisibleContent)
    }

    @Test
    func releasingShiftFadesEveryHeldStrokeTogether() {
        var engine = engine(duration: .medium)
        engine.setShiftHeld(true, at: 0)
        drawStroke(&engine, from: .zero, through: [CGPoint(x: 20, y: 0)], at: 0)
        drawStroke(&engine, from: CGPoint(x: 0, y: 30), through: [CGPoint(x: 20, y: 30)], at: 5)

        engine.setShiftHeld(false, at: 10)
        #expect(engine.strokes.allSatisfy { !$0.isHeld })
        #expect(engine.strokes.flatMap(\.points).allSatisfy { $0.fadeStart == 10 })
        #expect(engine.needsAnimation)
        engine.advance(to: 10.99)
        #expect(engine.strokes.count == 2)
        engine.advance(to: 11.001)
        #expect(engine.strokes.isEmpty)
    }

    @Test
    func shiftPressedMidStrokeHoldsTheWholeActiveStroke() throws {
        var engine = engine(duration: .short)
        engine.pointerPressed(at: .zero, at: 0)
        engine.pointerDragged(to: CGPoint(x: 10, y: 0), at: 0.1)
        engine.pointerDragged(to: CGPoint(x: 20, y: 0), at: 0.3)
        engine.setShiftHeld(true, at: 0.5)
        engine.pointerDragged(to: CGPoint(x: 30, y: 0), at: 0.6)
        engine.pointerReleased(at: CGPoint(x: 30, y: 0), at: 0.7)

        engine.advance(to: 20)
        let stroke = try #require(engine.strokes.first)
        #expect(stroke.points.count == 4)
        #expect(stroke.points.allSatisfy { $0.fadeStart == nil })
    }

    @Test
    func shiftDoesNotResurrectAnAlreadyFadingStroke() {
        var engine = engine(duration: .medium)
        drawStroke(&engine, from: .zero, through: [CGPoint(x: 20, y: 0)], at: 0)
        engine.setShiftHeld(true, at: 0.5)
        engine.advance(to: 1.1)
        #expect(engine.strokes.isEmpty)
        #expect(engine.isShiftHeld)
    }

    @Test
    func strokeContinuingAfterShiftReleaseFadesNewPointsNormally() throws {
        var engine = engine(duration: .short)
        engine.setShiftHeld(true, at: 0)
        engine.pointerPressed(at: .zero, at: 0)
        engine.pointerDragged(to: CGPoint(x: 10, y: 0), at: 0.1)
        engine.setShiftHeld(false, at: 1)
        engine.pointerDragged(to: CGPoint(x: 20, y: 0), at: 1.2)
        let points = try #require(engine.strokes.first?.points)
        #expect(points.map(\.fadeStart) == [1, 1, 1.2])
        engine.advance(to: 1.61)
        #expect(engine.strokes.first?.points.map(\.location) == [CGPoint(x: 20, y: 0)])
    }

    // MARK: Clear and exit

    @Test
    func clearRemovesEverythingButKeepsTheSessionUsable() {
        var engine = engine()
        engine.setShiftHeld(true, at: 0)
        drawStroke(&engine, from: .zero, through: [CGPoint(x: 20, y: 0)], at: 0)
        engine.pointerPressed(at: CGPoint(x: 50, y: 50), at: 1)
        engine.pointerReleased(at: CGPoint(x: 50, y: 50), at: 1.01)
        engine.pointerMoved(to: CGPoint(x: 60, y: 60), at: 1.02)
        engine.pointerPressed(at: CGPoint(x: 60, y: 60), at: 1.03)
        engine.pointerDragged(to: CGPoint(x: 80, y: 60), at: 1.04)

        engine.clear()
        #expect(engine.strokes.isEmpty)
        #expect(engine.ripples.isEmpty)
        #expect(engine.pointerPreviewStart == nil)
        #expect(engine.isPressed)
        #expect(engine.isShiftHeld)

        engine.pointerDragged(to: CGPoint(x: 90, y: 60), at: 1.05)
        #expect(engine.strokes.count == 1)
        #expect(engine.strokes.first?.points.map(\.location) == [CGPoint(x: 90, y: 60)])
    }

    @Test
    func resetDropsEveryTransientState() {
        var engine = engine()
        engine.setShiftHeld(true, at: 0)
        drawStroke(&engine, from: .zero, through: [CGPoint(x: 20, y: 0)], at: 0)
        engine.pointerPressed(at: .zero, at: 1)
        engine.reset()
        #expect(!engine.hasVisibleContent)
        #expect(!engine.needsAnimation)
        #expect(!engine.isPressed)
        #expect(!engine.isShiftHeld)
        #expect(engine.pointerLocation == nil)
    }

    // MARK: Session-only color and width

    @Test
    func colorKeysFollowPhysicalNumberRowOrder() {
        let expected: [UInt16: LaserPointerColor] = [
            18: .red, 19: .orange, 20: .yellow, 21: .green, 23: .blue, 22: .purple
        ]
        for (keyCode, color) in expected {
            #expect(
                LaserPointerKeyCommand(keyCode: keyCode, hasCommandControlOrOption: false)
                    == .selectColor(color)
            )
            #expect(LaserPointerKeyCommand(keyCode: keyCode, hasCommandControlOrOption: true) == nil)
        }
        #expect(LaserPointerColor.allCases.map(\.keyNumber) == [1, 2, 3, 4, 5, 6])
        #expect(LaserPointerColor(keyNumber: 0) == nil)
        #expect(LaserPointerColor(keyNumber: 7) == nil)
    }

    @Test
    func controlKeysResolveFromKeyCodes() {
        #expect(LaserPointerKeyCommand(keyCode: 53, hasCommandControlOrOption: false) == .exit)
        #expect(LaserPointerKeyCommand(keyCode: 53, hasCommandControlOrOption: true) == .exit)
        #expect(LaserPointerKeyCommand(keyCode: 51, hasCommandControlOrOption: false) == .clear)
        #expect(LaserPointerKeyCommand(keyCode: 117, hasCommandControlOrOption: false) == .clear)
        #expect(LaserPointerKeyCommand(keyCode: 33, hasCommandControlOrOption: false) == .thinner)
        #expect(LaserPointerKeyCommand(keyCode: 30, hasCommandControlOrOption: false) == .thicker)
        #expect(LaserPointerKeyCommand(keyCode: 12, hasCommandControlOrOption: true) == nil)
        #expect(LaserPointerKeyCommand(keyCode: 0, hasCommandControlOrOption: false) == nil)
    }

    @Test
    func colorChangeAffectsOnlyNewContentAndNeverTheSettings() {
        let settings = LaserPointerSettings(defaultColor: .blue)
        var engine = LaserPointerEngine(settings: settings)
        drawStroke(&engine, from: .zero, through: [CGPoint(x: 20, y: 0)], at: 0)
        engine.selectColor(.yellow, at: 0.05)
        drawStroke(&engine, from: CGPoint(x: 0, y: 30), through: [CGPoint(x: 20, y: 30)], at: 0.1)
        engine.pointerPressed(at: CGPoint(x: 5, y: 5), at: 0.2)
        engine.pointerReleased(at: CGPoint(x: 5, y: 5), at: 0.21)

        #expect(engine.color == .yellow)
        #expect(engine.strokes.map(\.color) == [.blue, .yellow])
        #expect(engine.ripples.first?.color == .yellow)
        #expect(settings == LaserPointerSettings(defaultColor: .blue))
        #expect(LaserPointerEngine(settings: settings).color == .blue)
    }

    @Test
    func bracketStepsAdjustWidthWithinLimits() {
        let settings = LaserPointerSettings(thickness: .thick)
        var engine = LaserPointerEngine(settings: settings)
        #expect(engine.strokeWidth == 8)
        #expect(engine.adjustWidth(steps: 1, at: 0) == .changed(9))
        drawStroke(&engine, from: .zero, through: [CGPoint(x: 20, y: 0)], at: 0)
        #expect(engine.strokes.first?.width == 9)

        for _ in 0..<20 { engine.adjustWidth(steps: 1, at: 1) }
        #expect(engine.strokeWidth == LaserPointerEngine.widthRange.upperBound)
        #expect(engine.adjustWidth(steps: 1, at: 2) == .atLimit(16))
        #expect(engine.limitFeedbackStart == 2)
        #expect(engine.needsAnimation)
        engine.advance(to: 2.3)
        #expect(engine.limitFeedbackStart == nil)

        for _ in 0..<30 { engine.adjustWidth(steps: -1, at: 3) }
        #expect(engine.strokeWidth == LaserPointerEngine.widthRange.lowerBound)
        #expect(engine.adjustWidth(steps: -1, at: 4) == .atLimit(2))
        #expect(settings.thickness == .thick)
        #expect(LaserPointerEngine(settings: settings).strokeWidth == 8)
    }

    @Test
    func optionScrollAccumulatesIntoWholeSteps() {
        var engine = engine(thickness: .medium)
        // Precise (trackpad) deltas step once per 10 points.
        #expect(engine.adjustWidth(scrollDelta: 4, hasPreciseDeltas: true, at: 0) == nil)
        #expect(engine.adjustWidth(scrollDelta: 7, hasPreciseDeltas: true, at: 0.01) == .changed(6))
        #expect(engine.strokeWidth == 6)
        // Reversing direction discards the partial accumulation.
        #expect(engine.adjustWidth(scrollDelta: -9, hasPreciseDeltas: true, at: 0.02) == nil)
        #expect(engine.adjustWidth(scrollDelta: -2, hasPreciseDeltas: true, at: 0.03) == .changed(5))
        // Line-based wheels step once per line.
        #expect(engine.adjustWidth(scrollDelta: -1, hasPreciseDeltas: false, at: 0.04) == .changed(4))
        #expect(engine.adjustWidth(scrollDelta: 0, hasPreciseDeltas: false, at: 0.05) == nil)
        #expect(engine.adjustWidth(scrollDelta: .nan, hasPreciseDeltas: false, at: 0.06) == nil)
        #expect(engine.strokeWidth == 4)
    }

    @Test
    func factoryDefaultsMatchTheProductContract() {
        let settings = LaserPointerSettings()
        #expect(settings.defaultColor == .red)
        #expect(settings.thickness == .medium)
        #expect(settings.trailDuration == .medium)
        #expect(settings.showsClickRipple)
        #expect(LaserPointerTrailDuration.allCases.map(\.seconds) == [0.6, 1.0, 1.8])
        #expect(LaserPointerThickness.allCases.map(\.baseWidth) == [3, 5, 8])
        #expect(LaserPointerColor.allCases == [.red, .orange, .yellow, .green, .blue, .purple])
        #expect(LaserPointerColor.red.hex == "#FF2D2D")
    }

    @Test
    func cancelledPressLeavesNoRippleAndKeepsTheStrokeFading() {
        var engine = engine()
        engine.pointerPressed(at: CGPoint(x: 10, y: 10), at: 0)
        engine.cancelPress(at: 0.05)
        #expect(!engine.isPressed)
        #expect(engine.ripples.isEmpty)
        #expect(engine.pointerReleased(at: CGPoint(x: 10, y: 10), at: 0.06) == nil)

        engine.pointerPressed(at: CGPoint(x: 10, y: 10), at: 1)
        engine.pointerDragged(to: CGPoint(x: 40, y: 10), at: 1.01)
        engine.pointerDragged(to: CGPoint(x: 70, y: 10), at: 1.02)
        let points = engine.strokes.first?.points.count
        engine.cancelPress(at: 1.03)
        #expect(!engine.isPressed)
        #expect(engine.ripples.isEmpty)
        #expect(engine.strokes.first?.points.count == points)
    }

    @Test
    func strokeLosesItsStartOnceItsFirstPointExpires() {
        var engine = engine(duration: .short)
        engine.pointerPressed(at: CGPoint(x: 0, y: 0), at: 0)
        engine.pointerDragged(to: CGPoint(x: 20, y: 0), at: 0.01)
        engine.pointerDragged(to: CGPoint(x: 40, y: 0), at: 0.3)
        engine.pointerReleased(at: CGPoint(x: 40, y: 0), at: 0.31)
        engine.advance(to: 0.5)
        #expect(engine.strokes.first?.retainsStart == true)
        engine.advance(to: engine.trailDuration + 0.05)
        #expect(engine.strokes.first?.retainsStart == false)
        #expect(engine.strokes.first?.points.count == 1)
    }

    @Test
    func continuingAFullyFadedActiveStrokeStartsItAfresh() {
        var engine = engine(duration: .short)
        engine.pointerPressed(at: CGPoint(x: 0, y: 0), at: 0)
        engine.pointerDragged(to: CGPoint(x: 30, y: 0), at: 0.01)
        engine.pointerDragged(to: CGPoint(x: 60, y: 0), at: 0.02)
        // Hold the button until every point expired, then keep drawing.
        engine.pointerDragged(to: CGPoint(x: 100, y: 0), at: 1.0)
        #expect(engine.strokes.count == 1)
        #expect(engine.strokes.first?.points.count == 1)
        #expect(engine.strokes.first?.retainsStart == true)
        engine.pointerDragged(to: CGPoint(x: 140, y: 0), at: 1.01)
        #expect(engine.strokes.first?.retainsStart == true)
        engine.pointerReleased(at: CGPoint(x: 140, y: 0), at: 1.02)
        engine.advance(to: 1.0 + engine.trailDuration + 0.005)
        #expect(engine.strokes.first?.retainsStart == false)
    }
}
