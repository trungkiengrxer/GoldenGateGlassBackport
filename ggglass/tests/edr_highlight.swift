// Regression test for EDR scaling of gg27_highlight (top/bottom glass rims) and margin_fill alpha:
// When WindowServer enables EDR headroom (e.g. Phone.app Contact Poster -> RGBA16Unorm/BGR10A2Unorm with edr_scale < 1),
// every output pixel's RGB (including the 27 top/bottom highlight) must scale linearly by edr_scale, and alpha must stay
// invariant (matching QuartzCore 27.3 GlassBackgroundFilter::render + render_vibrant_color_matrix).
// Build: swiftc -O -o ggglass/build/edr_highlight ggglass/tests/edr_highlight.swift
// Run:   ggglass/build/edr_highlight glass-harness/shaders/glass26_replica.metal
import Accelerate
import Foundation
import Metal

let shaderPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "glass-harness/shaders/glass26_replica.metal"
let device = MTLCreateSystemDefaultDevice()!
let queue = device.makeCommandQueue()!
let lib = try! device.makeLibrary(source: String(contentsOfFile: shaderPath, encoding: .utf8), options: nil)

let W = 128, H = 96
let halfW: Float = 48, halfH: Float = 24, radius: Float = 24

func half(_ v: Float) -> UInt16 {
    var f = v, h: UInt16 = 0
    withUnsafeMutableBytes(of: &f) { fp in
        withUnsafeMutableBytes(of: &h) { hp in
            var sb = vImage_Buffer(data: fp.baseAddress, height: 1, width: 1, rowBytes: 4)
            var db = vImage_Buffer(data: hp.baseAddress, height: 1, width: 1, rowBytes: 2)
            vImageConvert_PlanarFtoPlanar16F(&sb, &db, 0)
        }
    }
    return h
}

/// Converts GlassBackgroundUniformsSdf (320 bytes, float from offset 160) to half ABI layout (272 bytes).
func halfLayout(_ full: [UInt8]) -> [UInt8] {
    var out = Array(full[0..<(48 + 160)])
    for off in stride(from: 48 + 160, to: 320, by: 4) {
        let v = full.withUnsafeBytes { $0.load(fromByteOffset: off, as: Float.self) }
        withUnsafeBytes(of: half(v)) { out.append(contentsOf: $0) }
    }
    return out
}

