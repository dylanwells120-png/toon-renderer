import Foundation

/// Look of the renderer.
///
/// - `.clay` is the SAKERTON claymation look: matte hand-sculpted clay with
///   soft subsurface feel, warm film lighting, soft shadows and depth of field.
/// - `.toon` is the original cel-shaded look with flat light bands, a hard rim
///   light and inverted-hull ink outlines. It is kept so nothing is lost.
/// - `.realistic` lights the scene with the Kestrel engine's shaders: metal
///   and rough surfaces, a real sky with moving clouds, and a filmic finish.
/// - `.film` aims for a computer-animated feature: large soft key, fill and rim
///   lights, light under the skin, rounded models, lens blur, glow and a film
///   curve. It uses the light, color and focus fields of `ClayStyle`.
public enum RenderStyle: String, CaseIterable, Sendable, Codable {
    case clay
    case toon
    case realistic
    case film
}

/// The sky of the realistic look.
public struct SkyStyle: Equatable, Sendable, Codable {
    /// Draws the sky behind the scene. It lights the scene either way.
    public var isVisible: Bool
    /// 0 = clear, 1 = overcast.
    public var cloudCoverage: Float
    /// Drift speed, 0...0.5.
    public var cloudSpeed: Float
    /// 1 = crisp mountain air, 10 = hazy.
    public var haze: Float

    public init(
        isVisible: Bool = true, cloudCoverage: Float = 0.45, cloudSpeed: Float = 0.02, haze: Float = 2.2
    ) {
        self.isVisible = isVisible
        self.cloudCoverage = cloudCoverage
        self.cloudSpeed = cloudSpeed
        self.haze = haze
    }
}

/// Art direction knobs for the toon look.
public struct ToonStyle: Equatable, Sendable, Codable {
    /// How far the outline hull is pushed out, in world units.
    public var outlineWidth: Float
    /// Strength of the rim light (0 turns it off).
    public var rimStrength: Float
    /// Rim sharpness; bigger values keep the rim thinner.
    public var rimPower: Float
    /// Unit vector that points from the scene toward the key light.
    public var lightDirection: Vec3

    public init(
        outlineWidth: Float = 0.018,
        rimStrength: Float = 0.30,
        rimPower: Float = 2.5,
        lightDirection: Vec3 = Vec3(-0.45, 0.8, 0.55).normalized()
    ) {
        self.outlineWidth = outlineWidth
        self.rimStrength = rimStrength
        self.rimPower = rimPower
        self.lightDirection = lightDirection.normalized()
    }
}

/// Art direction knobs for the claymation look.
///
/// The defaults follow SAKERTON's `MAT_Sakerton_Clay` (Principled BSDF:
/// roughness 0.62, subsurface weight 0.12, specular IOR level 0.35, subtle
/// fingerprint bump) and the film's warm practical lighting (2700K key,
/// cool dusk fill, soft shadows, shallow macro depth of field).
public struct ClayStyle: Equatable, Sendable, Codable {
    /// Multiplies each material's roughness (glTF `roughnessFactor`).
    public var roughnessScale: Float
    /// Subsurface weight: 0.10...0.14 in the film. 0 turns it off.
    public var subsurfaceWeight: Float
    /// Warm color of the light that scatters just under the clay surface.
    public var subsurfaceColor: Vec3
    /// Broad, soft sheen strength (0.35 in the film; never glossy plastic).
    public var specular: Float
    /// Strength of the hand-sculpted bump (fingerprints + tool marks).
    public var bumpStrength: Float
    /// Fingerprint ring frequency (Blender Wave scale 42 in the film).
    public var fingerprintScale: Float
    /// Tool-mark noise frequency (Blender Noise scale 18 in the film).
    public var toolMarkScale: Float
    /// Warm key light color (2700K tungsten practical).
    public var keyColor: Vec3
    public var keyIntensity: Float
    /// Cool fill from above (dusk sky through the skylight).
    public var skyColor: Vec3
    /// Warm bounce from below (wood floor and workbench).
    public var groundColor: Vec3
    public var ambientIntensity: Float
    /// Unit vector that points from the scene toward the key light.
    public var lightDirection: Vec3
    /// How dark shadows get (0 = no shadows, 1 = black).
    public var shadowStrength: Float
    /// Shadow filter radius in shadow-map texels. Bigger is softer.
    public var shadowSoftness: Float
    /// Exposure multiplier applied before the film grade.
    public var exposure: Float
    /// Warm film tint (0 = neutral, 1 = strong warm grade).
    public var warmTint: Float
    /// Corner darkening (0 = none, 1 = strong).
    public var vignette: Float
    /// Largest depth-of-field blur radius, as a fraction of image height.
    public var dofMaxRadius: Float

