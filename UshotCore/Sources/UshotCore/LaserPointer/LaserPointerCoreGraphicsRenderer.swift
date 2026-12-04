import CoreGraphics
import Foundation

/// Compact CPU fallback used only when no Metal device exists (for example
/// on a virtualized machine without a GPU).
///
/// It draws the same scene as `LaserPointerMetalRenderer`. Each color group is
/// one transparency layer whose capsules are painted oldest to newest with
/// the copy blend mode, so overlapping joints take the newer (brighter)
/// capsule's value instead of stacking into beads; one shadow per layer
/// approximates the analytic glow.
public enum LaserPointerCoreGraphicsRenderer {
    /// - Parameters:
    ///   - context: a context whose user space is AppKit global coordinates.
    ///   - clip: the dirty rectangle in the same coordinates.
    public static func draw(_ scene: LaserPointerScene, in context: CGContext, clip: CGRect) {
        for group in scene.groups {
            let capsules = group.capsules.filter { $0.bounds.intersects(clip) }
            guard !capsules.isEmpty else { continue }
            var bounds = capsules[0].bounds
            for capsule in capsules { bounds = bounds.union(capsule.bounds) }
            let layerBounds = bounds.intersection(clip)
            guard !layerBounds.isNull, !layerBounds.isEmpty else { continue }
            let sigma = capsules.map { max($0.startGlowSigma, $0.endGlowSigma) }.max() ?? 0
            context.saveGState()
            context.setShadow(offset: .zero, blur: sigma * 2, color: color(group.color, alpha: 0.9))
            context.beginTransparencyLayer(in: layerBounds, auxiliaryInfo: nil)
            context.setBlendMode(.copy)
            for capsule in capsules {
                fill(capsule, radiusScale: 1, in: context) { color(group.color, alpha: $0) }
            }
            context.endTransparencyLayer()
            context.setShadow(offset: .zero, blur: 0, color: nil)
            context.beginTransparencyLayer(in: layerBounds, auxiliaryInfo: nil)
            context.setBlendMode(.copy)
            for capsule in capsules {
                fill(capsule, radiusScale: capsule.coreFraction, in: context) { CGColor(gray: 1, alpha: $0) }
            }
            context.endTransparencyLayer()
            context.restoreGState()
        }
        for ring in scene.rings where ring.bounds.intersects(clip) {
            draw(ring, in: context)
        }
    }

    private static func fill(
        _ capsule: LaserPointerScene.Capsule,
        radiusScale: CGFloat,
        in context: CGContext,
        color: (CGFloat) -> CGColor
    ) {
        let alpha = min(max((capsule.startIntensity + capsule.endIntensity) / 2, 0), 1)
        let r0 = capsule.startRadius * radiusScale
        let r1 = capsule.endRadius * radiusScale
        guard alpha > 0.002, max(r0, r1) > 0.05 else { return }
        let path = CGMutablePath()
        path.addEllipse(in: CGRect(x: capsule.start.x - r0, y: capsule.start.y - r0, width: r0 * 2, height: r0 * 2))
        path.addEllipse(in: CGRect(x: capsule.end.x - r1, y: capsule.end.y - r1, width: r1 * 2, height: r1 * 2))
        let dx = capsule.end.x - capsule.start.x
        let dy = capsule.end.y - capsule.start.y
        let length = hypot(dx, dy)
        if length > 0.001 {
            let nx = -dy / length
            let ny = dx / length
            path.addLines(between: [
                CGPoint(x: capsule.start.x + nx * r0, y: capsule.start.y + ny * r0),
                CGPoint(x: capsule.end.x + nx * r1, y: capsule.end.y + ny * r1),
                CGPoint(x: capsule.end.x - nx * r1, y: capsule.end.y - ny * r1),
                CGPoint(x: capsule.start.x - nx * r0, y: capsule.start.y - ny * r0)
            ])
            path.closeSubpath()
        }
        context.setFillColor(color(alpha))
        context.beginPath()
        context.addPath(path)
        context.fillPath(using: .winding)
    }

    private static func draw(_ ring: LaserPointerScene.Ring, in context: CGContext) {
        let rect = CGRect(
            x: ring.center.x - ring.radius,
            y: ring.center.y - ring.radius,
            width: ring.radius * 2,
            height: ring.radius * 2
        )
        context.saveGState()
        if ring.colorWidth > 0, ring.colorAlpha > 0 {
            if ring.glowSigma > 0 {
                context.setShadow(
                    offset: .zero,
                    blur: ring.glowSigma * 2,
                    color: color(ring.color, alpha: ring.colorAlpha * ring.glowAlpha)
                )
            }
            context.setStrokeColor(color(ring.color, alpha: ring.colorAlpha))
            context.setLineWidth(ring.colorWidth)
            context.strokeEllipse(in: rect)
            context.setShadow(offset: .zero, blur: 0, color: nil)
        }
        if ring.whiteWidth > 0, ring.whiteAlpha > 0 {
            context.setStrokeColor(CGColor(gray: 1, alpha: ring.whiteAlpha))
            context.setLineWidth(ring.whiteWidth)
            context.strokeEllipse(in: rect)
        }
        context.restoreGState()
    }

    static func color(_ color: LaserPointerColor, alpha: CGFloat) -> CGColor {
        let components = color.rgb
        return CGColor(srgbRed: components.red, green: components.green, blue: components.blue, alpha: alpha)
    }
}
