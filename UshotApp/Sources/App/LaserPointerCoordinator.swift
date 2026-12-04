import AppKit
import ApplicationServices
import Metal
import QuartzCore
import UshotCore

/// Owns one live (never frozen) laser-pointer session across every display.
///
/// When macOS grants Accessibility access, the overlay panels ignore mouse
/// events and a session-level, mouse-only event tap decides what the laser
/// pointer consumes (`LaserPointerMouseRouter`): presses on content draw,
/// presses on the menu bar, status items and open menus stay native, and
/// every plain scroll passes untouched so Window Server delivers the complete
/// native scroll, gesture and momentum stream to the window under the pointer.
/// Without that access the panels intercept every click themselves and plain
/// scrolling is dropped. Keyboard commands always come from a local monitor
/// on the key overlay panel and resolve physical key codes only; the tap never
/// observes key events. Plain pointer movement keeps the normal system cursor
/// and draws nothing; the glowing dot replaces the cursor only while the left
/// button is down. Captures, the color picker and the screen ruler end the
/// session before they start, so laser content can never enter a screenshot.
@MainActor
final class LaserPointerCoordinator {
    private enum InputMode: String {
        /// Mouse-only event tap; the panels ignore mouse events.
        case eventTap = "event-tap"
        /// The panels intercept mouse input; plain scrolling is dropped.
        case overlay
    }

    var onError: ((Error) -> Void)?
    var isSessionActive: Bool { !panels.isEmpty }

    private let settingsStore: SettingsStore
    private var engine: LaserPointerEngine?
    private var panels: [PixelToolOverlayPanel] = []
    private var views: [LaserPointerOverlayView] = []
    private var keyboardMonitor: Any?
    private var displayConfigurationObserver: NSObjectProtocol?
    private var menuTrackingObservers: [NSObjectProtocol] = []
    private var openMenuCount = 0
    private var sessionGeneration = 0
    private var inputMode: InputMode = .overlay
    private var mouseTap: LaserPointerMouseEventTap?
    private var mouseRouter = LaserPointerMouseRouter()
    private var coordinates = CoordinateTransformer(primaryDisplayHeight: 0)
    /// Whether the overlay currently shows the invisible cursor (left button down).
    private var isSystemCursorHidden = false
    /// Set when a plain scroll arrives during an owned left press in
    /// event-tap mode: the panels stop accepting mouse input (and show the
    /// arrow again) for the rest of that press so the scroll reaches the
    /// window underneath.
    private var pressYieldedToScroll = false
    /// Shared GPU renderer for every display; `nil` selects the
    /// CoreGraphics fallback (no Metal device).
    private var metalRenderer: LaserPointerMetalRenderer?
    /// Whether the last scheduled frame showed anything; lets plain pointer
    /// movement skip rendering entirely while nothing is visible.
    private var hadVisibleContent = false
    private weak var previousKeyWindow: NSWindow?
    private var didLogDroppedScroll = false
    private var statistics = SessionStatistics()

    init(settingsStore: SettingsStore) {
        self.settingsStore = settingsStore
    }

    func start() {
        guard panels.isEmpty else {
            AppLog.laserPointer.notice("Ignored laser pointer start while a session is already active")
            return
        }
        do {
            let screens = NSScreen.screens
            guard !screens.isEmpty else { throw ScreenshotAppError.noDisplayAvailable }
            sessionGeneration += 1
            let settings = settingsStore.settings.laserPointer
            var engine = LaserPointerEngine(settings: settings)
            let now = CACurrentMediaTime()
            engine.setShiftHeld(NSEvent.modifierFlags.contains(.shift), at: now)
            engine.pointerMoved(to: NSEvent.mouseLocation, at: now)
            self.engine = engine
            statistics = SessionStatistics(startTime: now)
            metalRenderer = try Self.makeMetalRenderer()
            coordinates = CoordinateTransformer(primaryDisplayHeight: CGDisplayBounds(CGMainDisplayID()).height)
            previousKeyWindow = NSApplication.shared.isActive ? NSApplication.shared.keyWindow : nil
            mouseRouter.reset()
            let tap = LaserPointerMouseEventTap()
            tap.onEvent = { [weak self] type, event in
                self?.handleTappedEvent(type: type, event: event) ?? false
            }
            tap.onDisabled = { [weak self] type in
                self?.mouseTapWasDisabled(type)
            }
            if tap.start() {
                mouseTap = tap
                inputMode = .eventTap
            } else {
                inputMode = .overlay
            }
            try present(on: screens)
            installKeyboardMonitor()
            installDisplayConfigurationObserver(sessionGeneration: sessionGeneration)
            installMenuTrackingObservers()
            AppLog.laserPointer.notice(
                "Laser pointer presented: displays=\(self.panels.count, privacy: .public), color=\(settings.defaultColor.rawValue, privacy: .public), thickness=\(settings.thickness.rawValue, privacy: .public), trail=\(settings.trailDuration.rawValue, privacy: .public), ripple=\(settings.showsClickRipple, privacy: .public), input=\(self.inputMode.rawValue, privacy: .public), renderer=\(self.rendererName, privacy: .public), accessibilityTrusted=\(AXIsProcessTrusted(), privacy: .public)"
            )
            if inputMode == .overlay {
                AppLog.laserPointer.notice(
                    "Laser pointer native scroll passthrough is unavailable because the mouse event tap could not be created (Accessibility access is not granted); plain scrolling is consumed while Option-scroll still adjusts thickness"
                )
            }
            hadVisibleContent = true
            requestRender()
        } catch {
            fail(error)
        }
    }

