import Foundation

/// A ready-made custom shader: the source is copied into the scene, so it can
/// be edited there without changing the original.
public struct TwoDShaderTemplate: Sendable, Identifiable {
    public var id: String
    public var name: String
    public var summary: String
    public var parameters: TwoDShaderParameters
    /// Library texture the shader starts with.
    public var texture: String?
    public var source: String

    public func makeEntry() -> TwoDShaderEntry {
        TwoDShaderEntry(
            kind: .custom, parameters: parameters, name: name, source: source, texture: texture)
    }

    public static func named(_ raw: String) -> TwoDShaderTemplate? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "-", with: "_")
        return all.first { $0.id == key || $0.name.lowercased() == raw.lowercased() }
    }

    /// What a shader can use, shown in the editor and to AI tools.
    public static let reference = """
        Write one function in Metal:
        float4 shade(ShaderInput in, Canvas canvas)
        It runs for every pixel and returns the new color: red, green, blue and alpha, each 0 to 1. The Strength slider blends the result with the art.

        in.color      the art here (rgba)
        in.uv         position, 0 to 1 from the top left
        in.pixel      position in pixels
        in.size       picture size in pixels
        in.time       seconds from frame 0
        in.frame      frame number
        in.threshold  slider, 0 to 1
        in.density    slider, 0 to 1
        in.direction  slider, in degrees
        in.tint       the chosen color (rgb)
        in.strength   slider, 0 to 1

        In a 3D scene in.is3D is true and these are filled in (zero in 2D):
        in.hit        false where only the backdrop shows
        in.world      the place in the scene; y is up
        in.normal     the way the surface faces
        in.distance   how far it is from the camera
        in.view       direction from the camera
        in.eye        where the camera is
        in.low        height of the bottom of the scene
        in.high       height of the top of the scene
        in.pixelSize  size of one pixel at that distance

        canvas.art(uv)       the art somewhere else
        canvas.texture(uv)   the chosen texture; it repeats
        canvas.normal(uv)    its surface direction
        canvas.surface(uv)   x shade, y roughness, z height
        canvas.sky(dir)      Kestrel sky, y is up. Threshold sets clouds, Density the sun's height, Direction its side
        canvas.wave(p)       Kestrel water at p: .normal and .crest
        canvas.world(uv)     3D: the place in the scene shown there
        canvas.distance(uv)  3D: how far it is from the camera
        canvas.screen(place) 3D: where a place shows: xy is uv, z its distance (negative behind the camera)
        canvas.texture(uv, pixels)  the texture when one repeat is that many pixels wide; canvas.normal and canvas.surface too

        Kestrel functions: skyFbm(float3) and skyValueNoise(float3) for noise, foamNet(p, time), srgbToLinear, linearToSrgb, kestrelTonemap(color, exposure), applyPostGrade(color, contrast, saturation, tint).
        """

    public static let starter = TwoDShaderTemplate(
        id: "custom", name: "My Shader",
        summary: "A new shader to write yourself.",
        parameters: TwoDShaderParameters(
            strength: 1, threshold: 0.5, color: Vec4(1, 0.55, 0.3, 1), direction: 0, density: 0.5),
        source: """
            // Colors the art with a slow wave of the chosen color.
            float4 shade(ShaderInput in, Canvas canvas) {
                float4 art = in.color;
                float wave = 0.5 + 0.5 * sin(in.uv.x * mix(2.0, 40.0, in.density) + in.time * 2.0);
                art.rgb = mix(art.rgb, in.tint, wave * in.threshold);
                return art;
            }
            """)

    public static let kestrel: [TwoDShaderTemplate] = [
        TwoDShaderTemplate(
            id: "kestrel_sky", name: "Kestrel Sky",
            summary: "Fills the art with a sky and moving clouds, so put it on a background layer. In 3D it goes behind the scene; put it before water. Threshold sets the clouds, density the sun's height, direction the sun's side.",
            parameters: TwoDShaderParameters(
                strength: 1, threshold: 0.45, color: Vec4(1, 1, 1, 1), direction: 60, density: 0.5),
            source: """
                // The horizon sits at the bottom edge of the picture.
                float4 shade(ShaderInput in, Canvas canvas) {
                    if (in.is3D) {
                        // Behind the scene, in the direction the camera looks.
                        if (in.hit) { return in.color; }
                        float3 dir = normalize(float3(in.view.x, max(in.view.y, 0.002), in.view.z));
                        return float4(linearToSrgb(kestrelTonemap(canvas.sky(dir), 1.0)) * in.tint, 1.0);
                    }
                    float across = (in.uv.x - 0.5) * in.size.x / in.size.y;
                    float up = max(1.0 - in.uv.y, 0.002);
                    float3 color = canvas.sky(normalize(float3(across, up * 0.9, -1.0)));
                    color = linearToSrgb(kestrelTonemap(color, 1.0)) * in.tint;
                    return float4(color, in.color.a);
                }
                """),
        TwoDShaderTemplate(
            id: "kestrel_water", name: "Kestrel Water",
            summary: "Floods the bottom of the picture with water that reflects the art above it. In 3D it floods the scene itself. Threshold sets the waterline, density the wave size, color the water.",
            parameters: TwoDShaderParameters(
                strength: 1, threshold: 0.6, color: Vec4(0.08, 0.32, 0.42, 1), direction: 0, density: 0.4),
            source: """
                float4 shade(ShaderInput in, Canvas canvas) {
                    if (in.is3D) {
                        // A flat sheet of water through the scene, up to half its height.
                        float tall = max(in.high - in.low, 0.01);
                        float level = in.low + tall * 0.5 * (1.0 - in.threshold);
                        if (in.eye.y <= level) {
                            float murky = 1.0 - exp(-in.distance / tall);
                            return float4(mix(in.color.rgb, in.tint, in.hit ? murky : 1.0), 1.0);
                        }
                        if (in.view.y >= -0.0001) { return in.color; }
                        float reach = (level - in.eye.y) / in.view.y;
                        if (in.hit && in.distance <= reach) { return in.color; }
                        float3 spot = in.eye + in.view * reach;
                        float2 place = spot.xz / (tall * mix(0.08, 0.8, in.density));
                        float turn = in.direction * M_PI_F / 180.0;
                        place = float2(place.x * cos(turn) - place.y * sin(turn),
                                       place.x * sin(turn) + place.y * cos(turn));
                        WaveResult wave = canvas.wave(place);
                        // Far waves are smaller than a pixel, so they flatten out.
                        float calm = saturate(reach / (tall * 25.0));
                        float3 normal = normalize(mix(wave.normal, float3(0.0, 1.0, 0.0), 0.35 + 0.65 * calm));
                        // What is under the water, bent and tinted by its depth.
                        float deep = in.hit ? in.distance - reach : tall * 10.0;
                        float2 bend = normal.xz * 0.05 * saturate(deep / tall * 4.0);
                        if (canvas.distance(in.uv + bend) < reach) { bend = float2(0.0); }
                        float3 under = mix(canvas.art(in.uv + bend).rgb, in.tint, 1.0 - exp(-deep * 2.5 / tall));
                        // What the water mirrors: the scene where the picture shows it, else the sky.
                        float3 away = reflect(in.view, normal);
                        away = normalize(float3(away.x, max(away.y, 0.02), away.z));
                        float3 mirror = linearToSrgb(kestrelTonemap(canvas.sky(away), 1.0));
                        float walked = tall * 0.01, stride = tall * 0.02;
                        for (int i = 0; i < 40; ++i) {
                            walked += stride;
                            float3 seen = canvas.screen(spot + away * walked);
                            if (seen.z <= 0.0 || any(seen.xy < 0.0) || any(seen.xy > 1.0)) { break; }
                            float behind = seen.z - canvas.distance(seen.xy);
                            if (behind > 0.0 && behind < stride * 2.0 + tall * 0.02) {
                                mirror = canvas.art(seen.xy).rgb;
                                break;
                            }
                            stride *= 1.09;
                        }
                        float glance = 0.04 + 0.96 * pow(1.0 - saturate(dot(-in.view, normal)), 4.0);
                        float3 water = mix(under, mirror, saturate(glance));
                        // Foam where the water meets things, and on steep waves.
                        float edge = in.hit ? 1.0 - smoothstep(0.0, tall * 0.05, deep) : 0.0;
                        float foam = foamNet(place * 1.6, in.time) * max(edge, smoothstep(0.3, 0.7, wave.crest) * (1.0 - calm));
                        return float4(mix(water, float3(0.93, 0.97, 1.0), saturate(foam) * 0.8), 1.0);
                    }
                    float line = in.threshold;
                    if (in.uv.y <= line) { return in.color; }
                    float below = in.uv.y - line;
                    // Lay the water flat: far away at the waterline, close at the bottom.
                    float away = 0.35 / (below + 0.02);
                    float2 place = float2((in.uv.x - 0.5) * in.size.x / in.size.y * away, away);
                    float turn = in.direction * M_PI_F / 180.0;
                    place = float2(place.x * cos(turn) - place.y * sin(turn),
                                   place.x * sin(turn) + place.y * cos(turn));
                    place *= mix(6.0, 0.8, in.density);
                    WaveResult wave = canvas.wave(place);
                    // Mirror the art and bend it with the waves.
                    float2 mirror = float2(in.uv.x, line - below) + wave.normal.xz * float2(0.10, 0.22) * saturate(below * 5.0);
                    float4 reflection = canvas.art(float2(mirror.x, min(mirror.y, line - 0.002)));
                    float3 water = mix(in.tint, in.tint * 0.45, saturate(below / max(1.0 - line, 0.01)));
                    float shine = mix(0.75, 0.3, saturate(below * 2.0)) * reflection.a;
                    water = mix(water, reflection.rgb, shine);
                    // Waves facing the light are brighter.
                    water *= 1.0 + dot(wave.normal.xz, float2(0.5, 0.9)) * saturate(below * 6.0);
                    float foam = foamNet(place * 1.6, in.time) * smoothstep(0.2, 0.6, wave.crest);
                    water = mix(water, float3(0.93, 0.97, 1.0), foam * 0.8);
                    return float4(water, 1.0);
                }
                """),
        TwoDShaderTemplate(
            id: "kestrel_underwater", name: "Kestrel Underwater",
            summary: "Sinks the art under water: it sways, fades into the deep and light ripples over it. In 3D far things fade most. Threshold sets the ripples, density how murky it is, color the water.",
            parameters: TwoDShaderParameters(
                strength: 1, threshold: 0.5, color: Vec4(0.05, 0.38, 0.5, 1), direction: 0, density: 0.5),
            source: """
                float4 shade(ShaderInput in, Canvas canvas) {
                    if (in.is3D) {
                        // Things sink into the murk with distance, and light ripples on top of them.
                        float tall = max(in.high - in.low, 0.01);
                        float2 wobble = canvas.wave(in.uv * 3.0).normal.xz * 0.008;
                        float3 color = srgbToLinear(canvas.art(in.uv + wobble).rgb);
                        float3 deep = srgbToLinear(in.tint) * mix(0.5, 1.3, saturate(in.view.y + 0.5));
                        if (!in.hit) { return float4(linearToSrgb(saturate(mix(color, deep, saturate(in.density * 4.0)))), 1.0); }
                        float murk = 1.0 - exp(-in.distance / tall * in.density * 0.7);
                        color *= mix(float3(1.0), float3(0.35, 0.85, 1.0), in.density);
                        float2 bent = in.world.xz / tall * 6.0;
                        float light = foamNet(bent, in.time * 1.6) * foamNet(bent * 0.63 + 4.0, in.time * 1.1);
                        color += color * light * saturate(in.normal.y) * in.threshold * 6.0;
                        return float4(linearToSrgb(saturate(mix(color, deep, murk))), 1.0);
                    }
                    float2 place = in.uv * float2(in.size.x / in.size.y, 1.0);
                    float2 sway = canvas.wave(place * 3.0).normal.xz * 0.02;
                    float4 art = canvas.art(in.uv + sway);
                    float3 color = srgbToLinear(art.rgb);
                    float3 deep = srgbToLinear(in.tint);
                    // Water takes the red out first.
                    float murk = in.density * mix(0.35, 0.95, in.uv.y);
                    color = mix(color * mix(float3(1.0), float3(0.35, 0.85, 1.0), in.density), deep * mix(1.4, 0.4, in.uv.y), murk);
                    float2 bent = place * 9.0 + sway * 60.0;
                    float light = foamNet(bent, in.time * 1.6) * foamNet(bent * 0.63 + 4.0, in.time * 1.1);
                    color += light * in.threshold * float3(0.5, 0.8, 0.75) * (1.0 - in.uv.y * 0.7);
                    return float4(linearToSrgb(saturate(color)), art.a);
                }
                """),
        TwoDShaderTemplate(
            id: "kestrel_snow", name: "Kestrel Snow",
            summary: "Settles snow on top of the shapes in a layer; in 2D it needs a layer, not the whole frame. In 3D it lies on everything that faces up. Threshold sets how uneven it is, density how deep, color the snow.",
            parameters: TwoDShaderParameters(
                strength: 1, threshold: 0.6, color: Vec4(0.93, 0.96, 1, 1), direction: 0, density: 0.35),
            source: """
                float4 shade(ShaderInput in, Canvas canvas) {
                    if (in.is3D) {
                        // Snow lies on every surface that faces up.
                        if (!in.hit) { return in.color; }
                        float tall = max(in.high - in.low, 0.01);
                        float uneven = skyFbm(in.world / tall * 9.0) - 0.45;
                        float facing = in.normal.y + uneven * in.threshold * 1.2;
                        float slope = mix(0.98, 0.15, in.density);
                        float cover = smoothstep(slope - 0.06, slope + 0.06, facing);
                        // Keep the shadows that fall on it.
                        float shade = mix(0.5, 1.0, smoothstep(0.02, 0.45, dot(in.color.rgb, float3(0.3, 0.6, 0.1))));
                        float3 snow = in.tint * mix(float3(0.72, 0.82, 0.95), float3(1.0), shade) * shade;
                        return float4(mix(in.color.rgb, saturate(snow), cover), 1.0);
                    }
                    float4 art = in.color;
                    if (art.a < 0.01) { return art; }
                    // How far up is the top of this shape?
                    float deepest = mix(0.01, 0.16, in.density);
                    float2 place = in.pixel / in.size.y;
                    float uneven = skyFbm(float3(place * 14.0, 3.0));
                    float depth = deepest * mix(1.0, uneven * 1.8, in.threshold);
                    float top = deepest * 2.0;
                    for (int i = 1; i <= 48; ++i) {
                        float up = deepest * 2.0 * float(i) / 48.0;
                        float2 above = in.uv - float2(0.0, up);
                        if (above.y < 0.0) { break; }
                        if (canvas.art(above).a < 0.5) { top = up; break; }
                    }
                    float cover = 1.0 - smoothstep(depth * 0.88, depth, top);
                    // Blue shade at the bottom of the snow, and a few glints.
                    float3 snow = in.tint * mix(float3(1.0), float3(0.72, 0.82, 0.95), saturate(top / max(depth, 0.001)));
                    float glint = step(0.985, skyHash31(float3(floor(in.pixel / 2.0), 1.0)));
                    snow += glint * 0.15 * (0.5 + 0.5 * sin(in.time * 3.0 + in.pixel.x));
                    return float4(mix(art.rgb, saturate(snow), cover), art.a);
                }
                """),
        TwoDShaderTemplate(
            id: "kestrel_film", name: "Kestrel Film Grade",
            summary: "Kestrel's filmic finish. Density sets the exposure, threshold the contrast, direction the saturation, color tints the picture.",
            parameters: TwoDShaderParameters(
                strength: 1, threshold: 0.5, color: Vec4(1, 0.98, 0.94, 1), direction: 0, density: 0.5),
            source: """
                float4 shade(ShaderInput in, Canvas canvas) {
                    float3 light = srgbToLinear(in.color.rgb);
                    float3 color = linearToSrgb(kestrelTonemap(light, exp2(in.density * 4.0 - 0.9)));
                    color = applyPostGrade(color, mix(0.7, 1.4, in.threshold), 1.0 + in.direction / 180.0, in.tint);
                    return float4(color, in.color.a);
                }
                """),
        TwoDShaderTemplate(
            id: "kestrel_texture", name: "Kestrel Texture",
            summary: "Puts a library texture on the art, such as denim on trousers or brick on a wall. In 3D it covers the whole scene; use a material to texture one object. Density sets its size, threshold how bumpy it looks, direction turns it.",
            parameters: TwoDShaderParameters(
                strength: 1, threshold: 0.5, color: Vec4(1, 1, 1, 1), direction: 0, density: 0.75),
            texture: "gingham_check",
            source: """
                float4 shade(ShaderInput in, Canvas canvas) {
                    if (in.is3D) {
                        // Wrapped around the scene from three sides, so it sits on the surfaces.
                        if (!in.hit) { return in.color; }
                        float size = max(in.high - in.low, 0.01) * mix(0.04, 0.6, in.density);
                        float angle = in.direction * M_PI_F / 180.0;
                        float2x2 spin = float2x2(cos(angle), sin(angle), -sin(angle), cos(angle));
                        float2 sides[3] = {
                            spin * float2(in.world.z, -in.world.y) / size,
                            spin * float2(in.world.x, in.world.z) / size,
                            spin * float2(in.world.x, -in.world.y) / size };
                        float3 weight = pow(abs(in.normal), 6.0);
                        weight /= weight.x + weight.y + weight.z;
                        float pixels = size / max(in.pixelSize, 0.00001);
                        float3 cover = float3(0.0);
                        for (int i = 0; i < 3; ++i) {
                            if (weight[i] < 0.01) { continue; }
                            float light = dot(canvas.normal(sides[i], pixels), normalize(float3(-0.5, 0.6, 0.75))) / 0.69;
                            cover += canvas.texture(sides[i], pixels).rgb * mix(1.0, light, in.threshold) * weight[i];
                        }
                        return float4(saturate(cover * in.tint * in.color.rgb), 1.0);
                    }
                    float turn = in.direction * M_PI_F / 180.0;
                    float2 place = in.pixel / in.size.y * mix(7.0, 0.5, in.density);
                    place = float2(place.x * cos(turn) - place.y * sin(turn),
                                   place.x * sin(turn) + place.y * cos(turn));
                    float3 cloth = canvas.texture(place).rgb * in.tint;
                    // Light from the top left shows the bumps.
                    float3 bump = canvas.normal(place);
                    float flat_light = 0.7;
                    float light = dot(bump, normalize(float3(-0.5, 0.6, 0.75)));
                    cloth *= mix(1.0, light / flat_light, in.threshold);
                    // Keep the art's own shading.
                    return float4(saturate(cloth * in.color.rgb), in.color.a);
                }
                """),
    ]

    public static let all: [TwoDShaderTemplate] = kestrel + [starter]
}

