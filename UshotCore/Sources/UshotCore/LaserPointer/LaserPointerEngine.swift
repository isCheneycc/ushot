import CoreGraphics
import Foundation

/// A physical-key command accepted while the laser pointer owns the keyboard.
///
/// Commands are resolved from hardware key codes only, never from characters,
/// so an active input method can never open a candidate window or remap them.
public enum LaserPointerKeyCommand: Equatable, Sendable {
    case exit
    case clear
    case selectColor(LaserPointerColor)
    case thinner
    case thicker

    /// Physical key codes for the number row `1`–`6`, in color order.
    public static let colorKeyCodes: [UInt16] = [18, 19, 20, 21, 23, 22]

    /// - Parameter hasCommandControlOrOption: modified combinations (other than
    ///   Shift, which owns stroke holding) are left to the system and menus.
    public init?(keyCode: UInt16, hasCommandControlOrOption: Bool) {
        if keyCode == 53 {
            self = .exit
            return
        }
        guard !hasCommandControlOrOption else { return nil }
        switch keyCode {
        case 51, 117:
            self = .clear
        case 33:
            self = .thinner
        case 30:
            self = .thicker
        default:
            guard
                let index = Self.colorKeyCodes.firstIndex(of: keyCode),
                let color = LaserPointerColor(keyNumber: index + 1)
            else { return nil }
            self = .selectColor(color)
        }
    }
}

/// Deterministic laser-pointer state: emphasis strokes, click ripples, Shift
/// holding and session-only color/width overrides.
///
/// Plain pointer movement draws nothing: the system cursor stays visible and
/// the glowing dot appears only while the left button is down, or briefly
/// as a preview after an idle color or width change.
///
/// Every mutation takes an explicit timestamp so tests can drive time. The
/// engine never reads or writes persisted settings after initialization.
public struct LaserPointerEngine: Sendable {
    public enum Timing {
        /// Lifetime of the dot preview shown after an idle color or width change.
        public static let pointerPreviewLifetime: TimeInterval = 0.55
        /// Lifetime of one click ripple.
        public static let rippleLifetime: TimeInterval = 0.45
        /// Lifetime of the pulse shown when width adjustment hits a limit.
        public static let limitFeedbackLifetime: TimeInterval = 0.25
    }

    /// Movement in points that turns a left-button press into a stroke.
    public static let clickDragThreshold: CGFloat = 4
    public static let widthRange: ClosedRange<CGFloat> = 2...16
    public static let widthStep: CGFloat = 1
    /// Point distance below which consecutive samples are merged.
    static let minimumSampleSpacing: CGFloat = 0.75

    public struct TrailPoint: Equatable, Sendable {
        public let location: CGPoint
        public let timestamp: TimeInterval
        /// When this point starts fading. `nil` while held by Shift.
        public fileprivate(set) var fadeStart: TimeInterval?
    }

    public struct Stroke: Equatable, Sendable, Identifiable {
        public let id: Int
        public let color: LaserPointerColor
        public let width: CGFloat
        public fileprivate(set) var points: [TrailPoint]
        /// True while the first point is still where the stroke began (the
        /// press origin); false once any point has expired. The renderer
        /// draws the stroke's opening half-segment only while this holds.
        public fileprivate(set) var retainsStart = true

        public var isHeld: Bool { points.contains { $0.fadeStart == nil } }
    }

    public struct Ripple: Equatable, Sendable, Identifiable {
        public let id: Int
        public let center: CGPoint
        public let color: LaserPointerColor
        public let width: CGFloat
        public let start: TimeInterval
    }

    public enum ReleaseOutcome: Equatable, Sendable {
        case click(producedRipple: Bool)
        case stroke
    }

    public enum WidthAdjustment: Equatable, Sendable {
        case changed(CGFloat)
        case atLimit(CGFloat)
    }

    private struct Press: Sendable {
        let origin: CGPoint
        var didDrag = false
        var strokeID: Int?
    }

    public private(set) var color: LaserPointerColor
    public private(set) var strokeWidth: CGFloat
    public let trailDuration: TimeInterval
    public let showsClickRipple: Bool
    public private(set) var pointerLocation: CGPoint?
    public private(set) var isShiftHeld = false
    public private(set) var strokes: [Stroke] = []
    public private(set) var ripples: [Ripple] = []
    public private(set) var limitFeedbackStart: TimeInterval?
    /// Start of the fading dot preview after an idle color or width change.
    public private(set) var pointerPreviewStart: TimeInterval?
    private var press: Press?
    private var nextID = 1
    private var scrollAccumulator: CGFloat = 0

    public init(settings: LaserPointerSettings) {
        color = settings.defaultColor
        strokeWidth = settings.thickness.baseWidth
        trailDuration = settings.trailDuration.seconds
        showsClickRipple = settings.showsClickRipple
    }

    public var isPressed: Bool { press != nil }