    func stop(reason: String) {
        cleanup(reason: reason)
    }

    // MARK: Pointer input

    fileprivate func pointerMoved(to point: CGPoint, modifierFlags: NSEvent.ModifierFlags) {
        mutateEngine { engine, now in
            engine.setShiftHeld(modifierFlags.contains(.shift), at: now)
            engine.pointerMoved(to: point, at: now)
        }
    }

    fileprivate func pointerPressed(at point: CGPoint, modifierFlags: NSEvent.ModifierFlags) {
        pressYieldedToScroll = false
        mutateEngine { engine, now in
            engine.setShiftHeld(modifierFlags.contains(.shift), at: now)
            engine.pointerPressed(at: point, at: now)
        }
        syncSystemCursor()
    }

    fileprivate func pointerDragged(to point: CGPoint, modifierFlags: NSEvent.ModifierFlags) {
        mutateEngine { engine, now in
            engine.setShiftHeld(modifierFlags.contains(.shift), at: now)
            engine.pointerDragged(to: point, at: now)
        }
    }

    fileprivate func pointerReleased(at point: CGPoint, modifierFlags: NSEvent.ModifierFlags) {
        var outcome: LaserPointerEngine.ReleaseOutcome?
        mutateEngine { engine, now in
            engine.setShiftHeld(modifierFlags.contains(.shift), at: now)
            outcome = engine.pointerReleased(at: point, at: now)
        }
        pressYieldedToScroll = false
        syncSystemCursor()
        switch outcome {
        case .stroke: statistics.strokeCount += 1
        case .click(let producedRipple):
            statistics.clickCount += 1
            if producedRipple { statistics.rippleCount += 1 }
        case nil: break
        }
    }

    fileprivate func rightMouseDown() {
        cleanup(reason: "right-click")
    }

    /// Scroll events reach the overlay view only when the panels accept mouse
    /// input: always in overlay mode, and during a press in event-tap mode.
    fileprivate func overlayScrollWheel(_ event: NSEvent) {
        guard engine != nil else { return }
        if event.modifierFlags.contains(.option) {
            adjustWidth(scrollDelta: event.scrollingDeltaY, hasPreciseDeltas: event.hasPreciseScrollingDeltas)
            return
        }
        statistics.droppedScrollCount += 1
        if !didLogDroppedScroll {
            didLogDroppedScroll = true
            AppLog.laserPointer.notice(
                "Dropped laser pointer scroll: the overlay owns mouse input (input=\(self.inputMode.rawValue, privacy: .public))"
            )
        }
    }

    private func adjustWidth(scrollDelta: CGFloat, hasPreciseDeltas: Bool) {
        var adjustment: LaserPointerEngine.WidthAdjustment?
        mutateEngine { engine, now in
            adjustment = engine.adjustWidth(scrollDelta: scrollDelta, hasPreciseDeltas: hasPreciseDeltas, at: now)
        }
        if let adjustment { recordWidthAdjustment(adjustment, source: "option-scroll") }
    }

    /// The system cursor is replaced by the glowing dot only while the left
    /// button is down; otherwise the normal arrow stays visible.
    fileprivate var hidesSystemCursor: Bool {
        engine?.isPressed == true && !pressYieldedToScroll
    }

    fileprivate var currentCursor: NSCursor {
        hidesSystemCursor ? LaserPointerOverlayView.invisibleCursor : .arrow
    }

    private func syncSystemCursor() {
        let hidden = hidesSystemCursor
        guard hidden != isSystemCursorHidden else { return }
        isSystemCursorHidden = hidden
        // In event-tap mode the panels accept mouse input only during a press:
        // Window Server honors a cursor only from the app whose window is
        // under the pointer. The tap consumes every event of that press, so
        // nothing reaches the panel; releasing hands the pointer back at once.
        updatePanelInput()
        currentCursor.set()
        for view in views {
            view.window?.invalidateCursorRects(for: view)
        }
    }

