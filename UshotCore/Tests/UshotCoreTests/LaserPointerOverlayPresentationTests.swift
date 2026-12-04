import CoreGraphics
import Foundation
import Testing
@testable import UshotCore

struct LaserPointerOverlayPresentationTests {
    @Test func overlayCoversAppsPinnedImagesModalsAndDock() {
        let level = LaserPointerOverlayPresentation.windowLevel
        #expect(level > CGWindowLevelForKey(.normalWindow))
        #expect(level > CGWindowLevelForKey(.floatingWindow))
        #expect(level > CGWindowLevelForKey(.modalPanelWindow))
        #expect(level > CGWindowLevelForKey(.dockWindow))
    }

    @Test func overlayStaysBelowMenuBarAndStatusItems() {
        let level = LaserPointerOverlayPresentation.windowLevel
        #expect(level < CGWindowLevelForKey(.mainMenuWindow))
        #expect(level < CGWindowLevelForKey(.statusWindow))
    }

    @Test func idleBackgroundIsHitTestableButImperceptible() {
        let alpha = LaserPointerOverlayPresentation.backgroundAlpha
        // Window Server lets clicks fall through exactly-zero alpha pixels;
        // the value must survive 8-bit quantization by truncation, not only rounding.
        #expect((alpha * 255).rounded(.down) >= 1)
        #expect(alpha < 0.01)
    }
}
