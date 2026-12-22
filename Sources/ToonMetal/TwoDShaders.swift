#if canImport(Metal)
import CoreGraphics
import Foundation
import Metal
import ToonCore

/// Metal implementation of the 2D anime shader stack.
///
/// The stack runs as compute passes over an RGBA8 texture: each enabled
/// entry reads the previous result and writes the next one. The kernel
/// source is compiled at runtime (same approach as `ToonShaders`), so no
/// offline Metal toolchain is needed. Both the live canvas preview and
/// PNG/movie export call this through `TwoDLookMedia`.
public enum TwoDShaderPipeline {

    private struct Uniforms {
        var kind: UInt32
        var width: Float
        var height: Float
        var strength: Float
        var threshold: Float
        var density: Float
        var direction: Float
        var r: Float
        var g: Float
        var b: Float
        var a: Float
        var frame: UInt32
        var pad: UInt32
    }

    private struct Resources {
        let device: MTLDevice
        let queue: MTLCommandQueue
        let pipeline: MTLComputePipelineState
    }

    private static let lock = NSLock()
    private nonisolated(unsafe) static var cachedResources: Resources?
    private nonisolated(unsafe) static var failedToCreate = false
    private nonisolated(unsafe) static var storedLastError: String?

    /// Why the shader pipeline last failed (compile/device/command),
    /// for surfacing in the UI instead of failing silently.
    public static var lastError: String? {
        lock.lock(); defer { lock.unlock() }
        return storedLastError
    }

    private static func recordError(_ message: String) {
        lock.lock(); storedLastError = message; lock.unlock()
        NSLog("TwoDShaderPipeline: %@", message)
    }

