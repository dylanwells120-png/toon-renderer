#if canImport(Metal)
import Foundation
import Metal
import ToonCore

/// What the Metal compiler said about a custom shader.
public struct TwoDShaderProblem: Error, Equatable, Sendable {
    /// Line in the user's code, from 1.
    public var line: Int?
    public var message: String
}

/// Compiles and feeds the shaders people write in the shader editor.
enum CustomShaders {
    typealias Compiled = Result<MTLComputePipelineState, TwoDShaderProblem>

    private static let lock = NSLock()
    private nonisolated(unsafe) static var compiled: [String: Compiled] = [:]
    private nonisolated(unsafe) static var pictures: SurfaceTextureCache?

    static func compile(_ source: String, device: MTLDevice) -> Compiled {
        lock.lock()
        let known = compiled[source]
        lock.unlock()
        if let known { return known }
        let result = build(source, device: device)
        lock.lock()
        // Typing in the editor makes many versions; keep it bounded.
        if compiled.count >= 64 { compiled.removeAll() }
        compiled[source] = result
        lock.unlock()
        return result
    }

    private static func build(_ source: String, device: MTLDevice) -> Compiled {
        if let message = TwoDShaderEntry.sourceProblem(source) {
            return .failure(TwoDShaderProblem(line: nil, message: message))
        }
        do {
            let library = try device.makeLibrary(source: before + source + after, options: nil)
            guard let function = library.makeFunction(name: "toonCustomShader") else {
                return .failure(missingFunction)
            }
            return .success(try device.makeComputePipelineState(function: function))
        } catch {
            return .failure(problem(from: error.localizedDescription))
        }
    }

    private static let missingFunction = TwoDShaderProblem(
        line: nil, message: "Add this function: float4 shade(ShaderInput in, Canvas canvas). Check that every { has its }.")

    /// Finds the first error in the user's part of the code.
    static func problem(from log: String) -> TwoDShaderProblem {
        for line in log.split(separator: "\n") where line.hasPrefix("your_shader:") {
            let parts = line.split(separator: ":", maxSplits: 4).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 5, parts[3].hasSuffix("error") else { continue }
            return TwoDShaderProblem(line: Int(parts[1]), message: parts[4])
        }
        return missingFunction
    }

    static func bind(
        _ entry: TwoDShaderEntry, time: Float, device: MTLDevice,
        to encoder: MTLComputeCommandEncoder
    ) {
        var timing = SIMD4<Float>(time, 0, 0, 0)
        encoder.setBytes(&timing, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)

        let parameters = entry.parameters
        var frame = KestrelFrame()
        frame.params.w = time
        frame.skyParams1.y = parameters.threshold
        // From just under the horizon to nearly overhead.
        let height = (-4 + 84 * parameters.density) * Float.pi / 180
        let side = parameters.direction * Float.pi / 180
        frame.sunDirectionToSun = SIMD4(sin(side) * cos(height), sin(height), -cos(side) * cos(height), 0)
        encoder.setBytes(&frame, length: MemoryLayout<KestrelFrame>.stride, index: 2)

        let waves = KestrelWave.set(steepness: 0.7, time: time)
        encoder.setBytes(waves, length: MemoryLayout<KestrelWave>.stride * waves.count, index: 3)

        for (index, texture) in textures(entry.texture, device: device).enumerated() { encoder.setTexture(texture, index: 2 + index) }
    }

    /// Color, normal and surface pictures; a white square when there is none.
    /// Colors stay in display (sRGB) values, like the 2D art.
    private static func textures(_ id: String?, device: MTLDevice) -> [MTLTexture] {
        lock.lock()
        defer { lock.unlock() }
        if pictures == nil { pictures = try? SurfaceTextureCache(device: device) }
        guard let pictures else { return [] }
        pictures.beginFrame()
        let maps = id.flatMap { TextureLibrary.shared.surfaceMaps($0) }
        return [maps?.baseColor, maps?.normal, maps?.metallicRoughness].map { image in
            image.flatMap { pictures.texture(for: $0, isColor: false) } ?? pictures.white
        }
    }

