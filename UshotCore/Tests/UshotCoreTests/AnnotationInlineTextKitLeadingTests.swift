import AppKit
import CoreText
import Foundation
import Testing
@testable import UshotCore

/// Locks the TextKit contract shared by the persisted text layout plan and the
/// live inline editor's layout manager. The bundled Excalifont reports a
/// positive `font.leading`; the plan already folds that leading into its line
/// advance, so the editor stack must not add it again below every fragment.
/// These tests build only offscreen TextKit objects; no editor window,
/// rendering or interface layout is exercised. `NSTextView` must be created
/// on the main thread, so the suite is main-actor isolated and serialized.
@MainActor
@Suite(.serialized)
struct AnnotationInlineTextKitLeadingTests {
    static let pointSizes: [CGFloat] = [18, 47.983244]

    static let texts: [String] = [
        "First line\nSecond line\nThird line",
        "手写中文\n第二行文字\n第三行",
        "Mixed 中文 text\n第二行 with ASCII\nthird 行",
        "Trailing break line\n第二行\n",
        "Vertical\u{000B}tab 中文\u{000B}third",
        "Form\u{000C}feed 中文\u{000C}third",
        "Emoji 👍🏽 line\n第二行 🎉\nend"
    ]

    @Test(arguments: pointSizes)
    func handwrittenFontHasPositiveLeadingSoTheContractIsExercised(
        pointSize: CGFloat
    ) throws {
        let font = try AnnotationTextLayout.resolvedFont(
            style: Self.style(pointSize: pointSize)
        )
        #expect(font.fontName == AnnotationFonts.handwrittenFontName)
        #expect(font.leading > 0)
        let chinese = "第二行" as CFString
        let fallback = CTFontCreateForString(
            font as CTFont,
            chinese,
            CFRange(location: 0, length: CFStringGetLength(chinese))
        )
        #expect(
            CTFontCopyPostScriptName(fallback) as String
                == AnnotationFonts.handwrittenFallbackFontName
        )
    }

    @Test(arguments: pointSizes, texts)
    func inlineEditorStackReproducesPersistedPlanBaselines(
        pointSize: CGFloat,
        text: String
    ) throws {
        let style = Self.style(pointSize: pointSize)
        let font = try AnnotationTextLayout.resolvedFont(style: style)
        let payload = try AnnotationTextLayout.safeLayoutPayload(
            for: text,
            style: style,
            proposedWrapWidth: 900,
            chromeMode: .uniformPadded,
            resolvedFont: font
        )
        let plan = try AnnotationTextLayout.persistedPlan(
            text: text,
            style: style,
            payload: payload
        )
        #expect(plan.lineCount >= 2)

        let stack = try Self.makeEditorStack(
            text: text,
            style: style,
            font: font,
            plan: plan,
            layoutManager: AnnotationInlineTextLayoutManager()
        )
        #expect(stack.layoutManager.usesFontLeading == false)
        #expect(AnnotationInlineTextKit.capabilityMismatch(
            plan: plan,
            text: text,
            layoutManager: stack.layoutManager,
            textContainer: stack.textContainer,
            canonicalBaselineOffset: stack.canonicalBaselineOffset
        ) == nil)

        let snapshots = AnnotationInlineTextKit.lineSnapshots(
            layoutManager: stack.layoutManager,
            textContainer: stack.textContainer,
            canonicalBaselineOffset: stack.canonicalBaselineOffset
        )
        #expect(snapshots.count == plan.lineCount)
        let firstBaseline = try #require(snapshots.first?.baselineY)
        for (expected, actual) in zip(plan.lines, snapshots) {
            #expect(abs(
                expected.baselineOffset - (firstBaseline - actual.baselineY)
            ) < AnnotationTextLayout.persistedGeometryTolerance)
            if !actual.isExtraLineFragment {
                #expect(abs(actual.lineFragmentHeight - plan.lineAdvance)
                    < AnnotationTextLayout.persistedGeometryTolerance)
            }
        }
    }

    /// The previous editor stack kept TextKit's default font-leading policy.
    /// Reproduce it explicitly to prove this suite detects the drift that made
    /// re-editing multi-line handwritten text fail editing admission.
    @Test(arguments: pointSizes)
    func defaultFontLeadingPolicyDriftsFromThePersistedPlan(
        pointSize: CGFloat
    ) throws {
        let text = "First line\nSecond line\nThird line"
        let style = Self.style(pointSize: pointSize)
        let font = try AnnotationTextLayout.resolvedFont(style: style)
        let payload = try AnnotationTextLayout.safeLayoutPayload(
            for: text,
            style: style,
            proposedWrapWidth: 900,
            chromeMode: .uniformPadded,
            resolvedFont: font
        )
        let plan = try AnnotationTextLayout.persistedPlan(
            text: text,
            style: style,
            payload: payload
        )
        let legacyLayoutManager = AnnotationInlineTextLayoutManager()
        legacyLayoutManager.usesFontLeading = true
        let stack = try Self.makeEditorStack(
            text: text,
            style: style,
            font: font,
            plan: plan,
            layoutManager: legacyLayoutManager
        )
        let mismatch = try #require(AnnotationInlineTextKit.capabilityMismatch(
            plan: plan,
            text: text,
            layoutManager: stack.layoutManager,
            textContainer: stack.textContainer,
            canonicalBaselineOffset: stack.canonicalBaselineOffset
        ))
        #expect(mismatch.contains("baseline mismatch"))
    }

    @Test(arguments: pointSizes)
    func wrappedHandwrittenTextKeepsOwnershipAndBaselines(
        pointSize: CGFloat
    ) throws {
        let text = "Wrapped handwritten text 手写中文混排 that spans several soft lines\nand a hard break"
        let style = Self.style(pointSize: pointSize)
        let font = try AnnotationTextLayout.resolvedFont(style: style)
        let payload = try AnnotationTextLayout.safeLayoutPayload(
            for: text,
            style: style,
            proposedWrapWidth: pointSize * 8,
            chromeMode: .uniformPadded,
            resolvedFont: font
        )
        let plan = try AnnotationTextLayout.persistedPlan(
            text: text,
            style: style,
            payload: payload
        )
        #expect(plan.lineCount >= 3)
        let stack = try Self.makeEditorStack(
            text: text,
            style: style,
            font: font,
            plan: plan,
            layoutManager: AnnotationInlineTextLayoutManager()
        )
        #expect(AnnotationInlineTextKit.capabilityMismatch(
            plan: plan,
            text: text,
            layoutManager: stack.layoutManager,
            textContainer: stack.textContainer,
            canonicalBaselineOffset: stack.canonicalBaselineOffset
        ) == nil)
    }

    // MARK: - Helpers

    private struct EditorStack {
        let textView: NSTextView
        let layoutManager: NSLayoutManager
        let textContainer: NSTextContainer
        let canonicalBaselineOffset: CGFloat
    }

    private static func style(pointSize: CGFloat) -> AnnotationStyle {
        AnnotationStyle(
            fontSize: pointSize,
            fontName: AnnotationFonts.handwrittenFontName,
            textAlignment: .leading
        )
    }

    /// Mirrors the app's offscreen inline editing-admission stack: an
    /// `NSTextView` over the supplied layout manager, the canonical paragraph
    /// style and the canonical single-line reference baseline.
    private static func makeEditorStack(
        text: String,
        style: AnnotationStyle,
        font: NSFont,
        plan: AnnotationTextLayoutPlan,
        layoutManager: AnnotationInlineTextLayoutManager
    ) throws -> EditorStack {
        let paragraphStyle = AnnotationInlineTextKit.paragraphStyle(
            alignment: style.textAlignment,
            lineAdvance: plan.lineAdvance
        )
        let canonicalBaselineOffset = try #require(
            AnnotationInlineTextKit.referenceBaselineOffset(
                font: font,
                paragraphStyle: paragraphStyle,
                lineHeight: plan.lineAdvance
            )
        )
        let textStorage = NSTextStorage()
        let textContainer = NSTextContainer(size: .zero)
        textStorage.addLayoutManager(layoutManager)
        layoutManager.addTextContainer(textContainer)
        let textView = NSTextView(
            frame: CGRect(x: 0, y: 0, width: plan.wrapWidth + 20, height: 400),
            textContainer: textContainer
        )
        textView.isRichText = false
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = false
        textView.textContainerInset = CGSize(width: 6, height: 4)
        textView.font = font
        textView.defaultParagraphStyle = paragraphStyle
        textContainer.lineFragmentPadding = 0
        textContainer.maximumNumberOfLines = 0
        textContainer.lineBreakMode = .byWordWrapping
        textContainer.widthTracksTextView = false
        textContainer.heightTracksTextView = false
        textContainer.containerSize = CGSize(
            width: plan.wrapWidth,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.string = text
        textView.typingAttributes = [
            .font: font,
            .paragraphStyle: paragraphStyle
        ]
        if textStorage.length > 0 {
            textStorage.addAttributes(
                [.font: font, .paragraphStyle: paragraphStyle],
                range: NSRange(location: 0, length: textStorage.length)
            )
        }
        layoutManager.setCanonicalBaselineOffset(canonicalBaselineOffset)
        layoutManager.ensureLayout(for: textContainer)
        return EditorStack(
            textView: textView,
            layoutManager: layoutManager,
            textContainer: textContainer,
            canonicalBaselineOffset: canonicalBaselineOffset
        )
    }
}
