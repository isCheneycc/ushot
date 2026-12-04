import AppKit
import CoreGraphics
import Foundation

/// The TextKit 1 layout manager that backs the live inline text editor and
/// its offscreen editing-admission check.
///
/// `AnnotationTextLayout.layoutPlan` already folds `font.leading` into the
/// canonical line advance that it stores as each line's baseline offset and
/// as the paragraph's fixed minimum/maximum line height. TextKit's default
/// `usesFontLeading = true` would add that leading a second time below every
/// line fragment whose glyphs come from a font with positive leading (for
/// example the bundled Excalifont), so every following baseline would drift
/// away from the persisted plan. The editor therefore disables font leading
/// and lets the paragraph style own the complete fragment height.
public final class AnnotationInlineTextLayoutManager: NSLayoutManager,
    NSLayoutManagerDelegate
{
    private var canonicalBaselineOffset: CGFloat?

    public override init() {
        super.init()
        usesFontLeading = false
        delegate = self
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public func setCanonicalBaselineOffset(_ baselineOffset: CGFloat) {
        precondition(
            baselineOffset.isFinite && baselineOffset >= 0,
            "Inline text requires a finite canonical baseline offset."
        )
        guard canonicalBaselineOffset.map({
            abs($0 - baselineOffset) >= 0.001
        }) ?? true else { return }
        canonicalBaselineOffset = baselineOffset
        if let textStorage {
            invalidateLayout(
                forCharacterRange: NSRange(
                    location: 0,
                    length: textStorage.length
                ),
                actualCharacterRange: nil
            )
        }
    }

    public override func defaultBaselineOffset(for font: NSFont) -> CGFloat {
        canonicalBaselineOffset ?? super.defaultBaselineOffset(for: font)
    }

    public func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
        lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
        baselineOffset: UnsafeMutablePointer<CGFloat>,
        in textContainer: NSTextContainer,
        forGlyphRange glyphRange: NSRange
    ) -> Bool {
        guard let canonicalBaselineOffset else { return false }
        baselineOffset.pointee = canonicalBaselineOffset
        return true
    }

    public func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldUse action: NSLayoutManager.ControlCharacterAction,
        forControlCharacterAt charIndex: Int
    ) -> NSLayoutManager.ControlCharacterAction {
        guard let textStorage, charIndex < textStorage.length else {
            return action
        }
        switch (textStorage.string as NSString).character(at: charIndex) {
        case 0x000B, 0x000C:
            // Core's canonical planner treats these raw hard breaks like LF
            // while preserving their original UTF-16 unit in the document.
            return [.lineBreak, .paragraphBreak]
        default:
            return action
        }
    }
}

/// Shared TextKit contract between the persisted `AnnotationTextLayoutPlan`
/// and the live inline editor. The app's offscreen editing-admission check and
/// Core tests use these exact helpers so they cannot drift apart.
public enum AnnotationInlineTextKit {
    public struct LineSnapshot: Equatable, Sendable {
        public let utf16Range: NSRange
        public let consumedUTF16Range: NSRange
        public let usedRectMinX: CGFloat
        public let lineFragmentHeight: CGFloat
        public let baselineY: CGFloat
        public let baselineOffsetInFragment: CGFloat
        public let isExtraLineFragment: Bool
    }

    public static func isHardBreakUTF16Unit(_ unit: unichar) -> Bool {
        switch unit {
        case 0x000A, 0x000B, 0x000C, 0x000D, 0x0085, 0x2028, 0x2029:
            return true
        default:
            return false
        }
    }

    public static func paragraphStyle(
        alignment: AnnotationTextAlignment,
        lineAdvance: CGFloat
    ) -> NSMutableParagraphStyle {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.minimumLineHeight = lineAdvance
        paragraphStyle.maximumLineHeight = lineAdvance
        paragraphStyle.lineBreakMode = .byWordWrapping
        paragraphStyle.alignment = AnnotationTextLayout.nsTextAlignment(alignment)
        return paragraphStyle
    }

    /// Measures the single-line reference baseline that the inline editor
    /// pins into every line fragment. It uses the same font-leading policy as
    /// `AnnotationInlineTextLayoutManager`.
    public static func referenceBaselineOffset(
        font: NSFont,
        paragraphStyle: NSParagraphStyle,
        lineHeight: CGFloat
    ) -> CGFloat? {
        let storage = NSTextStorage(
            string: "M",
            attributes: [
                .font: font,
                .paragraphStyle: paragraphStyle
            ]
        )
        let layoutManager = NSLayoutManager()
        layoutManager.usesFontLeading = false
        let textContainer = NSTextContainer(size: CGSize(width: 100, height: lineHeight))
        textContainer.lineFragmentPadding = 0
        textContainer.maximumNumberOfLines = 1
        textContainer.lineBreakMode = .byClipping
        storage.addLayoutManager(layoutManager)
        layoutManager.addTextContainer(textContainer)
        layoutManager.ensureLayout(for: textContainer)
        let glyphRange = layoutManager.glyphRange(for: textContainer)
        guard glyphRange.length == 1 else { return nil }
        let baselineOffset = layoutManager.location(
            forGlyphAt: glyphRange.location
        ).y
        return baselineOffset.isFinite && baselineOffset >= 0
            ? baselineOffset
            : nil
    }