    private static let before = """
    #include <metal_stdlib>
    using namespace metal;
    \(KestrelShaders.source)

    struct ToonParams {
        uint kind;
        float width, height, strength, threshold, density, direction, r, g, b, a;
        uint frame, pad;
    };

    struct ShaderInput {
        float4 color;
        float2 uv, pixel, size;
        float3 tint;
        float strength, threshold, density, direction, time, frame;
    };

    struct Canvas {
        texture2d<float> toonArt;
        texture2d<float> toonColor;
        texture2d<float> toonNormal;
        texture2d<float> toonSurface;
        constant FrameConstants* kestrel;
        constant WaterWaveGPU* waves;
        float toonHeight;

        float4 art(float2 uv) const {
            constexpr sampler s(filter::linear, address::clamp_to_edge);
            float4 c = toonArt.sample(s, uv, level(0));
            return float4(c.a > 0.0 ? c.rgb / c.a : float3(0.0), c.a);
        }
        float toonLevel() const {
            // A repeat is usually a fraction of the picture's height.
            return max(log2(float(toonColor.get_width()) * 4.0 / max(toonHeight, 1.0)), 0.0);
        }
        float4 texture(float2 uv) const {
            constexpr sampler s(filter::linear, mip_filter::linear, address::repeat);
            return toonColor.sample(s, uv, level(toonLevel()));
        }
        float3 normal(float2 uv) const {
            constexpr sampler s(filter::linear, mip_filter::linear, address::repeat);
            if (toonNormal.get_width() < 2) { return float3(0.0, 0.0, 1.0); }
            return normalize(toonNormal.sample(s, uv, level(toonLevel())).xyz * 2.0 - 1.0);
        }
        float3 surface(float2 uv) const {
            constexpr sampler s(filter::linear, mip_filter::linear, address::repeat);
            return toonSurface.sample(s, uv, level(toonLevel())).xyz;
        }
        float3 sky(float3 direction) const {
            return kestrelSky(normalize(direction), 2.0 / max(toonHeight, 1.0), *kestrel);
        }
        WaveResult wave(float2 place) const { return evaluateWaves(waves, place, 0.0); }
    };

    namespace toon_user {
    #line 1 "your_shader"

    """

    private static let after = """

    #line 1 "toon_studio"
    }

    kernel void toonCustomShader(texture2d<float> src [[texture(0)]],
                                 texture2d<float, access::write> dst [[texture(1)]],
                                 texture2d<float> colorMap [[texture(2)]],
                                 texture2d<float> normalMap [[texture(3)]],
                                 texture2d<float> surfaceMap [[texture(4)]],
                                 constant ToonParams& p [[buffer(0)]],
                                 constant float4& timing [[buffer(1)]],
                                 constant FrameConstants& kestrel [[buffer(2)]],
                                 constant WaterWaveGPU* waves [[buffer(3)]],
                                 uint2 gid [[thread_position_in_grid]]) {
        if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) { return; }
        Canvas canvas = {src, colorMap, normalMap, surfaceMap, &kestrel, waves, p.height};
        ShaderInput in;
        in.size = float2(p.width, p.height);
        in.pixel = float2(gid) + 0.5;
        in.uv = in.pixel / in.size;
        float4 before = src.read(gid);
        in.color = float4(before.a > 0.0 ? before.rgb / before.a : float3(0.0), before.a);
        in.tint = float3(p.r, p.g, p.b);
        in.strength = p.strength;
        in.threshold = p.threshold;
        in.density = p.density;
        in.direction = p.direction;
        in.time = timing.x;
        in.frame = float(p.frame);
        float4 shaded = toon_user::shade(in, canvas);
        // A NaN would spread through the shaders after this one.
        shaded = select(shaded, float4(0.0), isnan(shaded) || isinf(shaded));
        shaded = saturate(shaded);
        shaded.rgb *= shaded.a;
        dst.write(mix(before, shaded, p.strength), gid);
    }
    """
}
#endif