    private func updatePanelInput() {
        let acceptsMouse = inputMode == .overlay || isSystemCursorHidden
        for panel in panels {
            panel.ignoresMouseEvents = !acceptsMouse
            panel.backgroundColor = acceptsMouse
                ? NSColor(srgbRed: 0, green: 0, blue: 0, alpha: LaserPointerOverlayPresentation.backgroundAlpha)
                : .clear
        }
    }

    /// One vsync of `view`'s display: advance time and render that display.
    /// Input only mutates the engine and schedules frames, so a 1000 Hz
    /// pointer renders at most once per refresh.
    fileprivate func displayLinkFired(for view: LaserPointerOverlayView) {
        guard var engine else {
            view.pauseRendering()
            return
        }
        let now = CACurrentMediaTime()
        engine.advance(to: now)
        self.engine = engine
        hadVisibleContent = engine.hasVisibleContent
        let presented: Bool
        do {
            presented = try view.render(LaserPointerScene(engine: engine, at: now))
        } catch {
            fail(error)
            return
        }
        // Static content (Shift-held strokes, the hold ring) and an empty
        // overlay need no further frames; a skipped frame is retried.
        if presented, !engine.needsAnimation { view.pauseRendering() }
    }

    private var rendererName: String { metalRenderer == nil ? "core-graphics" : "metal" }

    /// Identifies the session a submitted frame belongs to.
    fileprivate var renderGeneration: Int { sessionGeneration }

    /// A submitted frame failed on the GPU. Ends the session that rendered
    /// it; a late failure from an already-ended session is only logged.
    fileprivate func gpuFrameFailed(detail: String, generation: Int?) {
        AppLog.laserPointer.error("Laser pointer frame failed on the GPU: \(detail, privacy: .public)")
        guard let generation, generation == sessionGeneration, isSessionActive else { return }
        fail(LaserPointerMetalRendererError.gpuFrameFailed(detail))
    }

    /// The GPU renderer, or `nil` when the machine has no Metal device. A
    /// device whose pipelines cannot be built is a fault, not a fallback.
    private static func makeMetalRenderer() throws -> LaserPointerMetalRenderer? {
        guard let device = MTLCreateSystemDefaultDevice() else {
            AppLog.laserPointer.notice("Laser pointer has no Metal device; using the CoreGraphics renderer")
            return nil
        }
        return try LaserPointerMetalRenderer(device: device)
    }

    // MARK: Event tap

