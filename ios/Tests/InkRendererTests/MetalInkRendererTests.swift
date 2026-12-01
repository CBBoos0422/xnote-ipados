import XCTest
import Metal
@testable import InkRenderer

final class MetalInkRendererTests: XCTestCase {
    func testRejectsInvalidGeometryAndKeepsTap() throws {
        XCTAssertThrowsError(try InkMesh(ribbon: [0, 1], color: SIMD4(0, 0, 0, 1)))
        XCTAssertThrowsError(try InkMesh(ribbon: [0, 0, -.infinity], color: SIMD4(0, 0, 0, 1)))
        XCTAssertThrowsError(try InkMesh(ribbon: [0, 0, -1], color: SIMD4(0, 0, 0, 1)))
        XCTAssertFalse(try InkMesh(ribbon: [10, 20, 3], color: SIMD4(0, 0, 0, 1)).vertices.isEmpty)
    }

    func testHighlighterSelfOverlapBlendsOnceButDistinctStrokesAccumulate() throws {
        let mesh = try InkMesh(ribbon: [16, 32, 8, 48, 32, 8, 16, 32, 8], color: SIMD4(0, 0, 0, 0.5))
        let once = try render([mesh])
        let twice = try render([mesh, mesh])
        XCTAssertEqual(Int(once[32 * 64 * 4 + 32 * 4]), 128, accuracy: 1)
        XCTAssertEqual(Int(twice[32 * 64 * 4 + 32 * 4]), 64, accuracy: 1)
        XCTAssertEqual(once[0], 255)
    }

    func testHighlighterMultiplyAndInverseScreenMatchColorEquations() throws {
        let background = try InkMesh(ribbon: [0, 32, 32, 64, 32, 32], color: SIMD4(0.5, 0.5, 0.5, 1))
        let yellow = try InkMesh(ribbon: [16, 32, 8, 48, 32, 8], color: SIMD4(1, 1, 0, 0.5), blend: .multiply)
        let blue = try InkMesh(ribbon: [16, 32, 8, 48, 32, 8], color: SIMD4(0, 0, 1, 0.5), blend: .screen)
        let multiplied = try render([background, yellow]), screened = try render([background, blue])
        let pixel = 32 * 64 * 4 + 32 * 4
        XCTAssertEqual(Int(multiplied[pixel]), 64, accuracy: 1) // BGRA
        XCTAssertEqual(Int(multiplied[pixel + 1]), 128, accuracy: 1)
        XCTAssertEqual(Int(multiplied[pixel + 2]), 128, accuracy: 1)
        XCTAssertEqual(Int(screened[pixel]), 192, accuracy: 1)
        XCTAssertEqual(Int(screened[pixel + 1]), 128, accuracy: 1)
        XCTAssertEqual(Int(screened[pixel + 2]), 128, accuracy: 1)
    }

    func testPDFTextureAndInkUseSameViewport() throws {
        let stroke = try InkMesh(ribbon: [16, 32, 4, 48, 32, 4], color: SIMD4(0, 0, 0, 1))
        let pixels = try render([stroke], page: true)
        XCTAssertEqual(pixels[0], 255) // 蓝底稿：BGRA。
        XCTAssertEqual(pixels[2], 0)
        XCTAssertEqual(pixels[32 * 64 * 4 + 32 * 4], 0) // 中央正式笔迹覆盖底稿。
    }

    func testPDFTextureWithAppAntialiasing() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let samples = device.supportsTextureSampleCount(4) ? 4 : 1
        let stroke = try InkMesh(ribbon: [16, 32, 4, 48, 32, 4], color: SIMD4(0, 0, 0, 1))
        let pixels = try render([stroke], page: true, sampleCount: samples)
        XCTAssertEqual(pixels[0], 255)
        XCTAssertEqual(pixels[2], 0)
        XCTAssertEqual(pixels[32 * 64 * 4 + 32 * 4], 0)
    }

    private func render(_ meshes: [InkMesh], page: Bool = false, sampleCount: Int = 1) throws -> [UInt8] {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice(), "Runner must provide Metal for rendering evidence")
        print("Metal device: \(device.name); page texture: \(page); samples: \(sampleCount)")
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let target = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 64, height: 64, mipmapped: false)
        // 系统默认在 Intel Mac 上为 managed，在 Apple GPU 上为 shared。
        target.usage = [.renderTarget]
        let color = try XCTUnwrap(device.makeTexture(descriptor: target))
        target.storageMode = .private; target.sampleCount = sampleCount
        target.textureType = sampleCount > 1 ? .type2DMultisample : .type2D
        let renderColor: MTLTexture
        if sampleCount > 1 { renderColor = try XCTUnwrap(device.makeTexture(descriptor: target)) }
        else { renderColor = color }
        target.pixelFormat = .depth32Float_stencil8
        let depth = try XCTUnwrap(device.makeTexture(descriptor: target))
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = renderColor
        pass.colorAttachments[0].resolveTexture = sampleCount > 1 ? color : nil
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = sampleCount > 1 ? .multisampleResolve : .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(1, 1, 1, 1)
        pass.depthAttachment.texture = depth; pass.depthAttachment.loadAction = .clear
        pass.stencilAttachment.texture = depth; pass.stencilAttachment.loadAction = .clear; pass.stencilAttachment.clearStencil = 0
        let commandDescriptor = MTLCommandBufferDescriptor()
        commandDescriptor.errorOptions = .encoderExecutionStatus
        let command = try XCTUnwrap(queue.makeCommandBuffer(descriptor: commandDescriptor))
        command.label = page ? "PDF texture with ink" : "Ink blending"
        let encoder = try XCTUnwrap(command.makeRenderCommandEncoder(descriptor: pass))
        encoder.label = command.label
        let renderer = try MetalInkRenderer(device: device, sampleCount: sampleCount)
        let transform = SIMD4<Float>(2.0 / 64, -2.0 / 64, -1, 1)
        if page {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
            descriptor.usage = .shaderRead
            let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
            let pixel: [UInt8] = [255, 0, 0, 255]
            pixel.withUnsafeBytes { texture.replace(region: MTLRegionMake2D(0,0,1,1), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: 4) }
            try renderer.encodePage(texture: texture, width: 64, height: 64, transform: transform, into: encoder)
        }
        try renderer.encode(meshes: meshes, transform: transform, into: encoder)
        encoder.endEncoding()
        #if os(macOS)
        if color.storageMode == .managed {
            let blit = try XCTUnwrap(command.makeBlitCommandEncoder())
            blit.synchronize(resource: color); blit.endEncoding()
        }
        #endif
        command.commit(); command.waitUntilCompleted()
        if let error = command.error { print("Metal diagnostics: \((error as NSError).userInfo)"); throw error }
        var bytes = [UInt8](repeating: 0, count: 64 * 64 * 4)
        bytes.withUnsafeMutableBytes { color.getBytes($0.baseAddress!, bytesPerRow: 64 * 4, from: MTLRegionMake2D(0, 0, 64, 64), mipmapLevel: 0) }
        return bytes
    }
}
