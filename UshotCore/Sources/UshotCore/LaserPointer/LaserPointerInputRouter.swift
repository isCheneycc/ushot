import CoreGraphics
import Foundation

/// Where a mouse-down lands once the laser-pointer overlay is ignored.
public enum LaserPointerPressSurface: Equatable, Sendable {
    /// The menu bar, status items (including Ushot's own), open menus and
    /// anything else at or above the main-menu window level. Presses there
    /// stay native so the session can always be ended from the menu bar.
    case systemMenu
    /// Application windows, pinned images, the Dock, the desktop and any
    /// surface whose level cannot be read. The laser pointer owns presses here.
    case content
}

/// Classifies the window Window Server's own click hit test
/// (`NSWindow.windowNumber(at:belowWindowWithWindowNumber:)`) reports under a
/// mouse-down. The overlay panels ignore mouse events, so they are never hit.
public enum LaserPointerPressSurfaceClassifier {
    /// - Parameters:
    ///   - hitWindowID: the hit-test result; 0 when nothing was hit.
    ///   - description: `CGWindowListCreateDescriptionFromArray` output for
    ///     that window; nil when the query failed.
    public static func surface(
        hitWindowID: CGWindowID,
        description: [[String: Any]]?,
        mainMenuWindowLevel: Int = Int(CGWindowLevelForKey(.mainMenuWindow))
    ) -> LaserPointerPressSurface {
        // Desktop planes and an empty hit belong to the presentation.
        guard hitWindowID != kCGNullWindowID,
              let description,
              description.count == 1,
              let record = WindowServerRecord.records(fromWindowList: description)?.records.first,
              record.windowID == hitWindowID,
              let layer = record.layer
        else {
            // An unreadable or vanished window can never be proven to be a
            // menu; drawing over it never presses the app underneath.
            return .content
        }
        return layer >= mainMenuWindowLevel ? .systemMenu : .content
    }
}

/// Decides, for each mouse event a session-level event tap observes, whether
/// the laser pointer consumes it and what it means for the session.
///
/// The overlay panels ignore mouse events, so Window Server delivers every
/// event the tap passes—including the complete native scroll, trackpad
/// gesture and momentum stream—to the real window under the pointer. Plain
/// movement and plain scrolling always pass. Option-scroll adjusts the
/// thickness. A press is owned by the laser pointer unless an application
/// modal window or Ushot's own menu is open, or it lands on the menu bar,
/// a status item or an open menu; the owning decision is made once at
/// mouse-down and the same button's drags and release follow it, so a press
/// that wanders onto the menu bar never leaks its release to it. A plain
/// scroll during an owned left press asks the overlay to yield the pointer,
/// and plain movement during one reveals a missed release. A right
/// click ends the session on release, so no orphan release reaches the app
/// underneath once the tap is gone.
public struct LaserPointerMouseRouter: Sendable {
    public enum Button: Hashable, Sendable {
        case left
        case right
        case other
    }

    public enum Event: Equatable, Sendable {
        case moved
        case down(Button)
        case dragged(Button)
        case up(Button)
        case scroll(optionHeld: Bool)
    }

    public enum Action: Equatable, Sendable {
        case none
        /// Track the pointer location without drawing.
        case trackPointer
        case beginPress
        case dragPress
        case endPress
        /// A left press whose release was never observed: end it without a
        /// click or a connecting line.
        case cancelPress
        /// A plain scroll during an owned left press: the overlay must stop
        /// accepting mouse input so the scroll reaches the window underneath.
        case yieldToScroll
        case endSession
        case adjustWidth
    }

    public struct Decision: Equatable, Sendable {
        /// True when the event must not reach any application.
        public let consumesEvent: Bool
        public let action: Action

        public init(consumesEvent: Bool, action: Action) {
            self.consumesEvent = consumesEvent
            self.action = action
        }

        public static let pass = Decision(consumesEvent: false, action: .none)
    }

    /// Buttons whose current press belongs to the laser pointer.
    public private(set) var ownedButtons: Set<Button> = []

    public init() {}

    /// - Parameters:
    ///   - passesSystemInput: true while an application-modal window or
    ///     Ushot's own menu owns input; presses and Option-scroll then stay native.
    ///   - pressSurface: resolves what a mouse-down hits; evaluated only for
    ///     mouse-downs that are not already passed for `passesSystemInput`.
    public mutating func route(
        _ event: Event,
        passesSystemInput: Bool,
        pressSurface: () -> LaserPointerPressSurface
    ) -> Decision {
        switch event {
        case .moved:
            // Plain movement only happens with every button up, so an owned
            // left press here lost its release (the tap was disabled meanwhile).
            if ownedButtons.remove(.left) != nil {
                return Decision(consumesEvent: false, action: .cancelPress)
            }
            return Decision(consumesEvent: false, action: .trackPointer)
        case .scroll(let optionHeld):
            guard optionHeld, !passesSystemInput else {
                return Decision(consumesEvent: false, action: ownedButtons.contains(.left) ? .yieldToScroll : .none)
            }
            return Decision(consumesEvent: true, action: .adjustWidth)
        case .down(let button):
            // A press whose release was never observed is abandoned here.
            let abandonedLeftPress = button == .left && ownedButtons.contains(.left)
            ownedButtons.remove(button)
            let passed = Decision(consumesEvent: false, action: abandonedLeftPress ? .endPress : .none)
            guard !passesSystemInput, pressSurface() == .content else { return passed }
            ownedButtons.insert(button)
            return Decision(consumesEvent: true, action: button == .left ? .beginPress : .none)
        case .dragged(let button):
            guard ownedButtons.contains(button) else { return .pass }
            return Decision(consumesEvent: true, action: button == .left ? .dragPress : .none)
        case .up(let button):
            guard ownedButtons.remove(button) != nil else { return .pass }
            let action: Action
            switch button {
            case .left: action = .endPress
            case .right: action = .endSession
            case .other: action = .none
            }
            return Decision(consumesEvent: true, action: action)
        }
    }

    public mutating func reset() {
        ownedButtons.removeAll()
    }

    /// Forgets a left press whose release was missed; true when one was owned.
    @discardableResult
    public mutating func abandonLeftPress() -> Bool {
        ownedButtons.remove(.left) != nil
    }
}