    /// Returns true when the tapped event is consumed.
    private func handleTappedEvent(type: CGEventType, event: CGEvent) -> Bool {
        guard engine != nil, inputMode == .eventTap else { return false }
        let routed: LaserPointerMouseRouter.Event
        switch type {
        case .mouseMoved: routed = .moved
        case .leftMouseDown: routed = .down(.left)
        case .leftMouseDragged: routed = .dragged(.left)
        case .leftMouseUp: routed = .up(.left)
        case .rightMouseDown: routed = .down(.right)
        case .rightMouseDragged: routed = .dragged(.right)
        case .rightMouseUp: routed = .up(.right)
        case .otherMouseDown: routed = .down(.other)
        case .otherMouseDragged: routed = .dragged(.other)
        case .otherMouseUp: routed = .up(.other)
        case .scrollWheel: routed = .scroll(optionHeld: event.flags.contains(.maskAlternate))
        default: return false
        }
        let point = coordinates.appKitPoint(fromQuartzPoint: event.location)
        let flags = NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue))
        let passesSystemInput = NSApplication.shared.modalWindow != nil || openMenuCount > 0
        var resolvedSurface: LaserPointerPressSurface?
        let decision = mouseRouter.route(routed, passesSystemInput: passesSystemInput) {
            let surface = pressSurface(at: point)
            resolvedSurface = surface
            return surface
        }
        if resolvedSurface == .systemMenu { statistics.systemMenuPressCount += 1 }
        switch decision.action {
        case .none:
            break
        case .trackPointer:
            pointerMoved(to: point, modifierFlags: flags)
        case .beginPress:
            ensureKeyPanel(near: point)
            pointerPressed(at: point, modifierFlags: flags)
        case .dragPress:
            pointerDragged(to: point, modifierFlags: flags)
        case .endPress:
            pointerReleased(at: point, modifierFlags: flags)
        case .cancelPress:
            cancelMissedPress(reason: "pointer-moved")
            pointerMoved(to: point, modifierFlags: flags)
        case .yieldToScroll:
            yieldPressToScroll()
        case .endSession:
            cleanup(reason: "right-click")
        case .adjustWidth:
            if let scroll = NSEvent(cgEvent: event) {
                adjustWidth(scrollDelta: scroll.scrollingDeltaY, hasPreciseDeltas: scroll.hasPreciseScrollingDeltas)
            } else {
                AppLog.laserPointer.error("Ignored laser pointer Option-scroll: the scroll event could not be read")
            }
        }
        return decision.consumesEvent
    }

    /// A plain scroll during an owned left press: stop accepting mouse input
    /// for the rest of the press. Window Server may still have routed this
    /// first event to the overlay; every following one reaches the window
    /// underneath natively.
    private func yieldPressToScroll() {
        guard engine?.isPressed == true, !pressYieldedToScroll else { return }
        pressYieldedToScroll = true
        statistics.pressScrollYieldCount += 1
        syncSystemCursor()
    }

    /// Ends a left press whose release was never observed, without a ripple
    /// or a connecting line, and hands the pointer back to the apps.
    private func cancelMissedPress(reason: String) {
        guard engine?.isPressed == true else { return }
        statistics.missedReleaseCount += 1
        AppLog.laserPointer.notice("Cancelled a laser pointer press whose release was missed: reason=\(reason, privacy: .public)")
        mutateEngine { engine, now in engine.cancelPress(at: now) }
        pressYieldedToScroll = false
        syncSystemCursor()
    }

    /// After the tap was disabled its events were lost; reconcile with the
    /// physical left button.
    private func reconcileLeftButtonAfterTapGap(reason: String) {
        guard !CGEventSource.buttonState(.combinedSessionState, button: .left) else { return }
        mouseRouter.abandonLeftPress()
        cancelMissedPress(reason: reason)
    }

    /// Asks Window Server which window a click at `point` hits (the overlay
    /// ignores mouse events, so it is skipped) and reads only that window's
    /// level. Titles are never read.
    private func pressSurface(at point: CGPoint) -> LaserPointerPressSurface {
        let hit = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        guard let hitWindowID = CGWindowID(exactly: hit), hitWindowID != kCGNullWindowID else {
            return LaserPointerPressSurfaceClassifier.surface(hitWindowID: kCGNullWindowID, description: [])
        }
        var windowIDs: [UnsafeRawPointer?] = [UnsafeRawPointer(bitPattern: UInt(hitWindowID))]
        let array = windowIDs.withUnsafeMutableBufferPointer { buffer in
            CFArrayCreate(kCFAllocatorDefault, buffer.baseAddress, 1, nil)
        }
        let description = array.flatMap { CGWindowListCreateDescriptionFromArray($0) as? [[String: Any]] }
        return LaserPointerPressSurfaceClassifier.surface(hitWindowID: hitWindowID, description: description)
    }

    /// Keyboard commands need a key overlay panel; a status-item menu or
    /// another app may have taken key status since the session started.
    private func ensureKeyPanel(near point: CGPoint) {
        guard !panels.contains(where: \.isKeyWindow) else { return }
        let panel = panels.first { $0.frame.contains(point) } ?? panels.first
        panel?.makeKey()
    }

    private func mouseTapWasDisabled(_ type: CGEventType) {
        guard let mouseTap, inputMode == .eventTap else { return }
        statistics.tapReenableCount += 1
        let label = type == .tapDisabledByTimeout ? "timeout" : "user-input"
        if mouseTap.reenable() {
            AppLog.laserPointer.notice("Re-enabled laser pointer mouse event tap: reason=\(label, privacy: .public)")
            reconcileLeftButtonAfterTapGap(reason: "tap-reenabled")
        } else {
            AppLog.laserPointer.error(
                "Laser pointer mouse event tap could not be re-enabled: reason=\(label, privacy: .public); falling back to overlay input"
            )
            switchToOverlayInput()
        }
    }

    /// The overlay intercepts every click again so nothing reaches the app
    /// underneath once the tap stops working.
    private func switchToOverlayInput() {
        mouseTap?.stop()
        mouseTap = nil
        mouseRouter.reset()
        inputMode = .overlay
        reconcileLeftButtonAfterTapGap(reason: "overlay-fallback")
        updatePanelInput()
        for view in views {
            view.window?.invalidateCursorRects(for: view)
        }
    }

    // MARK: Keyboard

    private func installKeyboardMonitor() {
        precondition(keyboardMonitor == nil, "The laser pointer may install only one keyboard monitor.")
        guard let monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .flagsChanged],
            handler: { [weak self] event in
                guard let self, self.ownsKeyboardEvent(event) else { return event }
                return self.handleKeyboardEvent(event) ? nil : event
            }
        ) else {
            preconditionFailure("The laser pointer could not install its keyboard monitor.")
        }
        keyboardMonitor = monitor
    }

    private func ownsKeyboardEvent(_ event: NSEvent) -> Bool {
        // An application-modal dialog owns the keyboard while it is open.
        guard NSApplication.shared.modalWindow == nil else { return false }
        guard let window = event.window ?? NSApplication.shared.keyWindow else { return false }
        return panels.contains { $0 === window }
    }

    /// Returns true when the event was consumed.
    private func handleKeyboardEvent(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.type == .flagsChanged {
            mutateEngine { engine, now in engine.setShiftHeld(flags.contains(.shift), at: now) }
            return false
        }
        let hasCommandControlOrOption = !flags.isDisjoint(with: [.command, .control, .option])
        guard let command = LaserPointerKeyCommand(
            keyCode: event.keyCode,
            hasCommandControlOrOption: hasCommandControlOrOption
        ) else {
            // Modified combinations stay available to menus (for example ⌘Q).
            // Every other key is consumed silently so it neither beeps nor
            // reaches an input method.
            return !hasCommandControlOrOption
        }
        switch command {
        case .exit:
            cleanup(reason: "escape")
        case .clear:
            statistics.clearCount += 1
            mutateEngine { engine, _ in engine.clear() }
        case .selectColor(let color):
            statistics.colorChangeCount += 1
            mutateEngine { engine, now in engine.selectColor(color, at: now) }
        case .thinner, .thicker:
            var adjustment: LaserPointerEngine.WidthAdjustment?
            mutateEngine { engine, now in
                adjustment = engine.adjustWidth(steps: command == .thicker ? 1 : -1, at: now)
            }
            if let adjustment { recordWidthAdjustment(adjustment, source: "bracket-key") }
        }
        return true
    }

    private func recordWidthAdjustment(_ adjustment: LaserPointerEngine.WidthAdjustment, source: String) {
        switch adjustment {
        case .changed:
            statistics.widthChangeCount += 1
        case .atLimit(let width):
            AppLog.laserPointer.debug(
                "Laser pointer width reached its limit: source=\(source, privacy: .public), width=\(width, privacy: .public)"
            )
        }
    }

    // MARK: Presentation

    private func present(on screens: [NSScreen]) throws {
        var keyPanel: PixelToolOverlayPanel?
        let pointer = NSEvent.mouseLocation
        for screen in screens {
            let view = LaserPointerOverlayView(coordinator: self, renderer: metalRenderer)
            let panel = PixelToolOverlayPanel(screen: screen, contentView: view)
            // Stay below the menu bar so Ushot's status item can always end
            // the session or quit, while still covering apps, pins and the Dock.
            panel.level = NSWindow.Level(rawValue: Int(LaserPointerOverlayPresentation.windowLevel))
            panel.initialFirstResponder = view
            panels.append(panel)
            views.append(view)
            if screen.frame.contains(pointer) { keyPanel = panel }
        }
        // Event-tap mode: the panels ignore mouse events so Window Server
        // delivers native scrolling to the window underneath. Overlay mode:
        // nothing is drawn while the button is up and Window Server passes
        // clicks through zero-alpha pixels, so an imperceptible background
        // keeps every pixel hit-testable.
        updatePanelInput()
        for (panel, view) in zip(panels, views) {
            panel.orderFrontRegardless()
            view.startDisplayLink()
            view.updateDrawableSize()
        }
        guard let panel = keyPanel ?? panels.first else { throw ScreenshotAppError.noDisplayAvailable }
        // Plain movement keeps the normal arrow (never a global, possibly
        // unbalanced hide).
        NSCursor.arrow.set()
        panel.makeKeyAndOrderFront(nil)
        let acceptedFirstResponder = panel.makeFirstResponder(panel.contentView)
        if acceptedFirstResponder, panel.isKeyWindow {
            AppLog.laserPointer.notice(
                "Laser pointer keyboard input ready: appActive=\(NSApplication.shared.isActive, privacy: .public)"
            )
        } else {
            // Pointer input, right-click and the global shortcut still end the
            // session; keep it usable but make the missing keyboard visible.
            AppLog.laserPointer.error(
                "Laser pointer keyboard input is unavailable: keyWindow=\(panel.isKeyWindow, privacy: .public), firstResponder=\(acceptedFirstResponder, privacy: .public)"
            )
        }
    }

    private func installDisplayConfigurationObserver(sessionGeneration generation: Int) {
        precondition(displayConfigurationObserver == nil)
        displayConfigurationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.sessionGeneration == generation, self.isSessionActive else { return }
                // Overlay frames are per display; never leave a stale panel behind.
                self.cleanup(reason: "display-configuration-changed")
            }
        }
    }

    /// While one of Ushot's own menus (the status-item menu) is open, presses
    /// stay native so a click outside it dismisses the menu.
    private func installMenuTrackingObservers() {
        precondition(menuTrackingObservers.isEmpty)
        openMenuCount = 0
        let center = NotificationCenter.default
        menuTrackingObservers = [
            center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.isSessionActive else { return }
                    self.openMenuCount += 1
                }
            },
            center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.isSessionActive else { return }
                    self.openMenuCount = max(0, self.openMenuCount - 1)
                }
            }
        ]
    }

    private func mutateEngine(_ mutation: (inout LaserPointerEngine, CFTimeInterval) -> Void) {
        guard var engine else { return }
        mutation(&engine, CACurrentMediaTime())
        self.engine = engine
        requestRender()
    }

    /// Schedules one frame on every display. Plain movement with nothing
    /// visible before or after never wakes the display links.
    private func requestRender() {
        guard let engine else { return }
        let visible = engine.hasVisibleContent
        guard visible || hadVisibleContent else { return }
        hadVisibleContent = visible
        views.forEach { $0.setNeedsRender() }
    }

    private func fail(_ error: Error) {
        AppLog.laserPointer.error("Laser pointer failed: \(error.localizedDescription, privacy: .public)")
        cleanup(reason: "failure")
        onError?(error)
    }

    private func cleanup(reason: String) {
        let wasActive = !panels.isEmpty || engine != nil
        if wasActive {
            let duration = max(0, CACurrentMediaTime() - statistics.startTime)
            AppLog.laserPointer.notice(
                "Laser pointer closing: reason=\(reason, privacy: .public), input=\(self.inputMode.rawValue, privacy: .public), durationSeconds=\(duration, privacy: .public), strokes=\(self.statistics.strokeCount, privacy: .public), clicks=\(self.statistics.clickCount, privacy: .public), ripples=\(self.statistics.rippleCount, privacy: .public), clears=\(self.statistics.clearCount, privacy: .public), colorChanges=\(self.statistics.colorChangeCount, privacy: .public), widthChanges=\(self.statistics.widthChangeCount, privacy: .public), systemMenuPresses=\(self.statistics.systemMenuPressCount, privacy: .public), tapReenables=\(self.statistics.tapReenableCount, privacy: .public), missedReleases=\(self.statistics.missedReleaseCount, privacy: .public), pressScrollYields=\(self.statistics.pressScrollYieldCount, privacy: .public), droppedScrolls=\(self.statistics.droppedScrollCount, privacy: .public)"
            )
        }
        sessionGeneration += 1
        // Stop the tap first: no event may reach a half-torn-down session.
        mouseTap?.stop()
        mouseTap = nil
        mouseRouter.reset()
        inputMode = .overlay
        if let keyboardMonitor {
            NSEvent.removeMonitor(keyboardMonitor)
            self.keyboardMonitor = nil
        }
        if let displayConfigurationObserver {
            NotificationCenter.default.removeObserver(displayConfigurationObserver)
            self.displayConfigurationObserver = nil
        }
        menuTrackingObservers.forEach { NotificationCenter.default.removeObserver($0) }
        menuTrackingObservers.removeAll()
        openMenuCount = 0
        views.forEach { $0.stopDisplayLink() }
        views.forEach { $0.releaseRenderingResources() }
        panels.forEach {
            $0.orderOut(nil)
            $0.close()
        }
        panels.removeAll()
        views.removeAll()
        engine = nil
        metalRenderer = nil
        hadVisibleContent = false
        didLogDroppedScroll = false
        pressYieldedToScroll = false
        statistics = SessionStatistics()
        if isSystemCursorHidden {
            // Ending mid-press must never leave the invisible cursor behind.
            NSCursor.arrow.set()
            isSystemCursorHidden = false
        }
        if wasActive, let previousKeyWindow, previousKeyWindow.isVisible {
            previousKeyWindow.makeKeyAndOrderFront(nil)
        }
        previousKeyWindow = nil
    }
}

