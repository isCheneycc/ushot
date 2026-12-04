import CoreGraphics
import Foundation
import Testing
@testable import UshotCore

struct LaserPointerInputRouterTests {
    private typealias Router = LaserPointerMouseRouter

    private static func route(
        _ router: inout Router,
        _ event: Router.Event,
        modal: Bool = false,
        surface: LaserPointerPressSurface = .content,
        surfaceQueries: inout Int
    ) -> Router.Decision {
        router.route(event, passesSystemInput: modal) {
            surfaceQueries += 1
            return surface
        }
    }

    private static func route(
        _ router: inout Router,
        _ event: Router.Event,
        modal: Bool = false,
        surface: LaserPointerPressSurface = .content
    ) -> Router.Decision {
        var queries = 0
        return route(&router, event, modal: modal, surface: surface, surfaceQueries: &queries)
    }

    // MARK: Movement and scrolling

    @Test func plainMovementPassesAndTracksThePointer() {
        var router = Router()
        var queries = 0
        let decision = Self.route(&router, .moved, surfaceQueries: &queries)
        #expect(decision == Router.Decision(consumesEvent: false, action: .trackPointer))
        #expect(queries == 0)
    }

    @Test func plainScrollingAlwaysPassesUntouched() {
        var router = Router()
        var queries = 0
        #expect(Self.route(&router, .scroll(optionHeld: false), surfaceQueries: &queries) == .pass)
        #expect(Self.route(&router, .scroll(optionHeld: false), modal: true, surfaceQueries: &queries) == .pass)
        #expect(queries == 0)
    }