public extension TwoDShaderEntry {
    static let maximumSourceLength = 60_000

    var displayName: String {
        kind == .custom && !name.isEmpty ? name : kind.displayName
    }

    var summary: String {
        guard kind == .custom else { return kind.summary }
        return TwoDShaderTemplate.all.first { $0.name == name }?.summary ?? kind.summary
    }

    /// Picks a library texture and its usual color; an empty id clears it.
    mutating func setTexture(_ id: String) {
        let found = TextureLibrary.shared.texture(named: id)
        guard found?.id != texture else { return }
        // The last texture's own color goes with it; a chosen color stays.
        let last = texture.flatMap { TextureLibrary.shared.texture(named: $0) }
        if let found {
            parameters.color = found.displayTint
        } else if parameters.color == last?.displayTint {
            parameters.color = Vec4(1, 1, 1, 1)
        }
        texture = found?.id
    }

    /// Why `source` can never run, or nil. Compile errors need a Mac.
    static func sourceProblem(_ source: String) -> String? {
        if source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "The shader has no code."
        }
        if source.utf8.count > maximumSourceLength {
            return "The shader is too long (\(maximumSourceLength) characters at most)."
        }
        // Scenes come from other people too, so a shader may not read files.
        let joined = source.replacingOccurrences(of: "\\\r\n", with: "")
            .replacingOccurrences(of: "\\\n", with: "")
        if joined.range(
            of: #"(#|%:|\?\?=)(\s|/\*.*?\*/)*(include|import|embed|pragma)"#, options: .regularExpression) != nil
            || joined.contains("__has_include") {
            return "Shaders cannot use #include, #import or #pragma. The Kestrel functions are already there."
        }
        return nil
    }
}