/// Builds 26.6 Regular Light uniforms (#4 signature: B=0.5, W=1.03, S=1.0, fill=(1,1,1,0.4)) so automatic 27 path
/// runs gg27_highlight on top/bottom edges.
func makeUniforms(texMode: Bool, halfABI: Bool) -> [UInt8] {
    var u = [UInt8](repeating: 0, count: 320)
    func f(_ off: Int, _ v: Float) { withUnsafeBytes(of: v) { u.replaceSubrange(off..<off + 4, with: $0) } }
    func h4(_ off: Int, _ v: [Float]) {
        for (i, x) in v.enumerated() { withUnsafeBytes(of: half(x)) { u.replaceSubrange(off + i * 2..<off + i * 2 + 2, with: $0) } }
    }
    // SdfFragmentUniforms (48 bytes): mode 1 = rounded rect / capsule
    f(0, halfW); f(4, halfH); f(8, 1); f(12, 0)
    f(16, 1); f(20, 0); f(24, 0); f(28, 1)
    f(32, radius); f(36, radius); f(40, radius); f(44, radius)

    let g = 48
    let px: Float = 1 / Float(W), py: Float = 1 / Float(H)
    f(g + 0, px); f(g + 4, 0); f(g + 8, 0); f(g + 12, py)
    f(g + 16, -24); f(g + 20, 1.0 / 16.0); f(g + 24, -12); f(g + 28, 1.0 / 8.0)
    f(g + 32, -10); f(g + 36, -2)
    f(g + 40, 4); f(g + 44, 0); f(g + 48, 0); f(g + 52, 0.1)
    f(g + 56, 20); f(g + 60, 0.05); f(g + 64, 0); f(g + 68, 0)
    f(g + 72, 10); f(g + 76, 0.1)

    // Face matrix for 26.6 Regular Light (#4: B=0.5, W=1.03, S=1.0, fill white a=0.4)
    let B: Float = 0.5, Wt: Float = 1.03, S: Float = 1.0, a: Float = 0.4, k = 1 - a
    let L: [Float] = [0.2126, 0.7152, 0.0722]
    for i in 0..<3 {
        let row = [
            (Wt - B - S) * L[0] * k + (i == 0 ? S * k : 0),
            (Wt - B - S) * L[1] * k + (i == 1 ? S * k : 0),
            (Wt - B - S) * L[2] * k + (i == 2 ? S * k : 0),
            B * k + 1.0 * a
        ]
        h4(g + 80 + i * 8, row)
        h4(g + 104 + i * 8, row)
        h4(g + 128 + i * 8, [0, 0, 0, 0])
    }
    f(g + 152, 0.5); f(g + 156, 0.5)
    f(g + 160, 1); f(g + 164, 0.5); f(g + 168, 0.5); f(g + 172, 0.5)
    f(g + 176, -32); f(g + 180, -16); f(g + 184, -8); f(g + 188, 0)
    f(g + 192, -12); f(g + 196, 0); f(g + 200, 1); f(g + 204, 1)
    f(g + 208, 0); f(g + 212, 1); f(g + 216, 0); f(g + 220, 0)
    f(g + 224, 0.6); f(g + 228, 0)
    f(g + 232, -10); f(g + 236, 0)
    f(g + 240, 0); f(g + 244, 0); f(g + 248, 1.0)
    f(g + 252, 0); f(g + 256, 1)

    let encoded = halfABI ? halfLayout(u) : u
    return texMode ? Array(encoded[48...]) : encoded
}

func makeBackdrop(transparentMargin: Bool) -> MTLTexture {
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: W, height: H, mipmapped: true)
    d.usage = [.shaderRead]
    let t = device.makeTexture(descriptor: d)!
    var px = [UInt8](repeating: 0, count: W * H * 4)
    for y in 0..<H {
        for x in 0..<W {
            let i = (y * W + x) * 4
            let dx = abs(Float(x) + 0.5 - Float(W) / 2), dy = abs(Float(y) + 0.5 - Float(H) / 2)
            let inside = dx <= halfW - 1 && dy <= halfH - 1
            if transparentMargin && !inside {
                px[i] = 0; px[i + 1] = 0; px[i + 2] = 0; px[i + 3] = 0
            } else {
                // Mid-bright neutral backdrop (like Control Center over white browser)
                px[i] = 200; px[i + 1] = 200; px[i + 2] = 200; px[i + 3] = 255
            }
        }
    }
    t.replace(region: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0, withBytes: px, bytesPerRow: W * 4)
    let cb = queue.makeCommandBuffer()!; let b = cb.makeBlitCommandEncoder()!
    b.generateMipmaps(for: t); b.endEncoding(); cb.commit(); cb.waitUntilCompleted()
    return t
}