private struct SessionStatistics {
    var startTime: CFTimeInterval = 0
    var strokeCount = 0
    var clickCount = 0
    var rippleCount = 0
    var clearCount = 0
    var colorChangeCount = 0
    var widthChangeCount = 0
    var systemMenuPressCount = 0
    var tapReenableCount = 0
    var droppedScrollCount = 0
    var pressScrollYieldCount = 0
    var missedReleaseCount = 0

    init(startTime: CFTimeInterval = 0) {
        self.startTime = startTime
    }
}

// MARK: - Mouse event tap

/// A session-level, mouse-only, active event tap on the main run loop.
///
/// Its mask never includes key or modifier events. Creating it requires
/// Accessibility access; `start()` reports failure instead of prompting.
@MainActor
private final class LaserPointerMouseEventTap {
    /// Returns true to consume the event.
    var onEvent: ((CGEventType, CGEvent) -> Bool)?
    var onDisabled: ((CGEventType) -> Void)?

    private var port: CFMachPort?
    private var source: CFRunLoopSource?

    private static let eventMask: CGEventMask = {
        let types: [CGEventType] = [
            .mouseMoved,
            .leftMouseDown, .leftMouseDragged, .leftMouseUp,
            .rightMouseDown, .rightMouseDragged, .rightMouseUp,
            .otherMouseDown, .otherMouseDragged, .otherMouseUp,
            .scrollWheel
        ]
        return types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
    }()