    /// Enumerates the visual lines exactly as the live TextKit stack placed
    /// them, including the extra caret line after a terminal hard break.
    public static func lineSnapshots(
        layoutManager: NSLayoutManager,
        textContainer: NSTextContainer,
        canonicalBaselineOffset: CGFloat
    ) -> [LineSnapshot] {
        layoutManager.ensureLayout(for: textContainer)
        let nsText = (layoutManager.textStorage?.string ?? "") as NSString
        let glyphRange = layoutManager.glyphRange(for: textContainer)
        var snapshots: [LineSnapshot] = []
        layoutManager.enumerateLineFragments(
            forGlyphRange: glyphRange
        ) { lineFragmentRect, usedRect, _, lineGlyphRange, _ in
            let consumedRange = layoutManager.characterRange(
                forGlyphRange: lineGlyphRange,
                actualGlyphRange: nil
            )
            var drawableRange = consumedRange
            while drawableRange.length > 0 {
                let finalUTF16Unit = nsText.character(
                    at: NSMaxRange(drawableRange) - 1
                )
                guard isHardBreakUTF16Unit(finalUTF16Unit) else { break }
                drawableRange.length -= 1
            }
            let baselineLocation = lineGlyphRange.length > 0
                ? layoutManager.location(forGlyphAt: lineGlyphRange.location)
                : usedRect.origin
            snapshots.append(LineSnapshot(
                utf16Range: drawableRange,
                consumedUTF16Range: consumedRange,
                usedRectMinX: usedRect.minX,
                lineFragmentHeight: lineFragmentRect.height,
                baselineY: lineFragmentRect.minY + baselineLocation.y,
                baselineOffsetInFragment: baselineLocation.y,
                isExtraLineFragment: false
            ))
        }
        let terminatesWithHardBreak = nsText.length > 0
            && isHardBreakUTF16Unit(nsText.character(at: nsText.length - 1))
        if nsText.length == 0 || terminatesWithHardBreak {
            let emptyRange = NSRange(location: nsText.length, length: 0)
            snapshots.append(LineSnapshot(
                utf16Range: emptyRange,
                consumedUTF16Range: emptyRange,
                usedRectMinX: layoutManager.extraLineFragmentUsedRect.minX,
                lineFragmentHeight: layoutManager.extraLineFragmentRect.height,
                baselineY: layoutManager.extraLineFragmentRect.minY
                    + canonicalBaselineOffset,
                baselineOffsetInFragment: canonicalBaselineOffset,
                isExtraLineFragment: true
            ))
        }
        return snapshots
    }

    /// Compares the live TextKit placement with a persisted plan. Returns a
    /// privacy-safe diagnostic (no text content) for the first mismatch, or
    /// `nil` when every line's ownership, origin and baseline reproduce the
    /// plan within `persistedGeometryTolerance`.
    public static func capabilityMismatch(
        plan: AnnotationTextLayoutPlan,
        text: String,
        layoutManager: NSLayoutManager,
        textContainer: NSTextContainer,
        canonicalBaselineOffset: CGFloat
    ) -> String? {
        let actualLines = lineSnapshots(
            layoutManager: layoutManager,
            textContainer: textContainer,
            canonicalBaselineOffset: canonicalBaselineOffset
        )
        guard actualLines.count == plan.lines.count else {
            return "line-count mismatch expected=\(plan.lines.count) actual=\(actualLines.count)"
        }
        guard let firstActualBaseline = actualLines.first?.baselineY else {
            return "live TextKit produced no inspectable visual line"
        }
        let nsText = text as NSString
        let expectsExtraLine = nsText.length == 0
            || isHardBreakUTF16Unit(nsText.character(at: nsText.length - 1))
        let tolerance = AnnotationTextLayout.persistedGeometryTolerance
        for (lineIndex, pair) in zip(plan.lines, actualLines).enumerated() {
            let (expected, actual) = pair
            guard NSEqualRanges(expected.utf16Range, actual.utf16Range),
                  NSEqualRanges(
                    expected.consumedUTF16Range,
                    actual.consumedUTF16Range
                  )
            else {
                return "line \(lineIndex) UTF-16 ownership mismatch expected=\(expected.utf16Range)/\(expected.consumedUTF16Range) actual=\(actual.utf16Range)/\(actual.consumedUTF16Range)"
            }
            guard abs(expected.originX - actual.usedRectMinX) < tolerance else {
                return "line \(lineIndex) used-origin mismatch expected=\(expected.originX) actual=\(actual.usedRectMinX)"
            }
            let actualBaselineOffset = firstActualBaseline - actual.baselineY
            guard abs(expected.baselineOffset - actualBaselineOffset) < tolerance else {
                return "line \(lineIndex) baseline mismatch expected=\(expected.baselineOffset) actual=\(actualBaselineOffset)"
            }
            guard abs(
                actual.baselineOffsetInFragment - canonicalBaselineOffset
            ) < tolerance else {
                return "line \(lineIndex) fragment baseline was not canonical"
            }
            let shouldBeExtraLine = expectsExtraLine
                && lineIndex == plan.lines.count - 1
            guard actual.isExtraLineFragment == shouldBeExtraLine else {
                return "line \(lineIndex) extra-line ownership mismatch expected=\(shouldBeExtraLine) actual=\(actual.isExtraLineFragment)"
            }
        }
        return nil
    }
}