func makeSdfTexture() -> MTLTexture {
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: W, height: H, mipmapped: false)
    d.usage = [.shaderRead]
    let t = device.makeTexture(descriptor: d)!
    var px = [Float](repeating: 0, count: W * H * 4)
    let bx = halfW - radius, by = halfH - radius
    for y in 0..<H {
        for x in 0..<W {
            let p = SIMD2<Float>(Float(x) + 0.5 - Float(W) / 2, Float(H) / 2 - (Float(y) + 0.5))
            let ax = abs(p.x) - bx, ay = abs(p.y) - by
            let qx = max(ax, 0), qy = max(ay, 0)
            let dist = hypot(qx, qy) + min(max(ax, ay), 0) - radius
            let gx: Float, gy: Float
            if qx > 0 || qy > 0 {
                let len = max(hypot(qx, qy), 1e-6)
                gx = (p.x >= 0 ? 1 : -1) * qx / len
                gy = (p.y >= 0 ? 1 : -1) * qy / len
            } else if ax > ay {
                gx = p.x >= 0 ? 1 : -1; gy = 0
            } else {
                gx = 0; gy = p.y >= 0 ? 1 : -1
            }
            let i = (y * W + x) * 4
            px[i] = dist; px[i + 1] = gx; px[i + 2] = gy; px[i + 3] = 1.0
        }
    }
    t.replace(region: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0, withBytes: px, bytesPerRow: W * 16)
    return t
}

func render(fnName: String, texMode: Bool, halfABI: Bool, edr: Float, src: MTLTexture, sdfTex: MTLTexture) -> [Float] {
    let fc = MTLFunctionConstantValues()
    var pl: Float = 1.0, hr: Float = 1.0
    var useLive = true
    fc.setConstantValue(&pl, type: .float, index: 36)
    fc.setConstantValue(&hr, type: .float, index: 40)
    fc.setConstantValue(&useLive, type: .bool, index: 47)
    let frag = try! lib.makeFunction(name: fnName, constantValues: fc)
    let vert = lib.makeFunction(name: texMode ? "harness_tex_vert" : "harness_vert")!

    let pd = MTLRenderPipelineDescriptor()
    pd.vertexFunction = vert; pd.fragmentFunction = frag
    let vd = MTLVertexDescriptor()
    for (i, (fmt, off)) in [(MTLVertexFormat.float4, 0), (.float2, 16), (.float2, 24)].enumerated() {
        vd.attributes[i].format = fmt; vd.attributes[i].offset = off; vd.attributes[i].bufferIndex = 30
    }
    vd.layouts[30].stride = 32
    pd.vertexDescriptor = vd
    pd.colorAttachments[0].pixelFormat = .rgba32Float
    let pso = try! device.makeRenderPipelineState(descriptor: pd)

    let rtDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: W, height: H, mipmapped: false)
    rtDesc.usage = [.renderTarget]; rtDesc.storageMode = .managed
    let rt = device.makeTexture(descriptor: rtDesc)!

    // Fullscreen quad: pos (ndc), attr1 (sdf_uv or texcoord0), attr2 (src_uv or texcoord1)
    let hw = Float(W) / 2, hh = Float(H) / 2
    let verts: [Float] = texMode ? [
        -1, -1, 0, 1,  0, 1,  0, 1,
         1, -1, 0, 1,  1, 1,  1, 1,
        -1,  1, 0, 1,  0, 0,  0, 0,
         1,  1, 0, 1,  1, 0,  1, 0,
    ] : [
        -1, -1, 0, 1, -hw, -hh,  0, 1,
         1, -1, 0, 1,  hw, -hh,  1, 1,
        -1,  1, 0, 1, -hw,  hh,  0, 0,
         1,  1, 0, 1,  hw,  hh,  1, 0,
    ]

    var uni = makeUniforms(texMode: texMode, halfABI: halfABI)
    struct GGLive { var appearance: UInt32; var diffusion: Float }
    var live = GGLive(appearance: 0, diffusion: 0.0)

    let rp = MTLRenderPassDescriptor()
    rp.colorAttachments[0].texture = rt
    rp.colorAttachments[0].loadAction = .clear
    rp.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
    rp.colorAttachments[0].storeAction = .store

    let cb = queue.makeCommandBuffer()!
    let enc = cb.makeRenderCommandEncoder(descriptor: rp)!
    enc.setRenderPipelineState(pso)
    enc.setVertexBytes(verts, length: verts.count * 4, index: 30)
    enc.setFragmentBytes(&uni, length: uni.count, index: 1)
    if halfABI {
        var eh = half(edr)
        enc.setFragmentBytes(&eh, length: 2, index: 6)
    } else {
        var ef = edr
        enc.setFragmentBytes(&ef, length: 4, index: 6)
    }
    enc.setFragmentBytes(&live, length: MemoryLayout<GGLive>.size, index: 28)
    enc.setFragmentTexture(src, index: 3)
    if texMode { enc.setFragmentTexture(sdfTex, index: 4) }
    enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    enc.endEncoding()
    let blit = cb.makeBlitCommandEncoder()!
    blit.synchronize(resource: rt); blit.endEncoding()
    cb.commit(); cb.waitUntilCompleted()

    var out = [Float](repeating: 0, count: W * H * 4)
    rt.getBytes(&out, bytesPerRow: W * 16, from: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0)
    return out
}