    func start() -> Bool {
        precondition(port == nil, "The laser pointer mouse event tap is already running.")
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: Self.eventMask,
            callback: laserPointerMouseTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return false
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            CFMachPortInvalidate(port)
            return false
        }
        // Common modes keep the tap serviced during menu and drag tracking.
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        self.port = port
        self.source = source
        return true
    }

    func reenable() -> Bool {
        guard let port else { return false }
        CGEvent.tapEnable(tap: port, enable: true)
        return CGEvent.tapIsEnabled(tap: port)
    }

    func stop() {
        if let port {
            CGEvent.tapEnable(tap: port, enable: false)
        }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let port {
            CFMachPortInvalidate(port)
        }
        port = nil
        source = nil
        onEvent = nil
        onDisabled = nil
    }

    /// Returns true when the event is consumed.
    fileprivate func handle(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            onDisabled?(type)
            return false
        }
        guard port != nil else { return false }
        return onEvent?(type, event) ?? false
    }
}

/// Runs on the main run loop, where the tap's source is installed.
private func laserPointerMouseTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    // A strong local reference keeps the tap alive even if the handler ends
    // the session (and stops the tap) from inside this callback.
    let tap = Unmanaged<LaserPointerMouseEventTap>.fromOpaque(userInfo).takeUnretainedValue()
    let consumed = MainActor.assumeIsolated { tap.handle(type: type, event: event) }
    return consumed ? nil : Unmanaged.passUnretained(event)
}

