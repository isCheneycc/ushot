import CoreGraphics
import Foundation
import Metal
@testable import UshotCore

/// Renders laser-pointer scenes offscreen with the production Metal renderer
/// and reads the premultiplied BGRA pixels back.
final class LaserPointerMetalHarness {
    struct Image {
        let width: Int
        let height: Int
        /// BGRA, premultiplied, rows top to bottom.
        let bytes: [UInt8]

        func pixel(x: Int, y: Int) -> (blue: UInt8, green: UInt8, red: UInt8, alpha: UInt8) {
            let offset = (y * width + x) * 4
            return (bytes[offset], bytes[offset + 1], bytes[offset + 2], bytes[offset + 3])
        }

        func alpha(x: Int, y: Int) -> Int { Int(pixel(x: x, y: y).alpha) }

        var hasVisiblePixel: Bool {
            stride(from: 3, to: bytes.count, by: 4).contains { bytes[$0] != 0 }
        }

        func cgImage() -> CGImage? {
            let data = Data(bytes) as CFData
            guard let provider = CGDataProvider(data: data) else { return nil }
            return CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
            )
        }
    }

    /// Compiled once and shared; only the absence of a Metal device skips
    /// the GPU tests. A renderer that fails to build is a test failure.
    private static let sharedRenderer: Result<LaserPointerMetalRenderer, Error>? = {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        return Result { try LaserPointerMetalRenderer(device: device) }
    }()

    /// A harness with its own intensity surface (tests run in parallel), or
    /// `nil` when the machine has no Metal device.
    static func make() throws -> LaserPointerMetalHarness? {
        guard let sharedRenderer else { return nil }
        return LaserPointerMetalHarness(renderer: try sharedRenderer.get())
    }

    let renderer: LaserPointerMetalRenderer
    let surface = LaserPointerMetalSurface()

    init(renderer: LaserPointerMetalRenderer) {
        self.renderer = renderer
    }

    /// - Parameter viewport: AppKit global rectangle covered by the image.
    func render(_ scene: LaserPointerScene, viewport: CGRect, scale: CGFloat = 1) throws -> Image {
        let width = Int((viewport.width * scale).rounded())
        let height = Int((viewport.height * scale).rounded())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: renderer.pixelFormat,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        let device = renderer.device
        guard let target = device.makeTexture(descriptor: descriptor),
              let readback = device.makeBuffer(length: width * height * 4, options: .storageModeShared)
        else { throw LaserPointerMetalRendererError.textureAllocationFailed }
        let commandBuffer = try renderer.makeCommandBuffer()
        try renderer.encode(
            scene,
            viewport: viewport,
            scale: scale,
            target: target,
            surface: surface,
            commandBuffer: commandBuffer
        )
        guard let blit = commandBuffer.makeBlitCommandEncoder() else {
            throw LaserPointerMetalRendererError.encoderCreationFailed
        }
        blit.copy(
            from: target,
            sourceSlice: 0,
            sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: width, height: height, depth: 1),
            to: readback,
            destinationOffset: 0,
            destinationBytesPerRow: width * 4,
            destinationBytesPerImage: width * height * 4
        )
        blit.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        if let error = commandBuffer.error { throw error }
        let pointer = readback.contents().bindMemory(to: UInt8.self, capacity: width * height * 4)
        return Image(width: width, height: height, bytes: Array(UnsafeBufferPointer(start: pointer, count: width * height * 4)))
    }

    func render(_ engine: LaserPointerEngine, at time: TimeInterval, size: CGSize, scale: CGFloat = 1) throws -> Image {
        try render(LaserPointerScene(engine: engine, at: time), viewport: CGRect(origin: .zero, size: size), scale: scale)
    }
}
