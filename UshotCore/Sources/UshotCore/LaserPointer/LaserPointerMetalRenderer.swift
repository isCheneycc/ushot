import CoreGraphics
import Foundation
import Metal

public enum LaserPointerMetalRendererError: LocalizedError {
    case commandQueueUnavailable
    case shaderCompilationFailed(String)
    case pipelineCreationFailed(String)
    case bufferAllocationFailed
    case textureAllocationFailed
    case encoderCreationFailed
    case gpuFrameFailed(String)

    public var errorDescription: String? {
        switch self {
        case .commandQueueUnavailable: "The laser pointer could not create a Metal command queue."
        case let .shaderCompilationFailed(detail): "The laser pointer shaders failed to compile: \(detail)"
        case let .pipelineCreationFailed(detail): "The laser pointer render pipeline could not be created: \(detail)"
        case .bufferAllocationFailed: "The laser pointer could not allocate a Metal buffer."
        case .textureAllocationFailed: "The laser pointer could not allocate its intensity texture."
        case .encoderCreationFailed: "The laser pointer could not create a Metal command encoder."
        case let .gpuFrameFailed(detail): "A laser pointer frame failed on the GPU: \(detail)"
        }
    }
}

/// Per-surface Metal state: the reusable private intensity texture.
///
/// One surface belongs to one overlay (one display). Releasing it frees the
/// texture; the renderer itself is shared by every display.
public final class LaserPointerMetalSurface {
    private var intensity: MTLTexture?

    public init() {}

    /// Allocated intensity-texture size in pixels, for diagnostics and tests.
    public var intensityTextureSize: (width: Int, height: Int)? {
        intensity.map { ($0.width, $0.height) }
    }

    /// A texture at least `width` × `height`; grows in 256-pixel steps so
    /// small strokes stay cheap and moving content rarely reallocates.
    func intensityTexture(width: Int, height: Int, device: MTLDevice) throws -> MTLTexture {
        if let intensity, intensity.width >= width, intensity.height >= height { return intensity }
        func rounded(_ value: Int) -> Int { max(256, (value + 255) / 256 * 256) }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rg16Float,
            width: rounded(max(width, intensity?.width ?? 0)),
            height: rounded(max(height, intensity?.height ?? 0)),
            mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw LaserPointerMetalRendererError.textureAllocationFailed
        }
        texture.label = "Laser pointer intensity"
        intensity = texture
        return texture
    }

    public func releaseResources() {
        intensity = nil
    }
}

/// Renders a `LaserPointerScene` with analytic signed-distance capsules.
///
/// Each color group is first rendered into a private `RG16Float` intensity
/// field with `MTLBlendOperation.max` (red: colored body and glow; green:
/// white core), so neighboring capsules can never stack into beads, steps or
/// bright joints. The field is then composited (premultiplied source-over)
/// onto the target, and rings are drawn analytically on top.
public final class LaserPointerMetalRenderer {
    public let device: MTLDevice
    public let pixelFormat: MTLPixelFormat
    private let queue: MTLCommandQueue
    private let capsulePipeline: MTLRenderPipelineState
    private let compositePipeline: MTLRenderPipelineState
    private let ringPipeline: MTLRenderPipelineState

