import CoreImage
import MachO
import Metal

// MediaCoreUI wide lyrics mesh: five pairs of 9x9 points, not an 8x8 displacement map.
// Resolve the immutable array table within the installed image, never an address from another build.
final class LyricsPinch {
    private static let path = "/System/Library/PrivateFrameworks/MediaCoreUI.framework"
    private static let indices: [UInt16] = (0..<64).flatMap { cell -> [UInt16] in
        let i = UInt16(cell + cell / 8)
        return [i, i + 10, i + 9, i, i + 1, i + 10]
    }

    private static func grids() -> [[SIMD2<Double>]]? {
        guard dlopen(path + "/MediaCoreUI", RTLD_LAZY | RTLD_LOCAL) != nil else { return nil }
        for i in 0..<_dyld_image_count() {
            guard let name = _dyld_get_image_name(i), String(cString: name).hasSuffix("/MediaCoreUI.framework/Versions/A/MediaCoreUI"),
                  let header = _dyld_get_image_header(i) else { continue }
            var length: UInt = 0
            guard let start = getsectiondata(UnsafeRawPointer(header).assumingMemoryBound(to: mach_header_64.self),
                                             "__DATA_CONST", "__const", &length), length >= 13392 else { return nil }
            let data = UnsafeRawBufferPointer(start: start, count: Int(length))
            func word(_ offset: Int) -> UInt { data.loadUnaligned(fromByteOffset: offset, as: UInt.self) }
            // Ten consecutive Swift arrays with 81 CGPoint values, followed by the five-pair table.
            let strideBytes = 32 + 81 * 16
            for offset in stride(from: 0, through: data.count - 10 * strideBytes - 112, by: 8) {
                guard word(offset + 16) == 81, word(offset + 24) == 162 else { continue }
                let table = offset + 10 * strideBytes
                guard word(table + 16) == 5, word(table + 24) == 10 else { continue }
                var result = [[SIMD2<Double>]]()
                for n in 0..<10 {
                    let base = offset + n * strideBytes
                    guard word(base + 16) == 81, word(base + 24) == 162,
                          word(table + 32 + n * 8) == UInt(bitPattern: start + base) else { return nil }
                    let points = (0..<81).map { data.loadUnaligned(fromByteOffset: base + 32 + 16 * $0, as: SIMD2<Double>.self) }
                    guard points.allSatisfy({ abs($0.x) < 2 && abs($0.y) < 2 }) else { return nil }
                    result.append(points)
                }
                return result
            }
        }
        return nil
    }

    private let pipeline: MTLRenderPipelineState
    private let queue: MTLCommandQueue
    private let vertices: [MTLBuffer]
    private let indicesBuffer: MTLBuffer
    private let lut: MTLTexture
    private let input: MTLTexture
    private let output: MTLTexture
    private let lock = NSLock()

    init?(device: MTLDevice, cube: Data) {
        guard let points = Self.grids(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(URL: URL(fileURLWithPath: Self.path + "/Resources/default.metallib")),
              let vertex = library.makeFunction(name: "pinch_vertex"), let fragment = library.makeFunction(name: "pinch_fragment") else { return nil }
        self.queue = queue
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        let layout = MTLVertexDescriptor()
        for i in 0..<4 {
            layout.attributes[i].format = i == 1 ? .float2 : .float4
            layout.attributes[i].offset = i * 16
            layout.attributes[i].bufferIndex = 0
        }
        layout.layouts[0].stride = 64
        descriptor.vertexDescriptor = layout
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor),
              let indices = device.makeBuffer(bytes: Self.indices, length: Self.indices.count * 2) else { return nil }
        self.pipeline = pipeline
        indicesBuffer = indices
        var buffers = [MTLBuffer]()
        for pair in 0..<5 {
            var records = [SIMD4<Float>]()
            for i in 0..<81 {
                let u = Float(i % 9) / 8, v = Float(i / 9) / 8
                records.append(SIMD4(u, v, 0, 1))
                records.append(SIMD4(u, v, 0, 0))
                for grid in [pair * 2, pair * 2 + 1] {
                    let p = points[grid][i] * 2 - SIMD2(repeating: 1)
                    records.append(SIMD4(Float(p.x), Float(p.y), 0.5, 0))
                }
            }
            guard let buffer = device.makeBuffer(bytes: records, length: records.count * 16) else { return nil }
            buffers.append(buffer)
        }
        vertices = buffers
        let texture = MTLTextureDescriptor()
        texture.textureType = .type3D
        texture.pixelFormat = .rgba32Float
        texture.width = 32
        texture.height = 32
        texture.depth = 32
        guard cube.count == 32 * 32 * 32 * 16, let lut = device.makeTexture(descriptor: texture) else { return nil }
        cube.withUnsafeBytes { bytes in
            lut.replace(region: MTLRegionMake3D(0, 0, 0, 32, 32, 32), mipmapLevel: 0, slice: 0,
                        withBytes: bytes.baseAddress!, bytesPerRow: 512, bytesPerImage: 16384)
        }
        self.lut = lut
        let small = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 89, height: 57, mipmapped: false)
        small.usage = [.shaderRead, .shaderWrite, .renderTarget]
        let full = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 356, height: 228, mipmapped: false)
        full.usage = [.renderTarget, .shaderRead]
        guard let input = device.makeTexture(descriptor: small), let output = device.makeTexture(descriptor: full) else { return nil }
        self.input = input
        self.output = output
    }

    func draw(_ image: CIImage, context: CIContext, time: Double, preset: Int) -> CGImage? {
        // The initial synchronous paint and the display-link queue share both textures.
        lock.lock()
        defer { lock.unlock() }
        guard vertices.indices.contains(preset), let command = queue.makeCommandBuffer() else { return nil }
        context.render(image, to: input, commandBuffer: command, bounds: image.extent, colorSpace: CGColorSpace(name: CGColorSpace.extendedSRGB)!)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = output
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBuffer(vertices[preset], offset: 0, index: 0)
        // 26.6 default.metallib Uniforms: warpMix +324, pinchMix +328, whiteScrimAlpha +344.
        var uniforms = [Float](repeating: 0, count: 368 / 4)
        // Full displacement folds triangles on all five presets. Keep the smooth first
        // half of the excursion without clipping the sine at its peak (which would stall motion).
        uniforms[324 / 4] = Float((sin(time / 3.5) + 1) / 4)
        uniforms[328 / 4] = 1
        uniforms[344 / 4] = 0.1
        encoder.setVertexBytes(uniforms, length: 368, index: 1)
        encoder.setFragmentBytes(uniforms, length: 368, index: 1)
        encoder.setFragmentTexture(input, index: 0)
        encoder.setFragmentTexture(lut, index: 1)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: Self.indices.count, indexType: .uint16, indexBuffer: indicesBuffer, indexBufferOffset: 0)
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed, let result = CIImage(mtlTexture: output, options: [.colorSpace: NSNull()]) else { return nil }
        let flipped = result.oriented(.downMirrored)
        return context.createCGImage(flipped, from: flipped.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB), deferred: false)
    }
}