let srcOpaque = makeBackdrop(transparentMargin: false)
let srcMargin = makeBackdrop(transparentMargin: true)
let sdfTex = makeSdfTexture()

var failed = 0
let variants: [(String, Bool, Bool, Float)] = [
    ("gg27_glass_background_sdf_lpf", false, false, 3e-3),
    ("gg27_glass_background_sdf_lph", false, true,  6e-3),
    ("gg27_glass_background_lpf",     true,  false, 3e-3),
    ("gg27_glass_background_lph",     true,  true,  6e-3),
]

for (name, texMode, halfABI, tol) in variants {
    for (bgLabel, bg) in [("opaque", srcOpaque), ("transparentMargin", srcMargin)] {
        let edr: Float = 0.5
        let p1 = render(fnName: name, texMode: texMode, halfABI: halfABI, edr: 1.0, src: bg, sdfTex: sdfTex)
        let pE = render(fnName: name, texMode: texMode, halfABI: halfABI, edr: edr, src: bg, sdfTex: sdfTex)

        // Confirm top rim actually received highlight (distinct from interior) at edr=1.0
        let centerIdx = ((H / 2) * W + (W / 2)) * 4
        let topRimY = H / 2 - Int(halfH) + 2
        let topIdx = (topRimY * W + (W / 2)) * 4
        let topDiff = abs(p1[topIdx] - p1[centerIdx])

        var maxRgbErr: Float = 0, maxAlphaErr: Float = 0
        var worstRgbPos = (0, 0), worstAlphaPos = (0, 0)
        var worstRgbGot: Float = 0, worstRgbWant: Float = 0
        for y in 0..<H {
            for x in 0..<W {
                let i = (y * W + x) * 4
                for c in 0..<3 {
                    let want = p1[i + c] * edr
                    let err = abs(pE[i + c] - want)
                    if err > maxRgbErr {
                        maxRgbErr = err; worstRgbPos = (x, y)
                        worstRgbGot = pE[i + c]; worstRgbWant = want
                    }
                }
                let aErr = abs(pE[i + 3] - p1[i + 3])
                if aErr > maxAlphaErr { maxAlphaErr = aErr; worstAlphaPos = (x, y) }
            }
        }
        let ok = topDiff > 0.02 && maxRgbErr <= tol && maxAlphaErr <= tol
        if ok {
            print(String(format: "OK   %@ (%@): maxRgbErr=%.5f maxAlphaErr=%.5f topRimDelta=%.4f", name, bgLabel, maxRgbErr, maxAlphaErr, topDiff))
        } else {
            failed += 1
            print(String(format: "FAIL %@ (%@): maxRgbErr=%.5f at (%d,%d) got=%.4f want=%.4f | maxAlphaErr=%.5f at (%d,%d) | topRimDelta=%.4f",
                         name, bgLabel, maxRgbErr, worstRgbPos.0, worstRgbPos.1, worstRgbGot, worstRgbWant,
                         maxAlphaErr, worstAlphaPos.0, worstAlphaPos.1, topDiff))
        }
    }
}
exit(failed == 0 ? 0 : 1)