    public init(device: MTLDevice, pixelFormat: MTLPixelFormat = .bgra8Unorm) throws {
        self.device = device
        self.pixelFormat = pixelFormat
        guard let queue = device.makeCommandQueue() else {
            throw LaserPointerMetalRendererError.commandQueueUnavailable
        }
        queue.label = "Laser pointer"
        self.queue = queue
        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: Self.shaderSource, options: nil)
        } catch {
            throw LaserPointerMetalRendererError.shaderCompilationFailed(error.localizedDescription)
        }
        func function(_ name: String) throws -> MTLFunction {
            guard let function = library.makeFunction(name: name) else {
                throw LaserPointerMetalRendererError.shaderCompilationFailed("missing function \(name)")
            }
            return function
        }
        func pipeline(
            label: String,
            vertex: String,
            fragment: String,
            format: MTLPixelFormat,
            configure: (MTLRenderPipelineColorAttachmentDescriptor) -> Void
        ) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = label
            descriptor.vertexFunction = try function(vertex)
            descriptor.fragmentFunction = try function(fragment)
            let attachment = descriptor.colorAttachments[0]!
            attachment.pixelFormat = format
            configure(attachment)
            do {
                return try device.makeRenderPipelineState(descriptor: descriptor)
            } catch {
                throw LaserPointerMetalRendererError.pipelineCreationFailed("\(label): \(error.localizedDescription)")
            }
        }
        func premultipliedSourceOver(_ attachment: MTLRenderPipelineColorAttachmentDescriptor) {
            attachment.isBlendingEnabled = true
            attachment.rgbBlendOperation = .add
            attachment.alphaBlendOperation = .add
            attachment.sourceRGBBlendFactor = .one
            attachment.sourceAlphaBlendFactor = .one
            attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
            attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        capsulePipeline = try pipeline(
            label: "Laser pointer capsule field",
            vertex: "capsuleVertex",
            fragment: "capsuleFragment",
            format: .rg16Float
        ) { attachment in
            attachment.isBlendingEnabled = true
            attachment.rgbBlendOperation = .max
            attachment.alphaBlendOperation = .max
            attachment.sourceRGBBlendFactor = .one
            attachment.sourceAlphaBlendFactor = .one
            attachment.destinationRGBBlendFactor = .one
            attachment.destinationAlphaBlendFactor = .one
            attachment.writeMask = [.red, .green]
        }
        compositePipeline = try pipeline(
            label: "Laser pointer composite",
            vertex: "compositeVertex",
            fragment: "compositeFragment",
            format: pixelFormat,
            configure: premultipliedSourceOver
        )
        ringPipeline = try pipeline(
            label: "Laser pointer rings",
            vertex: "ringVertex",
            fragment: "ringFragment",
            format: pixelFormat,
            configure: premultipliedSourceOver
        )
    }

    public func makeCommandBuffer() throws -> MTLCommandBuffer {
        guard let buffer = queue.makeCommandBuffer() else {
            throw LaserPointerMetalRendererError.commandQueueUnavailable
        }
        buffer.label = "Laser pointer frame"
        return buffer
    }

    /// Encodes one complete frame into `target`, clearing it first.
    ///
    /// - Parameters:
    ///   - viewport: the target's rectangle in AppKit global points.
    ///   - scale: target pixels per point.
    public func encode(
        _ scene: LaserPointerScene,
        viewport: CGRect,
        scale: CGFloat,
        target: MTLTexture,
        surface: LaserPointerMetalSurface,
        commandBuffer: MTLCommandBuffer
    ) throws {
        let targetSize = (width: target.width, height: target.height)
        let pixelSize = Float(1 / scale)
        func local(_ point: CGPoint) -> SIMD2<Float> {
            SIMD2(Float(point.x - viewport.minX), Float(point.y - viewport.minY))
        }
        /// Integral pixel rectangle (top-left origin) of a global rectangle.
        func pixelRegion(_ rect: CGRect) -> (x: Int, y: Int, width: Int, height: Int)? {
            let minX = max(0, Int(((rect.minX - viewport.minX) * scale).rounded(.down)))
            let maxX = min(targetSize.width, Int(((rect.maxX - viewport.minX) * scale).rounded(.up)))
            let minY = max(0, Int(((viewport.maxY - rect.maxY) * scale).rounded(.down)))
            let maxY = min(targetSize.height, Int(((viewport.maxY - rect.minY) * scale).rounded(.up)))
            guard maxX > minX, maxY > minY else { return nil }
            return (minX, minY, maxX - minX, maxY - minY)
        }

        struct VisibleGroup {
            let color: LaserPointerColor
            let capsules: [CapsuleData]
            let region: (x: Int, y: Int, width: Int, height: Int)
        }
        var groups: [VisibleGroup] = []
        for group in scene.groups {
            var bounds: CGRect?
            var capsules: [CapsuleData] = []
            for capsule in group.capsules {
                let capsuleBounds = capsule.bounds
                guard capsuleBounds.intersects(viewport) else { continue }
                bounds = bounds.map { $0.union(capsuleBounds) } ?? capsuleBounds
                capsules.append(CapsuleData(capsule, local: local))
            }
            guard let bounds, let region = pixelRegion(bounds) else { continue }
            groups.append(VisibleGroup(color: group.color, capsules: capsules, region: region))
        }
        let rings = scene.rings.filter { $0.bounds.intersects(viewport) }.map { RingData($0, local: local) }

        let fullUniforms = FieldUniforms(
            regionOrigin: .zero,
            targetSize: SIMD2(Float(targetSize.width), Float(targetSize.height)),
            viewHeight: Float(viewport.height),
            scale: Float(scale),
            pixelSize: pixelSize,
            padding: 0
        )
        var clearsTarget = true
        func targetEncoder() throws -> MTLRenderCommandEncoder {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = target
            pass.colorAttachments[0].loadAction = clearsTarget ? .clear : .load
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            pass.colorAttachments[0].storeAction = .store
            clearsTarget = false
            guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
                throw LaserPointerMetalRendererError.encoderCreationFailed
            }
            return encoder
        }
        func encodeRings(_ encoder: MTLRenderCommandEncoder) throws {
            guard !rings.isEmpty else { return }
            let buffer = try makeBuffer(rings)
            var uniforms = fullUniforms
            encoder.setRenderPipelineState(ringPipeline)
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            encoder.setFragmentBuffer(buffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<FieldUniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<FieldUniforms>.stride, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: rings.count)
        }

        if groups.isEmpty {
            let encoder = try targetEncoder()
            encoder.label = "Laser pointer rings"
            try encodeRings(encoder)
            encoder.endEncoding()
            return
        }
        for (index, group) in groups.enumerated() {
            let region = group.region
            let intensity = try surface.intensityTexture(width: region.width, height: region.height, device: device)
            // Pass 1: the group's intensity field, combined with max.
            let fieldPass = MTLRenderPassDescriptor()
            fieldPass.colorAttachments[0].texture = intensity
            fieldPass.colorAttachments[0].loadAction = .clear
            fieldPass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            fieldPass.colorAttachments[0].storeAction = .store
            guard let fieldEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: fieldPass) else {
                throw LaserPointerMetalRendererError.encoderCreationFailed
            }
            fieldEncoder.label = "Laser pointer field"
            fieldEncoder.setViewport(MTLViewport(
                originX: 0,
                originY: 0,
                width: Double(region.width),
                height: Double(region.height),
                znear: 0,
                zfar: 1
            ))
            let capsuleBuffer = try makeBuffer(group.capsules)
            var uniforms = fullUniforms
            uniforms.regionOrigin = SIMD2(Float(region.x), Float(region.y))
            uniforms.targetSize = SIMD2(Float(region.width), Float(region.height))
            fieldEncoder.setRenderPipelineState(capsulePipeline)
            fieldEncoder.setVertexBuffer(capsuleBuffer, offset: 0, index: 0)
            fieldEncoder.setFragmentBuffer(capsuleBuffer, offset: 0, index: 0)
            fieldEncoder.setVertexBytes(&uniforms, length: MemoryLayout<FieldUniforms>.stride, index: 1)
            fieldEncoder.setFragmentBytes(&uniforms, length: MemoryLayout<FieldUniforms>.stride, index: 1)
            fieldEncoder.drawPrimitives(
                type: .triangleStrip,
                vertexStart: 0,
                vertexCount: 4,
                instanceCount: group.capsules.count
            )
            fieldEncoder.endEncoding()

            // Pass 2: composite the field onto the target.
            let encoder = try targetEncoder()
            encoder.label = "Laser pointer composite"
            let rgb = group.color.rgb
            var parameters = CompositeParameters(
                color: SIMD4(Float(rgb.red), Float(rgb.green), Float(rgb.blue), 1),
                region: SIMD4(Float(region.x), Float(region.y), Float(region.width), Float(region.height)),
                target: SIMD4(Float(targetSize.width), Float(targetSize.height), 0, 0)
            )
            encoder.setRenderPipelineState(compositePipeline)
            encoder.setVertexBytes(&parameters, length: MemoryLayout<CompositeParameters>.stride, index: 0)
            encoder.setFragmentBytes(&parameters, length: MemoryLayout<CompositeParameters>.stride, index: 0)
            encoder.setFragmentTexture(intensity, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            // Pass 3: rings on top, in the last composite pass.
            if index == groups.count - 1 { try encodeRings(encoder) }
            encoder.endEncoding()
        }
    }

    private func makeBuffer<Element>(_ elements: [Element]) throws -> MTLBuffer {
        let length = MemoryLayout<Element>.stride * elements.count
        let buffer = elements.withUnsafeBytes { bytes in
            device.makeBuffer(bytes: bytes.baseAddress!, length: length, options: .storageModeShared)
        }
        guard let buffer else { throw LaserPointerMetalRendererError.bufferAllocationFailed }
        return buffer
    }

    // MARK: GPU data

    private struct FieldUniforms {
        var regionOrigin: SIMD2<Float>
        var targetSize: SIMD2<Float>
        var viewHeight: Float
        var scale: Float
        var pixelSize: Float
        var padding: Float
    }

    private struct CapsuleData {
        var points: SIMD4<Float>
        var radiiIntensity: SIMD4<Float>
        var glow: SIMD4<Float>
        var edge: SIMD4<Float>

        init(_ capsule: LaserPointerScene.Capsule, local: (CGPoint) -> SIMD2<Float>) {
            let start = local(capsule.start)
            let end = local(capsule.end)
            points = SIMD4(start.x, start.y, end.x, end.y)
            radiiIntensity = SIMD4(
                Float(capsule.startRadius),
                Float(capsule.endRadius),
                Float(capsule.startIntensity),
                Float(capsule.endIntensity)
            )
            glow = SIMD4(
                Float(capsule.startGlowSigma),
                Float(capsule.endGlowSigma),
                Float(capsule.coreFraction),
                Float(capsule.glowStrength)
            )
            edge = SIMD4(Float(capsule.edgeSoftness), 0, 0, 0)
        }
    }

    private struct RingData {
        var geometry: SIMD4<Float>
        var color: SIMD4<Float>
        var bands: SIMD4<Float>

        init(_ ring: LaserPointerScene.Ring, local: (CGPoint) -> SIMD2<Float>) {
            let center = local(ring.center)
            let rgb = ring.color.rgb
            geometry = SIMD4(center.x, center.y, Float(ring.radius), Float(ring.glowSigma))
            color = SIMD4(Float(rgb.red), Float(rgb.green), Float(rgb.blue), Float(ring.colorAlpha))
            bands = SIMD4(Float(ring.colorWidth), Float(ring.whiteWidth), Float(ring.whiteAlpha), Float(ring.glowAlpha))
        }
    }

    private struct CompositeParameters {
        var color: SIMD4<Float>
        var region: SIMD4<Float>
        var target: SIMD4<Float>
    }

    // MARK: Shaders

    /// Mirrors `LaserPointerScene.Capsule.field`, `Ring.sample`, `coverage`
    /// and `glow` exactly; the CPU versions are the tested reference.
    static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    constant float kGlowReach = \(Float(LaserPointerScene.glowReach));
    constant float kGlowWindowStart = \(Float(LaserPointerScene.glowWindowStart));

    struct FieldUniforms {
        float2 regionOrigin;
        float2 targetSize;
        float viewHeight;
        float scale;
        float pixelSize;
        float padding;
    };

    struct CapsuleData {
        float4 points;
        float4 radiiIntensity;
        float4 glow;
        float4 edge;
    };

    struct RingData {
        float4 geometry;
        float4 color;
        float4 bands;
    };

    struct CompositeParameters {
        float4 color;
        float4 region;
        float4 target;
    };

    struct ShapeOut {
        float4 position [[position]];
        float2 local;
        uint instance [[flat]];
    };

    struct CompositeOut {
        float4 position [[position]];
    };

    static float4 toClip(float2 local, constant FieldUniforms& u) {
        float2 pixel = float2(local.x * u.scale, (u.viewHeight - local.y) * u.scale) - u.regionOrigin;
        return float4(pixel.x / u.targetSize.x * 2.0 - 1.0, 1.0 - pixel.y / u.targetSize.y * 2.0, 0.0, 1.0);
    }

    static float coverage(float distance, float radius, float pixelSize) {
        if (radius <= 0.0) { return 0.0; }
        float effective = max(radius, pixelSize * 0.5);
        return clamp((effective - distance) / pixelSize + 0.5, 0.0, 1.0) * (radius / effective);
    }

    static float glowAt(float distance, float sigma) {
        float reach = kGlowReach * sigma;
        float window = 1.0 - smoothstep(kGlowWindowStart * reach, reach, distance);
        return exp(-0.5 * distance * distance / (sigma * sigma)) * window;
    }

    vertex ShapeOut capsuleVertex(uint vid [[vertex_id]],
                                  uint iid [[instance_id]],
                                  device const CapsuleData* capsules [[buffer(0)]],
                                  constant FieldUniforms& u [[buffer(1)]]) {
        CapsuleData c = capsules[iid];
        float2 p0 = c.points.xy;
        float2 p1 = c.points.zw;
        float2 d = p1 - p0;
        float len = length(d);
        float2 dir = len > 1e-4 ? d / len : float2(1.0, 0.0);
        float2 normal = float2(-dir.y, dir.x);
        float pad = max(c.radiiIntensity.x, c.radiiIntensity.y)
            + kGlowReach * max(c.glow.x, c.glow.y) + 0.5 * c.edge.x + 2.0 * u.pixelSize;
        float side = (vid & 2u) ? 1.0 : -1.0;
        float2 base = (vid & 1u) ? p1 + dir * pad : p0 - dir * pad;
        ShapeOut out;
        out.local = base + normal * (pad * side);
        out.position = toClip(out.local, u);
        out.instance = iid;
        return out;
    }

    fragment float4 capsuleFragment(ShapeOut in [[stage_in]],
                                    device const CapsuleData* capsules [[buffer(0)]],
                                    constant FieldUniforms& u [[buffer(1)]]) {
        CapsuleData c = capsules[in.instance];
        float2 p0 = c.points.xy;
        float2 d = c.points.zw - p0;
        float lengthSquared = dot(d, d);
        float t = lengthSquared > 1e-8 ? clamp(dot(in.local - p0, d) / lengthSquared, 0.0, 1.0) : 0.0;
        float dist = distance(in.local, p0 + d * t);
        float radius = mix(c.radiiIntensity.x, c.radiiIntensity.y, t);
        float intensity = mix(c.radiiIntensity.z, c.radiiIntensity.w, t);
        float sigma = max(mix(c.glow.x, c.glow.y, t), 0.001);
        float edge = max(u.pixelSize, c.edge.x);
        float body = coverage(dist, radius, edge);
        float core = coverage(dist, radius * c.glow.z, edge);
        float glow = c.glow.w * glowAt(max(dist - radius, 0.0), sigma);
        return float4(intensity * max(body, glow), intensity * core, 0.0, 0.0);
    }

    vertex CompositeOut compositeVertex(uint vid [[vertex_id]],
                                        constant CompositeParameters& p [[buffer(0)]]) {
        float2 corner = float2((vid & 1u) ? 1.0 : 0.0, (vid & 2u) ? 1.0 : 0.0);
        float2 pixel = p.region.xy + corner * p.region.zw;
        CompositeOut out;
        out.position = float4(pixel.x / p.target.x * 2.0 - 1.0, 1.0 - pixel.y / p.target.y * 2.0, 0.0, 1.0);
        return out;
    }

    fragment float4 compositeFragment(CompositeOut in [[stage_in]],
                                      texture2d<float, access::read> field [[texture(0)]],
                                      constant CompositeParameters& p [[buffer(0)]]) {
        uint2 texel = uint2(in.position.xy - p.region.xy);
        float2 value = field.read(texel).rg;
        float colorA = saturate(value.x);
        float coreA = saturate(value.y);
        float keep = colorA * (1.0 - coreA);
        return float4(coreA + p.color.rgb * keep, coreA + keep);
    }

    vertex ShapeOut ringVertex(uint vid [[vertex_id]],
                               uint iid [[instance_id]],
                               device const RingData* rings [[buffer(0)]],
                               constant FieldUniforms& u [[buffer(1)]]) {
        RingData r = rings[iid];
        float pad = r.geometry.z + max(r.bands.x, r.bands.y) * 0.5 + kGlowReach * r.geometry.w + 2.0 * u.pixelSize;
        float2 corner = float2((vid & 1u) ? 1.0 : -1.0, (vid & 2u) ? 1.0 : -1.0);
        ShapeOut out;
        out.local = r.geometry.xy + corner * pad;
        out.position = toClip(out.local, u);
        out.instance = iid;
        return out;
    }

    fragment float4 ringFragment(ShapeOut in [[stage_in]],
                                 device const RingData* rings [[buffer(0)]],
                                 constant FieldUniforms& u [[buffer(1)]]) {
        RingData r = rings[in.instance];
        float dist = abs(distance(in.local, r.geometry.xy) - r.geometry.z);
        float halfColor = r.bands.x * 0.5;
        float colorCoverage = r.bands.x > 0.0 ? coverage(dist, halfColor, u.pixelSize) : 0.0;
        if (r.geometry.w > 0.0) {
            colorCoverage = max(colorCoverage, r.bands.w * glowAt(max(dist - halfColor, 0.0), r.geometry.w));
        }
        float colorA = saturate(r.color.a * colorCoverage);
        float whiteA = saturate(r.bands.z * coverage(dist, r.bands.y * 0.5, u.pixelSize));
        float keep = colorA * (1.0 - whiteA);
        return float4(whiteA + r.color.rgb * keep, whiteA + keep);
    }
    """
}