// MARK: - Overlay view

@MainActor
private final class LaserPointerOverlayView: NSView {
    static let invisibleCursor: NSCursor = {
        let image = NSImage(size: NSSize(width: 1, height: 1), flipped: false) { _ in
            NSColor.clear.setFill()
            return true
        }
        return NSCursor(image: image, hotSpot: .zero)
    }()

    private weak var coordinator: LaserPointerCoordinator?
    private var trackingAreaReference: NSTrackingArea?
    private var displayLinkReference: CADisplayLink?
    /// Shared GPU renderer; `nil` draws with the CoreGraphics fallback.
    private let renderer: LaserPointerMetalRenderer?
    private let surface = LaserPointerMetalSurface()
    /// Whether the last presented Metal frame contained anything.
    private var lastFrameHadContent = false
    private var didLogDrawableTimeout = false
    /// CoreGraphics fallback: the scene to draw and the last dirty bounds.
    private var fallbackScene: LaserPointerScene?
    private var fallbackBounds: CGRect?

    init(coordinator: LaserPointerCoordinator, renderer: LaserPointerMetalRenderer?) {
        self.coordinator = coordinator
        self.renderer = renderer
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = renderer == nil ? .onSetNeedsDisplay : .never
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(NSLocalizedString("Laser pointer", comment: "Laser pointer overlay"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func makeBackingLayer() -> CALayer {
        guard let renderer else { return super.makeBackingLayer() }
        let layer = CAMetalLayer()
        layer.device = renderer.device
        layer.pixelFormat = renderer.pixelFormat
        layer.framebufferOnly = true
        layer.isOpaque = false
        layer.backgroundColor = CGColor.clear
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.presentsWithTransaction = false
        layer.displaySyncEnabled = true
        layer.allowsNextDrawableTimeout = true
        return layer
    }

    private var metalLayer: CAMetalLayer? { layer as? CAMetalLayer }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateDrawableSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
    }

    func updateDrawableSize() {
        guard let metalLayer, let window else { return }
        let scale = window.backingScaleFactor
        metalLayer.contentsScale = scale
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        if metalLayer.drawableSize != size { metalLayer.drawableSize = size }
    }

    /// Wakes this display's link for at least one frame.
    func setNeedsRender() {
        displayLinkReference?.isPaused = false
    }

    func pauseRendering() {
        displayLinkReference?.isPaused = true
    }

    /// Renders `scene` for this display. Returns false when the frame was
    /// skipped and must be retried on the next refresh.
    func render(_ scene: LaserPointerScene) throws -> Bool {
        guard let window else { return true }
        let frame = window.frame
        let bounds = scene.bounds.map { $0.intersection(frame) }.flatMap { $0.isNull || $0.isEmpty ? nil : $0 }
        guard let renderer else {
            // CoreGraphics fallback: redraw the union of old and new content.
            fallbackScene = scene
            let dirty: CGRect?
            switch (fallbackBounds, bounds) {
            case let (previous?, current?): dirty = previous.union(current)
            case let (previous?, nil): dirty = previous
            case let (nil, current?): dirty = current
            case (nil, nil): dirty = nil
            }
            fallbackBounds = bounds
            if let dirty { setNeedsDisplay(dirty.offsetBy(dx: -frame.minX, dy: -frame.minY).integral) }
            return true
        }
        let hasContent = bounds != nil
        // An already-clear display stays untouched: no drawable, no GPU work.
        guard hasContent || lastFrameHadContent else { return true }
        guard let metalLayer else { return true }
        updateDrawableSize()
        guard let drawable = metalLayer.nextDrawable() else {
            if !didLogDrawableTimeout {
                didLogDrawableTimeout = true
                AppLog.laserPointer.notice("Laser pointer skipped a frame: no Metal drawable was available")
            }
            return false
        }
        let commandBuffer = try renderer.makeCommandBuffer()
        try renderer.encode(
            scene,
            viewport: frame,
            scale: window.backingScaleFactor,
            target: drawable.texture,
            surface: surface,
            commandBuffer: commandBuffer
        )
        // A frame that fails on the GPU may leave stale content on screen
        // (for example a failed clear after Delete), and the paused display
        // link would never repaint it: end the session instead.
        let generation = coordinator?.renderGeneration
        commandBuffer.addCompletedHandler { [weak coordinator] buffer in
            guard buffer.status == .error else { return }
            let detail = buffer.error?.localizedDescription ?? "unknown"
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    coordinator?.gpuFrameFailed(detail: detail, generation: generation)
                }
            }
        }
        commandBuffer.present(drawable)
        commandBuffer.commit()
        lastFrameHadContent = hasContent
        return true
    }

