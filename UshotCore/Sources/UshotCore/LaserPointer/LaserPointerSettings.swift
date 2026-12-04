import CoreGraphics
import Foundation

/// The six fixed high-contrast laser colors. Their order is the in-session
/// `1`–`6` key order and must not change.
public enum LaserPointerColor: String, Codable, CaseIterable, Sendable {
    case red
    case orange
    case yellow
    case green
    case blue
    case purple

    /// Bright sRGB components tuned to stay legible over light and dark content.
    public var rgb: (red: CGFloat, green: CGFloat, blue: CGFloat) {
        switch self {
        case .red: return (1.000, 0.176, 0.176)     // #FF2D2D
        case .orange: return (1.000, 0.541, 0.000)  // #FF8A00
        case .yellow: return (1.000, 0.902, 0.000)  // #FFE600
        case .green: return (0.196, 1.000, 0.353)   // #32FF5A
        case .blue: return (0.184, 0.545, 1.000)    // #2F8BFF
        case .purple: return (0.706, 0.302, 1.000)  // #B44DFF
        }
    }

    public var hex: String {
        let components = rgb
        return String(
            format: "#%02X%02X%02X",
            Int((components.red * 255).rounded()),
            Int((components.green * 255).rounded()),
            Int((components.blue * 255).rounded())
        )
    }

    /// One-based in-session key number (`1` = red … `6` = purple).
    public var keyNumber: Int {
        guard let index = Self.allCases.firstIndex(of: self) else {
            preconditionFailure("Every laser color must be listed in allCases.")
        }
        return index + 1
    }

    public init?(keyNumber: Int) {
        guard (1...Self.allCases.count).contains(keyNumber) else { return nil }
        self = Self.allCases[keyNumber - 1]
    }

    public var title: String {
        switch self {
        case .red: return NSLocalizedString("Red", comment: "Laser pointer color")
        case .orange: return NSLocalizedString("Orange", comment: "Laser pointer color")
        case .yellow: return NSLocalizedString("Yellow", comment: "Laser pointer color")
        case .green: return NSLocalizedString("Green", comment: "Laser pointer color")
        case .blue: return NSLocalizedString("Blue", comment: "Laser pointer color")
        case .purple: return NSLocalizedString("Purple", comment: "Laser pointer color")
        }
    }
}

public enum LaserPointerThickness: String, Codable, CaseIterable, Sendable {
    case thin
    case medium
    case thick

    /// Base logical stroke width in points; the in-session width starts here.
    public var baseWidth: CGFloat {
        switch self {
        case .thin: return 3
        case .medium: return 5
        case .thick: return 8
        }
    }

    public var title: String {
        switch self {
        case .thin: return NSLocalizedString("Thin", comment: "Laser pointer thickness")
        case .medium: return NSLocalizedString("Medium", comment: "Laser pointer thickness or trail duration")
        case .thick: return NSLocalizedString("Thick", comment: "Laser pointer thickness")
        }
    }
}

public enum LaserPointerTrailDuration: String, Codable, CaseIterable, Sendable {
    case short
    case medium
    case long

    public var seconds: TimeInterval {
        switch self {
        case .short: return 0.6
        case .medium: return 1.0
        case .long: return 1.8
        }
    }

    public var title: String {
        switch self {
        case .short: return NSLocalizedString("Short", comment: "Laser pointer trail duration")
        case .medium: return NSLocalizedString("Medium", comment: "Laser pointer thickness or trail duration")
        case .long: return NSLocalizedString("Long", comment: "Laser pointer trail duration")
        }
    }
}

/// Persisted laser-pointer defaults. In-session keyboard adjustments never
/// write back to this value.
public struct LaserPointerSettings: Codable, Equatable, Sendable {
    public var defaultColor: LaserPointerColor
    public var thickness: LaserPointerThickness
    public var trailDuration: LaserPointerTrailDuration
    public var showsClickRipple: Bool

    public init(
        defaultColor: LaserPointerColor = .red,
        thickness: LaserPointerThickness = .medium,
        trailDuration: LaserPointerTrailDuration = .medium,
        showsClickRipple: Bool = true
    ) {
        self.defaultColor = defaultColor
        self.thickness = thickness
        self.trailDuration = trailDuration
        self.showsClickRipple = showsClickRipple
    }

    private enum CodingKeys: String, CodingKey {
        case defaultColor
        case thickness
        case trailDuration
        case showsClickRipple
    }

    /// Every field is required; an unknown or missing value fails closed.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        defaultColor = try container.decode(LaserPointerColor.self, forKey: .defaultColor)
        thickness = try container.decode(LaserPointerThickness.self, forKey: .thickness)
        trailDuration = try container.decode(LaserPointerTrailDuration.self, forKey: .trailDuration)
        showsClickRipple = try container.decode(Bool.self, forKey: .showsClickRipple)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(defaultColor, forKey: .defaultColor)
        try container.encode(thickness, forKey: .thickness)
        try container.encode(trailDuration, forKey: .trailDuration)
        try container.encode(showsClickRipple, forKey: .showsClickRipple)
    }
}
