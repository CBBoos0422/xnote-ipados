import Metal
import simd

/// 调用方在串行绘制队列创建/编码，GPU 异步执行。此类不等待 GPU，也不访问 UIKit。
public final class MetalInkRenderer: @unchecked Sendable {
    private let device: MTLDevice
    private let ink: [MTLRenderPipelineState]
    private let reset: MTLRenderPipelineState
    private let imagePipeline: MTLRenderPipelineState
    private let transparentPipeline: MTLRenderPipelineState
    private let imageDepthStencil: MTLDepthStencilState
    private let markStencil: MTLDepthStencilState
    private let resetStencil: MTLDepthStencilState

    public init(device: MTLDevice, sampleCount: Int = 1) throws {
        self.device = device
        let source = """
        #include <metal_stdlib>
        using namespace metal;
        vertex float4 inkVertex(uint id [[vertex_id]], device const float2 *positions [[buffer(0)]], constant float4 &view [[buffer(1)]]) {
            return float4(positions[id] * view.xy + view.zw, 0, 1);
        }
        fragment float4 inkFragment(constant float4 &color [[buffer(0)]]) { return float4(color.rgb * color.a, color.a); }
        struct PageVertex { float4 position [[position]]; float2 uv; };
        vertex PageVertex pageVertex(uint id [[vertex_id]], device const float4 *points [[buffer(0)]], constant float4 &view [[buffer(1)]]) {
            PageVertex out; out.position = float4(points[id].xy * view.xy + view.zw, 0, 1); out.uv = points[id].zw; return out;
        }
        fragment float4 pageFragment(PageVertex in [[stage_in]], texture2d<float> page [[texture(0)]]) {
            constexpr sampler sampling(filter::linear, address::clamp_to_edge);
            return page.sample(sampling, in.uv);
        }
        """
        let library = try device.makeLibrary(source: source, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "inkVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "inkFragment")
        descriptor.rasterSampleCount = sampleCount
        descriptor.depthAttachmentPixelFormat = .depth32Float_stencil8
        descriptor.stencilAttachmentPixelFormat = .depth32Float_stencil8
        let color = descriptor.colorAttachments[0]!
        color.pixelFormat = .bgra8Unorm
        color.isBlendingEnabled = true
        color.sourceAlphaBlendFactor = .one
        color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        ink = try InkBlend.allCases.map { blend in
            // 输入预乘 alpha；MULTIPLY/SCREEN 与冻结 Android Stroke.blendMode 保持一致。
            color.sourceRGBBlendFactor = blend == .multiply ? .destinationColor : .one
            color.destinationRGBBlendFactor = blend == .screen ? .oneMinusSourceColor : .oneMinusSourceAlpha
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        color.writeMask = []
        reset = try device.makeRenderPipelineState(descriptor: descriptor)
        descriptor.vertexFunction = library.makeFunction(name: "pageVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "pageFragment")
        color.writeMask = .all; color.isBlendingEnabled = false
        imagePipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        color.isBlendingEnabled = true
        color.sourceRGBBlendFactor = .one
        color.destinationRGBBlendFactor = .oneMinusSourceAlpha
        transparentPipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        // 显式关闭深度/模板测试；Intel runner 的 Metal 校验与虚拟 GPU 拒绝 nil 状态。
        let imageDepth = MTLDepthStencilDescriptor()
        imageDepth.depthCompareFunction = .always; imageDepth.isDepthWriteEnabled = false
        guard let imageState = device.makeDepthStencilState(descriptor: imageDepth) else { throw InkRenderError.unavailable }
        imageDepthStencil = imageState
        func stencil(compare: MTLCompareFunction, pass: MTLStencilOperation) throws -> MTLDepthStencilState {
            let face = MTLStencilDescriptor()
            face.stencilCompareFunction = compare; face.depthStencilPassOperation = pass
            let descriptor = MTLDepthStencilDescriptor()
            descriptor.depthCompareFunction = .always; descriptor.isDepthWriteEnabled = false
            descriptor.frontFaceStencil = face; descriptor.backFaceStencil = face
            guard let state = device.makeDepthStencilState(descriptor: descriptor) else { throw InkRenderError.unavailable }
            return state
        }
        markStencil = try stencil(compare: .notEqual, pass: .replace)
        resetStencil = try stencil(compare: .always, pass: .zero)
    }

    /// PDF 底稿与笔迹使用同一个文档到视口变换，缩放/平移不经过第二套坐标系统。
    public func encodePage(texture: MTLTexture, width: Float, height: Float, transform: SIMD4<Float>, transparent: Bool = false, into encoder: MTLRenderCommandEncoder) throws {
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { throw InkRenderError.invalidGeometry }
        let points: [SIMD4<Float>] = [SIMD4(0,0,0,0), SIMD4(width,0,1,0), SIMD4(0,height,0,1),
            SIMD4(width,0,1,0), SIMD4(width,height,1,1), SIMD4(0,height,0,1)]
        var transform = transform
        encoder.setRenderPipelineState(transparent ? transparentPipeline : imagePipeline); encoder.setDepthStencilState(imageDepthStencil)
        points.withUnsafeBytes { encoder.setVertexBytes($0.baseAddress!, length: $0.count, index: 0) }
        encoder.setVertexBytes(&transform, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
    }

    /// transform = (2*scale/viewWidth, -2*scale/viewHeight, 2*offsetX/viewWidth-1, 1-2*offsetY/viewHeight)。
    /// pass 的 stencil 初值必须为 0。每笔结束后清除自身覆盖，避免 8 位身份回绕。
    public func encode(meshes: [InkMesh], transform: SIMD4<Float>, into encoder: MTLRenderCommandEncoder) throws {
        guard (0..<4).allSatisfy({ transform[$0].isFinite }) else { throw InkRenderError.invalidGeometry }
        var transform = transform
        encoder.setVertexBytes(&transform, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
        encoder.setCullMode(.none)
        encoder.setStencilReferenceValue(1)
        for mesh in meshes where !mesh.vertices.isEmpty {
            let buffer = mesh.vertices.withUnsafeBytes { bytes in
                device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared)
            }
            guard let buffer else { throw InkRenderError.unavailable }
            var color = mesh.color
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            encoder.setFragmentBytes(&color, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
            // 一笔中的圆盘和条带只混色一次，避免荧光笔转弯或自交处变黑。
            encoder.setRenderPipelineState(ink[mesh.blend.rawValue]); encoder.setDepthStencilState(markStencil)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: mesh.vertices.count)
            encoder.setRenderPipelineState(reset); encoder.setDepthStencilState(resetStencil)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: mesh.vertices.count)
        }
    }
}