    /// Whether any visible state is still changing over time. Plain pointer
    /// movement, Shift-held strokes and the Shift hold ring are static, so
    /// they alone never keep the display link running.
    public var needsAnimation: Bool {
        !ripples.isEmpty
            || limitFeedbackStart != nil
            || pointerPreviewStart != nil
            || strokes.contains { stroke in stroke.points.contains { $0.fadeStart != nil } }
    }

    public var hasVisibleContent: Bool {
        !ripples.isEmpty || !strokes.isEmpty || showsPointerIndicator
    }

    /// The glowing dot is drawn only while the left button is down or while
    /// an idle color/width preview fades out.
    public var showsPointerDot: Bool {
        press != nil || pointerPreviewStart != nil
    }

    /// Whether anything is drawn at the pointer: the dot, the Shift hold ring
    /// or the width-limit pulse. When false the overlay draws nothing there
    /// and the system cursor is the only pointer the user sees.
    public var showsPointerIndicator: Bool {
        pointerLocation != nil && (showsPointerDot || isShiftHeld || limitFeedbackStart != nil)
    }

    /// Dot opacity in `0...1`: full while pressed, easing out during a preview.
    public func pointerDotOpacity(at time: TimeInterval) -> CGFloat {
        if press != nil { return 1 }
        guard let start = pointerPreviewStart else { return 0 }
        let progress = Self.progress(elapsed: time - start, lifetime: Timing.pointerPreviewLifetime)
        return 1 - progress * progress
    }

    // MARK: Pointer input

    /// Pointer movement without the left button. It only tracks the
    /// location; nothing is drawn for plain movement.
    public mutating func pointerMoved(to location: CGPoint, at time: TimeInterval) {
        advance(to: time)
        pointerLocation = location
    }

    public mutating func pointerPressed(at location: CGPoint, at time: TimeInterval) {
        advance(to: time)
        pointerLocation = location
        pointerPreviewStart = nil
        press = Press(origin: location)
    }

    public mutating func pointerDragged(to location: CGPoint, at time: TimeInterval) {
        advance(to: time)
        pointerLocation = location
        guard var current = press else { return }
        defer { press = current }
        if !current.didDrag {
            guard distance(current.origin, location) >= Self.clickDragThreshold else { return }
            current.didDrag = true
            current.strokeID = beginStroke(points: [current.origin, location], at: time)
            return
        }
        guard let strokeID = current.strokeID,
              let index = strokes.firstIndex(where: { $0.id == strokeID })
        else {
            // The active stroke was cleared or fully faded; keep drawing in a new one.
            current.strokeID = beginStroke(points: [location], at: time)
            return
        }
        if let last = strokes[index].points.last,
           distance(last.location, location) < Self.minimumSampleSpacing
        {
            return
        }
        // Every earlier point of the active stroke expired: this point starts
        // it afresh, and no surviving piece can move.
        if strokes[index].points.isEmpty { strokes[index].retainsStart = true }
        strokes[index].points.append(makePoint(location, at: time))
    }

    @discardableResult
    public mutating func pointerReleased(at location: CGPoint, at time: TimeInterval) -> ReleaseOutcome? {
        guard press != nil else {
            advance(to: time)
            pointerLocation = location
            return nil
        }
        pointerDragged(to: location, at: time)
        guard let finished = press else { return nil }
        press = nil
        if finished.didDrag { return .stroke }
        guard showsClickRipple else { return .click(producedRipple: false) }
        ripples.append(Ripple(
            id: takeID(),
            center: finished.origin,
            color: color,
            width: strokeWidth,
            start: time
        ))
        return .click(producedRipple: true)
    }

    /// Ends a press whose release was never observed (for example while the
    /// event tap was disabled) without producing a ripple or extending the
    /// stroke; whatever was drawn simply keeps fading.
    public mutating func cancelPress(at time: TimeInterval) {
        advance(to: time)
        press = nil
    }

    // MARK: Shift holding

    /// Shift holds every emphasis stroke drawn while it is down, including a
    /// stroke already in progress when it was pressed. Releasing it fades all
    /// held points together from that instant.
    public mutating func setShiftHeld(_ held: Bool, at time: TimeInterval) {
        advance(to: time)
        guard held != isShiftHeld else { return }
        isShiftHeld = held
        if held {
            guard let strokeID = press?.strokeID,
                  let index = strokes.firstIndex(where: { $0.id == strokeID })
            else { return }
            for pointIndex in strokes[index].points.indices {
                strokes[index].points[pointIndex].fadeStart = nil
            }
        } else {
            for strokeIndex in strokes.indices {
                for pointIndex in strokes[strokeIndex].points.indices
                where strokes[strokeIndex].points[pointIndex].fadeStart == nil {
                    strokes[strokeIndex].points[pointIndex].fadeStart = time
                }
            }
        }
    }

    // MARK: Session commands

    /// Removes every stroke, ripple and pointer preview while staying active.
    public mutating func clear() {
        strokes.removeAll()
        ripples.removeAll()
        limitFeedbackStart = nil
        pointerPreviewStart = nil
        if press?.didDrag == true { press?.strokeID = nil }
    }