    func releaseRenderingResources() {
        surface.releaseResources()
        fallbackScene = nil
        fallbackBounds = nil
        lastFrameHadContent = false
    }

    func startDisplayLink() {
        guard displayLinkReference == nil else { return }
        let link = displayLink(target: self, selector: #selector(displayLinkStep(_:)))
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        displayLinkReference = link
    }

    func setDisplayLinkPaused(_ paused: Bool) {
        displayLinkReference?.isPaused = paused
    }

    func stopDisplayLink() {
        displayLinkReference?.invalidate()
        displayLinkReference = nil
    }

    @objc private func displayLinkStep(_ link: CADisplayLink) {
        guard let coordinator else {
            link.isPaused = true
            return
        }
        coordinator.displayLinkFired(for: self)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaReference { removeTrackingArea(trackingAreaReference) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseMoved, .cursorUpdate, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaReference = area
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: coordinator?.currentCursor ?? .arrow)
    }

    override func cursorUpdate(with event: NSEvent) {
        (coordinator?.currentCursor ?? .arrow).set()
    }

    override func mouseMoved(with event: NSEvent) {
        coordinator?.pointerMoved(to: globalPoint(for: event), modifierFlags: event.modifierFlags)
    }

    override func mouseDown(with event: NSEvent) {
        if window?.isKeyWindow == false { window?.makeKey() }
        coordinator?.pointerPressed(at: globalPoint(for: event), modifierFlags: event.modifierFlags)
    }

    override func mouseDragged(with event: NSEvent) {
        coordinator?.pointerDragged(to: globalPoint(for: event), modifierFlags: event.modifierFlags)
    }

    override func mouseUp(with event: NSEvent) {
        coordinator?.pointerReleased(at: globalPoint(for: event), modifierFlags: event.modifierFlags)
    }

    override func rightMouseDown(with event: NSEvent) { coordinator?.rightMouseDown() }
    override func rightMouseUp(with event: NSEvent) {}
    override func rightMouseDragged(with event: NSEvent) {}
    override func otherMouseDown(with event: NSEvent) {}
    override func otherMouseUp(with event: NSEvent) {}
    override func otherMouseDragged(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {
        coordinator?.overlayScrollWheel(event)
    }
    // The coordinator's keyboard monitor owns key input; never beep here.
    override func keyDown(with event: NSEvent) {}
    override func flagsChanged(with event: NSEvent) {}

    /// CoreGraphics fallback only; the Metal path never draws here.
    override func draw(_ dirtyRect: NSRect) {
        guard
            renderer == nil,
            let window,
            let scene = fallbackScene,
            let context = NSGraphicsContext.current?.cgContext
        else { return }
        let frame = window.frame
        context.saveGState()
        context.translateBy(x: -frame.minX, y: -frame.minY)
        LaserPointerCoreGraphicsRenderer.draw(scene, in: context, clip: dirtyRect.offsetBy(dx: frame.minX, dy: frame.minY))
        context.restoreGState()
    }

    private func globalPoint(for event: NSEvent) -> CGPoint {
        guard let window else { return .zero }
        return CGPoint(
            x: window.frame.minX + event.locationInWindow.x,
            y: window.frame.minY + event.locationInWindow.y
        )
    }
}
