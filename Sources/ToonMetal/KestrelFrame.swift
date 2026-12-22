#if canImport(Metal)
import Foundation
import ToonCore

/// Sky and sun values for Kestrel's shader code. Layout matches
/// `struct FrameConstants` in KestrelShaders.swift.
struct KestrelFrame {
    var cameraPosition = SIMD4<Float>(0, 0, 0, 0.05)
    var params = SIMD4<Float>.zero
    /// turbidity, rayleigh, mie, mie anisotropy
    var skyParams0 = SIMD4<Float>(2.2, 1, 1, 0.76)
    /// sun disk, cloud coverage, cloud density, cloud speed
    var skyParams1 = SIMD4<Float>(25, 0.45, 0.6, 0.02)
    /// exposure, unused, unused, cloud quality
    var skyParams2 = SIMD4<Float>(1, 1, 1, 3)
    /// cloud opacity, fluffiness, wind x, wind z
    var skyParams3 = SIMD4<Float>(0.85, 0.7, 0.5, 0.866)
    var sunDirectionToSun = SIMD4<Float>(0, 1, 0, 0)
    var skySunColorIlluminance = SIMD4<Float>(1, 1, 1, 4)
    var skyGrade0 = SIMD4<Float>(1, 1, 1, 0)
    var skyGrade1 = SIMD4<Float>(1, 1, 1, 0)

    init() {}

    /// The key light is the sun.
    init(settings: RenderSettings, eye: Vec3) {
        cameraPosition = SIMD4(eye.x, eye.y, eye.z, 0.05)
        params.w = settings.time
        skyParams0.x = min(max(settings.sky.haze, 1), 10)
        skyParams1.y = min(max(settings.sky.cloudCoverage, 0), 1)
        skyParams1.w = min(max(settings.sky.cloudSpeed, 0), 0.5)
        let sun = settings.lightDirection.normalized()
        sunDirectionToSun = SIMD4(sun.x, sun.y, sun.z, 0)
        let color = settings.clay.keyColor
        skySunColorIlluminance = SIMD4(color.x, color.y, color.z, settings.clay.keyIntensity * 3.5)
    }
}

/// One travelling wave. Layout matches `WaterWaveGPU` in KestrelShaders.swift.
struct KestrelWave {
    var shape: SIMD4<Float>
    var motion: SIMD4<Float>

    /// Kestrel's `buildOceanWaves` for a main wave one unit long, so the
    /// shader can scale it to any size.
    static func set(steepness: Float, windDegrees: Float = 35, time: Float) -> [KestrelWave] {
        let count = 16, longest: Float = 1.7, shortest: Float = 0.2
        let wind = windDegrees * .pi / 180
        var waves: [(direction: SIMD2<Float>, number: Float, amplitude: Float, speed: Float, phase: Float)] = []
        var energy: Float = 0
        for i in 0..<count {
            let ratio = longest * pow(shortest / longest, Float(i) / Float(count - 1))
            let turn = (0.5 + Float(i) * 0.61803399).truncatingRemainder(dividingBy: 1) * 2 - 1
            let spread = (16 + 54 * min(max(1 - ratio, 0), 1)) * .pi / 180
            let angle = wind + turn * spread
            let number = 2 * Float.pi / ratio
            let amplitude = ratio > 1 ? exp(-4 * (ratio - 1) * (ratio - 1)) : pow(ratio, 1.15)
            energy += 0.5 * amplitude * amplitude
            waves.append((
                SIMD2(cos(angle), sin(angle)), number, amplitude, sqrt(9.81 * number),
                (Float(i) * 2.39996323 * 1.7).truncatingRemainder(dividingBy: 2 * .pi)))
        }
        // Kestrel's default sea: 0.55 high for an 18 long wave.
        let scale = 0.55 / 18 * 0.4346 / sqrt(energy) * (0.4 + 1.6 * steepness)
        var reach = waves.map { $0.amplitude * scale * steepness * 1.6 }
        let squeeze = zip(waves, reach).reduce(Float(0)) { $0 + $1.0.number * $1.1 }
        let limit = min(steepness, 0.95)
        if squeeze > limit, squeeze > 0 { reach = reach.map { $0 * limit / squeeze } }
        return zip(waves, reach).map { wave, reach in
            // Slowed to look right on props and puddles as well as seas.
            let phase = Float((Double(wave.phase) - Double(wave.speed) * Double(time) * 0.35)
                .truncatingRemainder(dividingBy: 2 * .pi))
            return KestrelWave(
                shape: SIMD4(wave.direction.x, wave.direction.y, wave.number, wave.amplitude * scale),
                motion: SIMD4(reach, phase, phase, 2 * .pi / wave.number))
        }
    }
}
#endif