    @Test func plainScrollDuringAnOwnedLeftPressPassesAndYieldsTheOverlay() {
        var router = Router()
        _ = Self.route(&router, .down(.left))
        // The overlay accepts mouse input during a press to hide the cursor;
        // it must step aside so the scroll reaches the window underneath.
        #expect(Self.route(&router, .scroll(optionHeld: false))
            == Router.Decision(consumesEvent: false, action: .yieldToScroll))
        // The press itself stays owned.
        #expect(Self.route(&router, .dragged(.left)).action == .dragPress)
        #expect(Self.route(&router, .up(.left)).action == .endPress)
        // A right press alone never yields.
        _ = Self.route(&router, .down(.right))
        #expect(Self.route(&router, .scroll(optionHeld: false)) == .pass)
    }

    @Test func movementDuringAnOwnedLeftPressRevealsAMissedRelease() {
        var router = Router()
        _ = Self.route(&router, .down(.left))
        #expect(Self.route(&router, .moved) == Router.Decision(consumesEvent: false, action: .cancelPress))
        #expect(router.ownedButtons.isEmpty)
        #expect(Self.route(&router, .moved).action == .trackPointer)
        #expect(Self.route(&router, .up(.left)) == .pass)
    }

    @Test func abandoningALeftPressReportsWhetherOneWasOwned() {
        var router = Router()
        let abandonedNothing = router.abandonLeftPress()
        #expect(!abandonedNothing)
        _ = Self.route(&router, .down(.left))
        let abandonedPress = router.abandonLeftPress()
        #expect(abandonedPress)
        #expect(Self.route(&router, .up(.left)) == .pass)
    }

    @Test func optionScrollIsConsumedToAdjustThickness() {
        var router = Router()
        let decision = Self.route(&router, .scroll(optionHeld: true))
        #expect(decision == Router.Decision(consumesEvent: true, action: .adjustWidth))
    }

    @Test func optionScrollStaysNativeWhileAModalOrOwnMenuIsOpen() {
        var router = Router()
        #expect(Self.route(&router, .scroll(optionHeld: true), modal: true) == .pass)
    }

    // MARK: Left presses

    @Test func contentPressIsOwnedFromDownThroughUp() {
        var router = Router()
        var queries = 0
        #expect(Self.route(&router, .down(.left), surfaceQueries: &queries)
            == Router.Decision(consumesEvent: true, action: .beginPress))
        #expect(Self.route(&router, .dragged(.left), surfaceQueries: &queries)
            == Router.Decision(consumesEvent: true, action: .dragPress))
        #expect(Self.route(&router, .up(.left), surfaceQueries: &queries)
            == Router.Decision(consumesEvent: true, action: .endPress))
        #expect(router.ownedButtons.isEmpty)
        // Only the mouse-down asks Window Server what is under the pointer.
        #expect(queries == 1)
    }

    @Test func menuBarStatusItemAndMenuPressesStayNative() {
        var router = Router()
        var queries = 0
        #expect(Self.route(&router, .down(.left), surface: .systemMenu, surfaceQueries: &queries) == .pass)
        #expect(Self.route(&router, .dragged(.left), surface: .content, surfaceQueries: &queries) == .pass)
        #expect(Self.route(&router, .up(.left), surface: .content, surfaceQueries: &queries) == .pass)
        #expect(router.ownedButtons.isEmpty)
        #expect(queries == 1)
    }

    @Test func pressThatWandersOntoTheMenuBarNeverLeaksItsRelease() {
        var router = Router()
        _ = Self.route(&router, .down(.left))
        // Drags and the release over the menu bar follow the mouse-down decision.
        #expect(Self.route(&router, .dragged(.left), surface: .systemMenu).consumesEvent)
        #expect(Self.route(&router, .up(.left), surface: .systemMenu)
            == Router.Decision(consumesEvent: true, action: .endPress))
    }

    @Test func menuPressThatWandersOntoContentNeverStartsDrawing() {
        var router = Router()
        _ = Self.route(&router, .down(.left), surface: .systemMenu)
        #expect(Self.route(&router, .dragged(.left)) == .pass)
        #expect(Self.route(&router, .up(.left)) == .pass)
    }

    @Test func modalSessionPassesPressesWithoutHitTesting() {
        var router = Router()
        var queries = 0
        #expect(Self.route(&router, .down(.left), modal: true, surfaceQueries: &queries) == .pass)
        #expect(Self.route(&router, .up(.left), modal: true, surfaceQueries: &queries) == .pass)
        #expect(queries == 0)
    }

    @Test func modalAppearingMidPressStillReturnsTheRelease() {
        var router = Router()
        _ = Self.route(&router, .down(.left))
        #expect(Self.route(&router, .up(.left), modal: true)
            == Router.Decision(consumesEvent: true, action: .endPress))
    }

    @Test func unobservedReleaseIsAbandonedByTheNextPress() {
        var router = Router()
        _ = Self.route(&router, .down(.left))
        // The release was never observed; a new content press starts over.
        #expect(Self.route(&router, .down(.left))
            == Router.Decision(consumesEvent: true, action: .beginPress))
        // A new press on the menu bar ends the abandoned stroke but stays native.
        #expect(Self.route(&router, .down(.left), surface: .systemMenu)
            == Router.Decision(consumesEvent: false, action: .endPress))
        #expect(router.ownedButtons.isEmpty)
    }

    @Test func orphanReleasesAndDragsPass() {
        var router = Router()
        for button in [Router.Button.left, .right, .other] {
            #expect(Self.route(&router, .dragged(button)) == .pass)
            #expect(Self.route(&router, .up(button)) == .pass)
        }
    }

    // MARK: Right and other presses

    @Test func rightClickOnContentEndsTheSessionOnRelease() {
        var router = Router()
        #expect(Self.route(&router, .down(.right)) == Router.Decision(consumesEvent: true, action: .none))
        #expect(Self.route(&router, .dragged(.right)) == Router.Decision(consumesEvent: true, action: .none))
        #expect(Self.route(&router, .up(.right)) == Router.Decision(consumesEvent: true, action: .endSession))
    }

    @Test func rightClickOnTheMenuBarStaysNativeAndKeepsTheSession() {
        var router = Router()
        #expect(Self.route(&router, .down(.right), surface: .systemMenu) == .pass)
        #expect(Self.route(&router, .up(.right)) == .pass)
    }

    @Test func rightClickDuringALeftPressKeepsBothOwned() {
        var router = Router()
        _ = Self.route(&router, .down(.left))
        _ = Self.route(&router, .down(.right))
        #expect(router.ownedButtons == [.left, .right])
        #expect(Self.route(&router, .up(.right)).action == .endSession)
    }

    @Test func otherButtonsOnContentAreSwallowed() {
        var router = Router()
        #expect(Self.route(&router, .down(.other)) == Router.Decision(consumesEvent: true, action: .none))
        #expect(Self.route(&router, .dragged(.other)) == Router.Decision(consumesEvent: true, action: .none))
        #expect(Self.route(&router, .up(.other)) == Router.Decision(consumesEvent: true, action: .none))
    }

    @Test func resetForgetsOwnedPresses() {
        var router = Router()
        _ = Self.route(&router, .down(.left))
        router.reset()
        #expect(Self.route(&router, .up(.left)) == .pass)
    }

    // MARK: Press surface classification

    private static func description(id: Int, layer: Any) -> [[String: Any]] {
        [[
            kCGWindowNumber as String: id,
            kCGWindowOwnerPID as String: 77,
            kCGWindowLayer as String: layer,
            kCGWindowBounds as String: ["X": 0, "Y": 0, "Width": 100, "Height": 24]
        ]]
    }

    @Test func menuBarStatusItemsAndMenusAreSystemMenuSurfaces() {
        let mainMenu = Int(CGWindowLevelForKey(.mainMenuWindow))
        for layer in [mainMenu, Int(CGWindowLevelForKey(.statusWindow)), Int(CGWindowLevelForKey(.popUpMenuWindow))] {
            #expect(LaserPointerPressSurfaceClassifier.surface(
                hitWindowID: 42,
                description: Self.description(id: 42, layer: layer)
            ) == .systemMenu)
        }
    }

    @Test func contentWindowsDockAndOverlayLevelAreContent() {
        let layers = [
            0,
            Int(CGWindowLevelForKey(.floatingWindow)),
            Int(CGWindowLevelForKey(.dockWindow)),
            Int(LaserPointerOverlayPresentation.windowLevel)
        ]
        for layer in layers {
            #expect(LaserPointerPressSurfaceClassifier.surface(
                hitWindowID: 42,
                description: Self.description(id: 42, layer: layer)
            ) == .content)
        }
    }

    @Test func unreadableOrMissingHitsAreContent() {
        #expect(LaserPointerPressSurfaceClassifier.surface(hitWindowID: 0, description: []) == .content)
        #expect(LaserPointerPressSurfaceClassifier.surface(hitWindowID: 42, description: nil) == .content)
        #expect(LaserPointerPressSurfaceClassifier.surface(hitWindowID: 42, description: []) == .content)
        // A different window, a Boolean layer or two records never prove a menu.
        #expect(LaserPointerPressSurfaceClassifier.surface(
            hitWindowID: 42,
            description: Self.description(id: 43, layer: 25)
        ) == .content)
        #expect(LaserPointerPressSurfaceClassifier.surface(
            hitWindowID: 42,
            description: Self.description(id: 42, layer: kCFBooleanTrue as Any)
        ) == .content)
        #expect(LaserPointerPressSurfaceClassifier.surface(
            hitWindowID: 42,
            description: Self.description(id: 42, layer: 25) + Self.description(id: 42, layer: 25)
        ) == .content)
    }

    // MARK: Coordinates

    @Test func quartzEventLocationsConvertToAppKitGlobalPointsOnEveryDisplay() {
        let transformer = CoordinateTransformer(primaryDisplayHeight: 1117)
        // Primary display (Quartz origin at its top-left).
        #expect(transformer.appKitPoint(fromQuartzPoint: CGPoint(x: 100, y: 0)) == CGPoint(x: 100, y: 1117))
        #expect(transformer.appKitPoint(fromQuartzPoint: CGPoint(x: 100, y: 1117)) == CGPoint(x: 100, y: 0))
        // A display above the primary one has negative Quartz y.
        #expect(transformer.appKitPoint(fromQuartzPoint: CGPoint(x: 300, y: -500)) == CGPoint(x: 300, y: 1617))
        // A display below and to the left has negative AppKit y and x.
        #expect(transformer.appKitPoint(fromQuartzPoint: CGPoint(x: -1920, y: 1500)) == CGPoint(x: -1920, y: -383))
        for point in [CGPoint(x: -1920, y: -1080.5), CGPoint(x: 2560.25, y: 2000)] {
            #expect(transformer.quartzPoint(fromAppKitPoint: transformer.appKitPoint(fromQuartzPoint: point)) == point)
        }
    }
}