    private static func resources() -> Resources? {
        lock.lock()
        defer { lock.unlock() }
        if let cachedResources { return cachedResources }
        if failedToCreate { return nil }
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            failedToCreate = true
            storedLastError = "Metal is not available on this Mac, so shaders cannot render."
            return nil
        }
        do {
            let library = try device.makeLibrary(source: source, options: nil)
            guard let function = library.makeFunction(name: "twoDShader") else {
                failedToCreate = true
                storedLastError = "The shader kernel failed to build (missing entry point)."
                return nil
            }
            let pipeline = try device.makeComputePipelineState(function: function)
            let created = Resources(device: device, queue: queue, pipeline: pipeline)
            cachedResources = created
            return created
        } catch {
            storedLastError = "Shader compile failed: \(error.localizedDescription)"
            failedToCreate = true
            return nil
        }
    }

    /// True when Metal is available and the 2D shader kernel compiled.
    public static var isAvailable: Bool { resources() != nil }

    /// Runs the enabled entries of `stack` over `image` in order and
    /// returns the shaded image. Returns `image` unchanged when the
    /// stack has no enabled entries or Metal is unavailable.
    public static func applyShaderStack(
        _ stack: [TwoDShaderEntry],
        to image: CGImage,
        frame: Int = 0,
        fps: Double = 24
    ) -> CGImage {
        let enabled = stack.filter(\.isEnabled)
        guard !enabled.isEmpty else { return image }
        return apply(enabled, to: image, frame: frame, fps: fps) ?? image
    }

    static func apply(
        _ entries: [TwoDShaderEntry],
        to image: CGImage,
        frame: Int,
        fps: Double = 24
    ) -> CGImage? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0, let resources = resources() else {
            return nil
        }
        let rowBytes = width * 4
        var input = [UInt8](repeating: 0, count: rowBytes * height)
        let drawn: Bool = input.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress,
                  let context = CGContext(
                    data: base, width: width, height: height,
                    bitsPerComponent: 8, bytesPerRow: rowBytes,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: width, height: height,
            mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite]
        descriptor.storageMode = .managed
        guard let textureA = resources.device.makeTexture(descriptor: descriptor),
              let textureB = resources.device.makeTexture(descriptor: descriptor),
              let commandBuffer = resources.queue.makeCommandBuffer() else {
            return nil
        }
        input.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                textureA.replace(
                    region: MTLRegionMake2D(0, 0, width, height),
                    mipmapLevel: 0, withBytes: base, bytesPerRow: rowBytes)
            }
        }

        var source = textureA
        var destination = textureB
        var problem: String?
        for entry in entries where entry.isEnabled {
            var pipeline = resources.pipeline
            if entry.kind == .custom {
                switch CustomShaders.compile(entry.source, device: resources.device) {
                case .success(let custom): pipeline = custom
                case .failure(let error):
                    // A broken shader leaves the art as it was.
                    problem = "\(entry.displayName) is not applied. \(error.message)"
                    continue
                }
            }
            let parameters = entry.parameters
            var uniforms = Uniforms(
                kind: entry.kind.metalIndex,
                width: Float(width), height: Float(height),
                strength: parameters.strength,
                threshold: parameters.threshold,
                density: parameters.density,
                direction: parameters.direction,
                r: parameters.color.x, g: parameters.color.y,
                b: parameters.color.z, a: parameters.color.w,
                frame: UInt32(clamping: max(frame, 0)),
                pad: 0)
            guard let encoder = commandBuffer.makeComputeCommandEncoder() else {
                return nil
            }
            encoder.setComputePipelineState(pipeline)
            encoder.setTexture(source, index: 0)
            encoder.setTexture(destination, index: 1)
            encoder.setBytes(
                &uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            if entry.kind == .custom {
                CustomShaders.bind(
                    entry, time: Float(Double(max(frame, 0)) / max(fps, 1)),
                    device: resources.device, to: encoder)
            }
            let threadWidth = pipeline.threadExecutionWidth
            let threadHeight = max(pipeline.maxTotalThreadsPerThreadgroup / threadWidth, 1)
            let threadsPerGroup = MTLSize(
                width: threadWidth, height: threadHeight, depth: 1)
            let groups = MTLSize(
                width: (width + threadWidth - 1) / threadWidth,
                height: (height + threadHeight - 1) / threadHeight,
                depth: 1)
            encoder.dispatchThreadgroups(groups, threadsPerThreadgroup: threadsPerGroup)
            encoder.endEncoding()
            swap(&source, &destination)
        }
        if let blit = commandBuffer.makeBlitCommandEncoder() {
            blit.synchronize(resource: source)
            blit.endEncoding()
        }
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        guard commandBuffer.status == .completed else {
            recordError("Shader render failed: \(commandBuffer.error?.localizedDescription ?? "unknown Metal error")")
            return nil
        }
        lock.lock(); storedLastError = problem; lock.unlock()

        var output = [UInt8](repeating: 0, count: rowBytes * height)
        output.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress {
                source.getBytes(
                    base, bytesPerRow: rowBytes,
                    from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            }
        }
        guard let provider = CGDataProvider(data: Data(output) as CFData) else {
            return nil
        }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: rowBytes, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(
                rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false,
            intent: .defaultIntent)
    }

    /// Lets the 2D tools refuse shader code that does not compile.
    public static func installChecker() {
        TwoDStudioSession.shaderChecker = { source in
            problem(in: source).map { problem in
                (problem.line.map { "line \($0): " } ?? "") + problem.message
            }
        }
    }

    /// What is wrong with custom shader code, or nil when it compiles.
    public static func problem(in source: String) -> TwoDShaderProblem? {
        if let message = TwoDShaderEntry.sourceProblem(source) {
            return TwoDShaderProblem(line: nil, message: message)
        }
        guard let device = resources()?.device else {
            return TwoDShaderProblem(line: nil, message: "Metal is not available on this Mac.")
        }
        if case .failure(let error) = CustomShaders.compile(source, device: device) { return error }
        return nil
    }

    /// Metal Shading Language source for the 2D shader stack.
    private static let source = #"""
    #include <metal_stdlib>
    using namespace metal;

    struct ShaderParams {
        uint kind;
        float width;
        float height;
        float strength;
        float threshold;
        float density;
        float direction;
        float r;
        float g;
        float b;
        float a;
        uint frame;
        uint pad;
    };

    inline float luma(float3 c) {
        return dot(c, float3(0.2126, 0.7152, 0.0722));
    }

    inline float hash21(float2 p) {
        p = fract(p * float2(123.34, 456.21));
        p += dot(p, p + 45.32);
        return fract(p.x * p.y);
    }

    inline float4 readTex(texture2d<float, access::read> t, int2 p, int2 size) {
        int2 q = clamp(p, int2(0, 0), size - 1);
        return t.read(uint2(q));
    }

    inline float lumaAt(texture2d<float, access::read> t, int2 p, int2 size) {
        float4 s = readTex(t, p, size);
        return luma(s.rgb / max(s.a, 0.0001));
    }

    inline float4 sampleBilinear(texture2d<float, access::read> t, float2 uv, int2 size) {
        float2 p = uv * float2(size) - 0.5;
        int2 p0 = int2(floor(p));
        float2 f = fract(p);
        float4 c00 = readTex(t, p0, size);
        float4 c10 = readTex(t, p0 + int2(1, 0), size);
        float4 c01 = readTex(t, p0 + int2(0, 1), size);
        float4 c11 = readTex(t, p0 + int2(1, 1), size);
        return mix(mix(c00, c10, f.x), mix(c01, c11, f.x), f.y);
    }

    inline float2x2 rotation(float degrees) {
        float a = degrees * 0.01745329252;
        float c = cos(a), s = sin(a);
        return float2x2(c, s, -s, c);
    }

    kernel void twoDShader(
        texture2d<float, access::read> src [[texture(0)]],
        texture2d<float, access::write> dst [[texture(1)]],
        constant ShaderParams &p [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        int2 size = int2(int(p.width), int(p.height));
        int2 ip = int2(gid);
        if (ip.x >= size.x || ip.y >= size.y) { return; }
        float2 uv = (float2(gid) + 0.5) / float2(size);
        float4 c = src.read(gid);
        float alpha = c.a;
        float3 rgb = c.rgb; // premultiplied
        float3 ink = float3(p.r, p.g, p.b);
        float strength = clamp(p.strength, 0.0, 1.0);
        float threshold = clamp(p.threshold, 0.0, 1.0);
        float density = clamp(p.density, 0.0, 1.0);
        float3 outRgb = rgb;
        float outA = alpha;

        if (p.kind == 0u) {
            // Ink outline: Sobel edge detection, thickness from density.
            float2x2 rot = rotation(p.direction);
            float r = float(1 + int(floor(density * 2.5)));
            int2 o00 = ip + int2(round(rot * float2(-r, -r)));
            int2 o01 = ip + int2(round(rot * float2(0.0, -r)));
            int2 o02 = ip + int2(round(rot * float2(r, -r)));
            int2 o10 = ip + int2(round(rot * float2(-r, 0.0)));
            int2 o12 = ip + int2(round(rot * float2(r, 0.0)));
            int2 o20 = ip + int2(round(rot * float2(-r, r)));
            int2 o21 = ip + int2(round(rot * float2(0.0, r)));
            int2 o22 = ip + int2(round(rot * float2(r, r)));
            float l00 = lumaAt(src, o00, size);
            float l01 = lumaAt(src, o01, size);
            float l02 = lumaAt(src, o02, size);
            float l10 = lumaAt(src, o10, size);
            float l12 = lumaAt(src, o12, size);
            float l20 = lumaAt(src, o20, size);
            float l21 = lumaAt(src, o21, size);
            float l22 = lumaAt(src, o22, size);
            float gx = (l20 + 2.0 * l21 + l22) - (l00 + 2.0 * l01 + l02);
            float gy = (l02 + 2.0 * l12 + l22) - (l00 + 2.0 * l10 + l20);
            float edge = length(float2(gx, gy));
            float cut = mix(0.08, 0.95, threshold);
            float line = clamp(smoothstep(cut, cut + 0.35, edge) * strength, 0.0, 1.0);
            // Ink edges can spill onto transparent layer pixels so a layer
            // outline draws around the art, not only inside it.
            float lineAlpha = max(alpha, line);
            outRgb = mix(rgb, ink * lineAlpha, line);
            outA = lineAlpha;
        } else if (p.kind == 1u) {
            // Cel posterize: hard color bands with a shadow tint.
            float bands = 2.0 + floor(density * 10.0);
            float3 un = rgb / max(alpha, 0.0001);
            float gain = 1.0 + (threshold - 0.5) * 0.9;
            float3 adj = clamp((un - 0.5) * gain + 0.5 + (threshold - 0.5) * 0.25, 0.0, 1.0);
            float3 q = floor(adj * bands + 0.5) / bands;
            float l = luma(q);
            float shadow = saturate(1.0 - l * 1.8) * 0.35;
            q = mix(q, ink, shadow * strength);
            outRgb = mix(rgb, q * alpha, strength);
        } else if (p.kind == 2u) {
            // Bloom: threshold bright pixels, blur in a disc, screen-blend back.
            float radius = clamp(1.0 + density * min(p.width, p.height) * 0.025, 1.0, 10.0);
            int ir = int(radius);
            float3 accum = float3(0.0);
            float total = 0.0;
            float sigma = max(radius * radius * 0.35, 0.5);
            for (int dy = -ir; dy <= ir; dy++) {
                for (int dx = -ir; dx <= ir; dx++) {
                    float w = exp(-float(dx * dx + dy * dy) / (2.0 * sigma));
                    float4 s = readTex(src, ip + int2(dx, dy), size);
                    float l = luma(s.rgb / max(s.a, 0.0001));
                    float bright = smoothstep(threshold, min(threshold + 0.25, 1.0), l);
                    accum += s.rgb * w * bright;
                    total += w;
                }
            }
            float3 glow = (accum / max(total, 0.0001)) * 2.5 * ink * strength;
            float glowAlpha = clamp(max(glow.r, max(glow.g, glow.b)), 0.0, 1.0);
            outRgb = clamp(rgb + glow * (1.0 - rgb), float3(0.0), float3(1.0));
            outA = max(alpha, glowAlpha);
            outRgb = min(outRgb, float3(outA));
        } else if (p.kind == 3u) {
            // Chromatic aberration: split R/B radially, rotated by direction.
            float2 centered = (uv - 0.5) * 2.0;
            float2 splitDir = rotation(p.direction) * centered;
            float inner = threshold * 0.8;
            float radial = smoothstep(inner, inner + 0.25, length(centered));
            float amount = (0.004 + density * 0.03) * strength * radial;
            float2 off = splitDir * amount * 0.5;
            float4 rS = sampleBilinear(src, uv + off, size);
            float4 bS = sampleBilinear(src, uv - off, size);
            outRgb = float3(rS.r, c.g, bS.b);
            outA = max(alpha, max(rS.a, bS.a));
        } else if (p.kind == 4u) {
            // Radial speed lines converging on the frame center.
            float2 d = uv - 0.5;
            float aspect = p.width / max(p.height, 1.0);
            float2 da = float2(d.x * aspect, d.y);
            float radius = length(da);
            float ang = atan2(da.y, da.x) + p.direction * 0.01745329252;
            float sectors = 18.0 + floor(density * 72.0);
            float inner = mix(0.08, 0.62, threshold);
            float t = (ang / 6.28318530718) * sectors;
            float idx = floor(t) + 10000.0;
            float f = fract(t);
            float h1 = hash21(float2(idx, 3.7));
            float h2 = hash21(float2(idx, 11.3 + float(p.frame % 7) * 0.13));
            float wedge = 0.06 + 0.16 * density;
            float lineMask = smoothstep(wedge, wedge * 0.35, min(f, 1.0 - f));
            float start = inner + h1 * 0.28;
            float radialMask = smoothstep(start, start + 0.06, radius);
            float lineStrength = clamp(
                lineMask * radialMask * (0.45 + 0.55 * h2) * strength, 0.0, 1.0);
            // Speed lines draw their own alpha so they also show on a
            // transparent layer (e.g. a focus-lines layer).
            float lineAlpha = max(alpha, lineStrength);
            outRgb = mix(rgb, ink * lineAlpha, lineStrength);
            outA = lineAlpha;
        } else if (p.kind == 5u) {
            // Film grain: deterministic per-frame cell noise.
            float cell = 1.0 + floor(density * 3.0);
            int2 cellPos = int2(floor(float2(gid) / cell));
            float h = hash21(float2(cellPos) + float2(float(p.frame) * 17.0, float(p.frame) * 9.0));
            float n = h * 2.0 - 1.0;
            float bias = (threshold - 0.5) * 0.5;
            float g = n * strength * 0.35 + bias * strength * 0.1;
            float3 tinted = mix(float3(g), float3(g) * ink, 0.35);
            outRgb = clamp(rgb + tinted * alpha, float3(0.0), float3(alpha));
        } else if (p.kind == 6u) {
            // Halftone screentone: rotated dots in dark areas.
            float3 un = rgb / max(alpha, 0.0001);
            float darkness = 1.0 - luma(un);
            float intensity = clamp(
                (darkness - threshold) / max(1.0 - threshold, 0.0001), 0.0, 1.0);
            float2 centered = (uv - 0.5) * float2(p.width, p.height);
            float cells = 14.0 + floor(density * 80.0);
            float2 scaled = (rotation(p.direction) * centered)
                / min(p.width, p.height) * cells;
            float2 local = fract(scaled) - 0.5;
            float dist = length(local);
            float radius = 0.48 * sqrt(intensity);
            float dotMask = 1.0 - smoothstep(radius - 0.08, radius + 0.04, dist);
            float amount = dotMask * step(0.001, intensity) * strength;
            outRgb = mix(rgb, ink * alpha, clamp(amount, 0.0, 1.0));
        }

        outRgb = clamp(outRgb, float3(0.0), float3(max(outA, 0.0)));
        dst.write(float4(outRgb, outA), gid);
    }
    """#
}
#endif