    /// Session-only color change; existing strokes keep their own color.
    /// While the button is up the dot briefly previews the new color.
    public mutating func selectColor(_ newColor: LaserPointerColor, at time: TimeInterval) {
        advance(to: time)
        color = newColor
        startPointerPreview(at: time)
    }

    /// Session-only width change by whole steps, clamped to `widthRange`.
    /// While the button is up the dot briefly previews the new width.
    @discardableResult
    public mutating func adjustWidth(steps: Int, at time: TimeInterval) -> WidthAdjustment {
        advance(to: time)
        startPointerPreview(at: time)
        let proposed = strokeWidth + CGFloat(steps) * Self.widthStep
        let clamped = min(max(proposed, Self.widthRange.lowerBound), Self.widthRange.upperBound)
        guard clamped != strokeWidth else {
            limitFeedbackStart = time
            return .atLimit(strokeWidth)
        }
        strokeWidth = clamped
        return .changed(clamped)
    }

    /// Option-scroll width change. Line-based wheels step once per line;
    /// precise (trackpad) deltas accumulate ten points per step. Scrolling up
    /// (positive delta) makes the stroke thicker.
    @discardableResult
    public mutating func adjustWidth(
        scrollDelta: CGFloat,
        hasPreciseDeltas: Bool,
        at time: TimeInterval
    ) -> WidthAdjustment? {
        guard scrollDelta.isFinite, scrollDelta != 0 else { return nil }
        let normalized = hasPreciseDeltas ? scrollDelta / 10 : scrollDelta
        if scrollAccumulator != 0, (scrollAccumulator > 0) != (normalized > 0) {
            scrollAccumulator = 0
        }
        scrollAccumulator += normalized
        let steps = Int(scrollAccumulator.rounded(.towardZero))
        guard steps != 0 else { return nil }
        scrollAccumulator -= CGFloat(steps)
        let result = adjustWidth(steps: steps, at: time)
        if case .atLimit = result { scrollAccumulator = 0 }
        return result
    }

    /// Drops all transient state; used when the session ends.
    public mutating func reset() {
        clear()
        press = nil
        pointerLocation = nil
        isShiftHeld = false
        scrollAccumulator = 0
    }

    // MARK: Time

    /// Prunes expired stroke points, ripples, previews and feedback.
    public mutating func advance(to time: TimeInterval) {
        ripples.removeAll { time - $0.start >= Timing.rippleLifetime }
        if let start = limitFeedbackStart, time - start >= Timing.limitFeedbackLifetime {
            limitFeedbackStart = nil
        }
        if let start = pointerPreviewStart, time - start >= Timing.pointerPreviewLifetime {
            pointerPreviewStart = nil
        }
        let activeStrokeID = press?.strokeID
        for index in strokes.indices {
            let count = strokes[index].points.count
            strokes[index].points.removeAll { point in
                guard let fadeStart = point.fadeStart else { return false }
                return time - fadeStart >= trailDuration
            }
            if strokes[index].points.count != count { strokes[index].retainsStart = false }
        }
        strokes.removeAll { $0.points.isEmpty && $0.id != activeStrokeID }
    }

    /// Fade progress in `0...1` (0 = full strength) for one stroke point.
    public func fadeProgress(of point: TrailPoint, at time: TimeInterval) -> CGFloat {
        guard let fadeStart = point.fadeStart else { return 0 }
        return Self.progress(elapsed: time - fadeStart, lifetime: trailDuration)
    }

    public func progress(of ripple: Ripple, at time: TimeInterval) -> CGFloat {
        Self.progress(elapsed: time - ripple.start, lifetime: Timing.rippleLifetime)
    }

    public func limitFeedbackProgress(at time: TimeInterval) -> CGFloat? {
        guard let start = limitFeedbackStart else { return nil }
        return Self.progress(elapsed: time - start, lifetime: Timing.limitFeedbackLifetime)
    }

    // MARK: Private

    private static func progress(elapsed: TimeInterval, lifetime: TimeInterval) -> CGFloat {
        guard lifetime > 0 else { return 1 }
        return CGFloat(min(max(elapsed / lifetime, 0), 1))
    }

    /// The pressed dot already shows the current color and width.
    private mutating func startPointerPreview(at time: TimeInterval) {
        guard press == nil else { return }
        pointerPreviewStart = time
    }

    private mutating func beginStroke(points locations: [CGPoint], at time: TimeInterval) -> Int {
        let id = takeID()
        strokes.append(Stroke(
            id: id,
            color: color,
            width: strokeWidth,
            points: locations.map { makePoint($0, at: time) }
        ))
        return id
    }

    private func makePoint(_ location: CGPoint, at time: TimeInterval) -> TrailPoint {
        TrailPoint(location: location, timestamp: time, fadeStart: isShiftHeld ? nil : time)
    }

    private mutating func takeID() -> Int {
        defer { nextID += 1 }
        return nextID
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(b.x - a.x, b.y - a.y)
    }
}