    public init(
        roughnessScale: Float = 1.0,
        subsurfaceWeight: Float = 0.12,
        subsurfaceColor: Vec3 = Vec3(1.0, 0.42, 0.25),
        specular: Float = 0.35,
        bumpStrength: Float = 0.14,
        fingerprintScale: Float = 42.0,
        toolMarkScale: Float = 18.0,
        keyColor: Vec3 = Vec3(1.0, 0.86, 0.68),
        keyIntensity: Float = 1.15,
        skyColor: Vec3 = Vec3(0.42, 0.50, 0.62),
        groundColor: Vec3 = Vec3(0.32, 0.24, 0.18),
        ambientIntensity: Float = 0.42,
        lightDirection: Vec3 = Vec3(-0.45, 0.8, 0.55).normalized(),
        shadowStrength: Float = 0.72,
        shadowSoftness: Float = 2.0,
        exposure: Float = 1.0,
        warmTint: Float = 0.35,
        vignette: Float = 0.28,
        dofMaxRadius: Float = 0.018
    ) {
        self.roughnessScale = roughnessScale
        self.subsurfaceWeight = subsurfaceWeight
        self.subsurfaceColor = subsurfaceColor
        self.specular = specular
        self.bumpStrength = bumpStrength
        self.fingerprintScale = fingerprintScale
        self.toolMarkScale = toolMarkScale
        self.keyColor = keyColor
        self.keyIntensity = keyIntensity
        self.skyColor = skyColor
        self.groundColor = groundColor
        self.ambientIntensity = ambientIntensity
        self.lightDirection = lightDirection.normalized()
        self.shadowStrength = shadowStrength
        self.shadowSoftness = shadowSoftness
        self.exposure = exposure
        self.warmTint = warmTint
        self.vignette = vignette
        self.dofMaxRadius = dofMaxRadius
    }
}

/// One point light passed to the renderer. `color` is already multiplied by
/// `intensity`.
public struct PointLightSetting: Equatable, Sendable, Codable {
    public var position: Vec3
    public var color: Vec3

    public init(position: Vec3, color: Vec3) {
        self.position = position
        self.color = color
    }
}

/// Everything the renderer needs to draw a scene in a chosen style.
public struct RenderSettings: Equatable, Sendable, Codable {
    public var mode: RenderStyle
    public var clay: ClayStyle
    public var toon: ToonStyle
    /// Up to four enabled point lights. The renderer uses the first four.
    public var pointLights: [PointLightSetting]
    public var sky: SkyStyle
    /// Seconds into the shot, for clouds and waves.
    public var time: Float
    /// Shader stack run over the finished frame. Index 0 runs first.
    public var shaders: [TwoDShaderEntry]
    /// Frame that seeds animated shaders such as film grain.
    public var shaderFrame: Int

    public init(
        mode: RenderStyle = .clay,
        clay: ClayStyle = ClayStyle(),
        toon: ToonStyle = ToonStyle(),
        pointLights: [PointLightSetting] = [],
        sky: SkyStyle = SkyStyle(),
        time: Float = 0,
        shaders: [TwoDShaderEntry] = [],
        shaderFrame: Int = 0
    ) {
        self.mode = mode
        self.clay = clay
        self.toon = toon
        self.pointLights = pointLights
        self.sky = sky
        self.time = time
        self.shaders = shaders
        self.shaderFrame = shaderFrame
    }

    /// Unit vector that points from the scene toward the key light.
    public var lightDirection: Vec3 {
        mode == .toon ? toon.lightDirection : clay.lightDirection
    }
}
