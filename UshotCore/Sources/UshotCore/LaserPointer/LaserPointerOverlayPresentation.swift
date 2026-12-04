import CoreGraphics
import Foundation

/// Window-server presentation of the laser-pointer overlay panels.
///
/// The color picker and screen ruler keep their own overlay defaults; only the
/// laser pointer uses these values because it is the one tool whose overlay
/// stays live, covers the desktop without frozen pixels and must leave the
/// menu bar usable for ending the session or quitting Ushot.
public enum LaserPointerOverlayPresentation {
    /// One level below the system menu bar.
    ///
    /// This covers ordinary and full-screen application windows (0), pinned
    /// images (floating, 3), modal panels (8) and the Dock (20), while the menu
    /// bar (24) and status items (25)—including Ushot's own menu—stay above
    /// the overlay and remain clickable.
    public static var windowLevel: CGWindowLevel {
        CGWindowLevelForKey(.mainMenuWindow) - 1
    }

    /// Alpha of the panel background behind an idle (undrawn) overlay.
    ///
    /// Window Server passes clicks through every pixel of a non-opaque window
    /// whose alpha is exactly zero. With nothing drawn while the button is up,
    /// a fully clear background would let every click and scroll fall through
    /// to the application underneath. 0.005 still quantizes to one level
    /// (1.275 → 1 of 255) in an 8-bit backing store, under both rounding and
    /// truncation, so every pixel stays hit-testable while the darkening stays
    /// imperceptible.
    public static let backgroundAlpha: CGFloat = 0.005
}
