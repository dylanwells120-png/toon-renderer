#if canImport(Metal)
import Foundation

/// Metal Shading Language source for the renderer.
///
/// It is compiled at runtime with `device.makeLibrary(source:options:)`, so
/// `swift build` works without Xcode's offline Metal compiler.
///
/// Two looks share the same vertex layout:
/// - clay: matte hand-sculpted clay (fingerprint + tool-mark bump, soft
///   subsurface scatter, warm key light, soft shadow map, depth of field).
/// - toon: the original cel shading with flat bands, hard rim and ink outlines.
///
/// Struct layouts here must match `GPUVertex`, `FrameUniforms` and
/// `ObjectUniforms` in MetalRenderer.swift.
enum ToonShaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    """ + KestrelShaders.source + #"""

    struct Vertex {
        float3 position;
        float3 normal;
        float2 uv;
        float3 rest;
        float3 restNormal;
    };

    struct FrameUniforms {
        float4x4 viewProjection;
        float4x4 lightViewProjection;
        float4 cameraPosition;      // xyz = eye, w = unused
        float4 lightDirection;      // xyz = unit vector TO the light, w = mode (0 clay, 1 toon)
        float4 shade;               // x = outline width, y = rim strength, z = rim power, w = shadow strength
        float4 clayA;               // x = roughness scale, y = subsurface weight, z = bump strength, w = fingerprint scale
        float4 clayB;               // x = key intensity, y = ambient intensity, z = shadow softness, w = exposure
        float4 clayC;               // x = warm tint, y = vignette, z = dof max radius, w = dof enabled
        float4 keyColor;            // rgb
        float4 skyColor;            // rgb
        float4 groundColor;         // rgb
        float4 subsurfaceColor;     // rgb
        float4 focus;               // x = focus distance, y = fstop, z = near, w = far
        float4 shadowParams;        // x = shadow texel size, y = tool-mark scale, z = specular, w = unused
        float4 viewport;            // x = width, y = height, z = 1/width, w = 1/height
        float4 pointPos0;           // xyz = point light position, w = 1 when active
        float4 pointPos1;
        float4 pointPos2;
        float4 pointPos3;
        float4 pointColor0;         // rgb = color * intensity
        float4 pointColor1;
        float4 pointColor2;
        float4 pointColor3;
    };

    struct ObjectUniforms {
        float4x4 model;
        float4x4 normalMatrix;      // inverse-transpose of model's upper-left 3x3
        float4 baseColor;           // linear RGBA from the glTF material
        float4 materialParams;      // x = roughness, y = metallic, z/w unused
        float4 emissive;            // rgb = linear emissive color
        float4 maps;                // 1 when the picture is there: x = base color, y = normal, z = roughness/metal, w = emissive
        float4 mapParams;           // x = normal strength, y = alpha cutoff, z/w unused
        float4 mapping;             // x = 1 for a library texture, y = repeats per unit, z = effect (1 snow, 2 water), w = effect amount
        float4 stretch;             // xyz = size of the model's axes in the world, w = effect size
    };

    // ------------------------------------------------------------------
    // Pictures wrapped around a model
    // ------------------------------------------------------------------

    struct SurfaceTextures {
        texture2d<float> baseColor [[texture(1)]];
        texture2d<float> normal [[texture(2)]];
        texture2d<float> metallicRoughness [[texture(3)]];
        texture2d<float> emissive [[texture(4)]];
        sampler wrap [[sampler(1)]];
    };

    // What a fragment knows about its place on the model.
    struct SurfacePoint {
        float3 world;
        float3 normal;              // unit, world space
        float2 uv;
        float3 rest;                // model space, before posing
        float3 restNormal;
    };

    struct Surface {
        float3 base;
        float3 normal;
        float roughness;
        float metallic;
        float occlusion;
        float3 emissive;
        float snow;                 // 0...1 cover
        float water;                // 1 = water surface
    };

    // Tilts N by a normal picture. The tangent frame comes from how the
    // position and uv change across the screen, so models need no tangents.
    float3 surface_tilt(float3 N, float3 dp1, float3 dp2, float2 duv1, float2 duv2, float3 texel)
    {
        float3 dp2perp = cross(dp2, N), dp1perp = cross(N, dp1);
        float3 T = dp2perp * duv1.x + dp1perp * duv2.x;
        float3 B = dp2perp * duv1.y + dp1perp * duv2.y;
        float longest = max(dot(T, T), dot(B, B));
        if (longest < 1e-20) { return N; }
        float scale = 1.0 / sqrt(longest);
        // v runs down the picture and green points up it.
        return normalize(T * scale * texel.x - B * scale * texel.y + N * max(texel.z, 0.05));
    }

    // Reads the material at a point: the model's pictures by uv, or a library
    // texture projected from three sides, then snow or water on top.
    Surface surface_sample(SurfacePoint p, constant ObjectUniforms &object, SurfaceTextures maps,
                           constant FrameConstants &kestrel, constant WaterWaveGPU *waves)
    {
        Surface s;
        s.base = object.baseColor.rgb;
        s.normal = p.normal;
        s.roughness = object.materialParams.x;
        s.metallic = object.materialParams.y;
        s.occlusion = 1.0;
        s.emissive = object.emissive.rgb;
        s.snow = 0.0;
        s.water = 0.0;

        if (object.mapping.x > 0.5) {
            float3 q = p.rest * object.stretch.xyz * object.mapping.y;
            float3 w = pow(abs(normalize(p.restNormal)), float3(4.0));
            w /= max(w.x + w.y + w.z, 1e-5);
            float2 ux = float2(q.z, -q.y), uy = q.xz, uz = float2(q.x, -q.y);
            if (object.maps.x > 0.5) {
                s.base *= maps.baseColor.sample(maps.wrap, ux).rgb * w.x
                    + maps.baseColor.sample(maps.wrap, uy).rgb * w.y
                    + maps.baseColor.sample(maps.wrap, uz).rgb * w.z;
            }
            if (object.maps.y > 0.5) {
                float2 tx = maps.normal.sample(maps.wrap, ux).xy * 2.0 - 1.0;
                float2 ty = maps.normal.sample(maps.wrap, uy).xy * 2.0 - 1.0;
                float2 tz = maps.normal.sample(maps.wrap, uz).xy * 2.0 - 1.0;
                float3 tilt = float3(0.0, tx.y, tx.x) * w.x + float3(ty.x, 0.0, -ty.y) * w.y
                    + float3(tz.x, tz.y, 0.0) * w.z;
                float3 turned = (object.model * float4(tilt / max(object.stretch.xyz, 1e-6), 0.0)).xyz;
                s.normal = normalize(s.normal + turned * object.mapParams.x);
            }
            if (object.maps.z > 0.5) {
                float2 arm = maps.metallicRoughness.sample(maps.wrap, ux).rg * w.x
                    + maps.metallicRoughness.sample(maps.wrap, uy).rg * w.y
                    + maps.metallicRoughness.sample(maps.wrap, uz).rg * w.z;
                s.occlusion = arm.x;
                s.roughness *= arm.y;
            }
        } else {
            float3 dp1 = dfdx(p.world), dp2 = dfdy(p.world);
            float2 duv1 = dfdx(p.uv), duv2 = dfdy(p.uv);
            if (object.maps.x > 0.5) {
                float4 texel = maps.baseColor.sample(maps.wrap, p.uv);
                if (texel.a * object.baseColor.a < object.mapParams.y) { discard_fragment(); }
                s.base *= texel.rgb;
            }
            if (object.maps.y > 0.5) {
                float3 texel = maps.normal.sample(maps.wrap, p.uv).xyz * 2.0 - 1.0;
                texel.xy *= object.mapParams.x;
                s.normal = surface_tilt(p.normal, dp1, dp2, duv1, duv2, texel);
            }
            if (object.maps.z > 0.5) {
                float2 texel = maps.metallicRoughness.sample(maps.wrap, p.uv).gb;
                s.roughness *= texel.x;
                s.metallic *= texel.y;
            }
            if (object.maps.w > 0.5) { s.emissive *= maps.emissive.sample(maps.wrap, p.uv).rgb; }
        }

        float amount = object.mapping.w;
        float size = object.stretch.w;
        if (object.mapping.z > 1.5) {
            // Kestrel water: two sizes of its travelling waves, and foam where
            // the crests pinch together.
            float2 xz = p.world.xz / size;
            float pixel = length(fwidth(xz));
            WaveResult big = evaluateWaves(waves, xz, max(pixel * 4.0, 1e-3));
            float2 turned = float2(xz.x * 0.8 - xz.y * 0.6, xz.x * 0.6 + xz.y * 0.8) * 3.7;
            WaveResult fine = evaluateWaves(waves, turned, max(pixel * 14.8, 1e-3));
            float flatness = saturate(p.normal.y);
            float3 waved = normalize(big.normal + float3(fine.normal.x, 0.0, fine.normal.z) * 0.5);
            s.normal = normalize(mix(p.normal, waved, flatness));
            float squeeze = big.crest + fine.crest * 0.35;
            float breaking = mix(0.95, 0.2, amount);
            float foam = smoothstep(breaking - 0.1, breaking + 0.35, squeeze);
            float net = max(foamNet(xz * 9.0, kestrel.params.w), foamNet(xz * 21.0 + 7.7, kestrel.params.w * 1.3) * 0.75);
            foam = saturate(foam * mix(net, 0.4, smoothstep(0.01, 0.05, pixel))) * flatness;
            s.base = mix(s.base, float3(0.86, 0.89, 0.91), foam);
            s.roughness = mix(0.09, 0.8, foam);
            s.metallic = 0.0;
            s.occlusion = 1.0;
            s.water = 1.0 - foam;
        } else if (object.mapping.z > 0.5) {
            // Kestrel snow: gathers where the surface faces up, with an
            // uneven border. More snow also holds on steeper parts.
            float slope = mix(8.0, 82.0, amount) * 0.01745329252;
            float mask = smoothstep(cos(slope + 0.105), cos(max(slope - 0.105, 0.0)), p.normal.y);
            float border = skyFbm(p.rest * object.stretch.xyz * 4.0 / size + float3(11.0, 3.0, 7.0));
            s.snow = saturate((0.75 + 0.5 * border) * mask * 1.25) * smoothstep(0.0, 0.1, amount);
            s.base = mix(s.base, pow(float3(0.86, 0.89, 0.93), float3(2.2)), s.snow);
            s.normal = normalize(mix(s.normal, p.normal, s.snow * 0.8));
            s.roughness = mix(s.roughness, 0.70, s.snow);
            s.metallic *= 1.0 - s.snow;
            s.emissive *= 1.0 - s.snow;
            s.occlusion = mix(s.occlusion, 1.0, s.snow);
        }
        return s;
    }

    // ------------------------------------------------------------------
    // Clay helpers: value noise, fbm, hand-sculpted height, shadow lookup
    // ------------------------------------------------------------------

    float clay_hash(float3 p) {
        p = fract(p * 0.1031);
        p += dot(p, p.yzx + 33.33);
        return fract((p.x + p.y) * p.z);
    }

    float clay_value_noise(float3 p) {
        float3 i = floor(p);
        float3 f = fract(p);
        f = f * f * (3.0 - 2.0 * f);
        float n000 = clay_hash(i + float3(0.0, 0.0, 0.0));
        float n100 = clay_hash(i + float3(1.0, 0.0, 0.0));
        float n010 = clay_hash(i + float3(0.0, 1.0, 0.0));
        float n110 = clay_hash(i + float3(1.0, 1.0, 0.0));
        float n001 = clay_hash(i + float3(0.0, 0.0, 1.0));
        float n101 = clay_hash(i + float3(1.0, 0.0, 1.0));
        float n011 = clay_hash(i + float3(0.0, 1.0, 1.0));
        float n111 = clay_hash(i + float3(1.0, 1.0, 1.0));
        float nx00 = mix(n000, n100, f.x);
        float nx10 = mix(n010, n110, f.x);
        float nx01 = mix(n001, n101, f.x);
        float nx11 = mix(n011, n111, f.x);
        float nxy0 = mix(nx00, nx10, f.y);
        float nxy1 = mix(nx01, nx11, f.y);
        return mix(nxy0, nxy1, f.z);
    }

    float clay_fbm(float3 p) {
        float sum = 0.0;
        float amp = 0.5;
        for (int i = 0; i < 3; i++) {
            sum += amp * clay_value_noise(p);
            p = p * 2.03 + float3(17.1, 3.7, 9.2);
            amp *= 0.5;
        }
        return sum;
    }

    // Hand-sculpted clay height: fine fingerprint rings warped by noise, plus
    // tool-mark fbm. Mirrors the film's Wave (rings) + Noise bump stack.
    float clay_height(float3 p, float fingerprintScale, float toolScale) {
        float warp = clay_fbm(p * toolScale * 0.35);
        float rings = sin((p.x * 0.9 + p.y * 0.6 + p.z * 0.8) * fingerprintScale + warp * 6.0);
        float prints = rings * 0.5 + 0.5;
        float tool = clay_fbm(p * toolScale);
        return prints * 0.55 + tool * 0.45;
    }

    float3 clay_bumped_normal(float3 N, float3 worldPos, float fingerprintScale, float toolScale, float strength) {
        float eps = 0.0035;
        float h0 = clay_height(worldPos, fingerprintScale, toolScale);
        float hx = clay_height(worldPos + float3(eps, 0.0, 0.0), fingerprintScale, toolScale);
        float hy = clay_height(worldPos + float3(0.0, eps, 0.0), fingerprintScale, toolScale);
        float hz = clay_height(worldPos + float3(0.0, 0.0, eps), fingerprintScale, toolScale);
        float3 grad = float3(hx - h0, hy - h0, hz - h0) / eps;
        grad -= N * dot(grad, N);
        return normalize(N - grad * strength * 0.006);
    }

    // Wrapped diffuse from up to four point lights with distance falloff.
    float3 point_light_sum(float3 N, float3 worldPos, constant FrameUniforms &frame) {
        float3 sum = float3(0.0);
        float3 positions[4] = { frame.pointPos0.xyz, frame.pointPos1.xyz, frame.pointPos2.xyz, frame.pointPos3.xyz };
        float3 colors[4] = { frame.pointColor0.rgb, frame.pointColor1.rgb, frame.pointColor2.rgb, frame.pointColor3.rgb };
        for (int i = 0; i < 4; i++) {
            float3 toLight = positions[i] - worldPos;
            float dist = length(toLight);
            if (dist > 1e-4) {
                float3 Lp = toLight / dist;
                float atten = 1.0 / (1.0 + 0.35 * dist + 0.15 * dist * dist);
                float ndl = saturate((dot(N, Lp) + 0.35) / 1.35);
                sum += colors[i] * ndl * atten;
            }
        }
        return sum;
    }

    float clay_shadow(float4 lightClip, float3 N, float3 L, depth2d<float> shadowMap, sampler shadowSampler, float texel, float softness) {
        float3 proj = lightClip.xyz / lightClip.w;
        float2 uv = float2(proj.x * 0.5 + 0.5, 0.5 - proj.y * 0.5);
        if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
            return 1.0;
        }
        float depth = proj.z;
        float bias = 0.0012 + 0.0028 * (1.0 - saturate(dot(N, L)));
        float sum = 0.0;
        float radius = max(softness, 0.5);
        for (int y = -1; y <= 1; y++) {
            for (int x = -1; x <= 1; x++) {
                float2 offset = float2(float(x), float(y)) * texel * radius;
                sum += shadowMap.sample_compare(shadowSampler, uv + offset, depth - bias);
            }
        }
        return sum / 9.0;
    }

    // ------------------------------------------------------------------
    // Clay pass: matte clay surface with soft subsurface feel
    // ------------------------------------------------------------------

    struct ClayVarying {
        float4 position [[position]];
        float3 worldPosition;
        float3 worldNormal;
        float4 baseColor;
        float4 materialParams;
        float4 emissive;
        float4 lightPosition;
        float viewDepth;
        float2 uv;
        float3 rest;
        float3 restNormal;
    };

    vertex ClayVarying clay_vertex(uint vertexID [[vertex_id]],
                                   constant Vertex *vertices [[buffer(0)]],
                                   constant FrameUniforms &frame [[buffer(1)]],
                                   constant ObjectUniforms &object [[buffer(2)]])
    {
        Vertex v = vertices[vertexID];
        float4 world = object.model * float4(v.position, 1.0);
        float4 clip = frame.viewProjection * world;
        ClayVarying out;
        out.position = clip;
        out.worldPosition = world.xyz;
        out.worldNormal = (object.normalMatrix * float4(v.normal, 0.0)).xyz;
        out.baseColor = object.baseColor;
        out.materialParams = object.materialParams;
        out.emissive = object.emissive;
        out.lightPosition = frame.lightViewProjection * world;
        out.viewDepth = clip.w;
        out.uv = v.uv;
        out.rest = v.rest;
        out.restNormal = v.restNormal;
        return out;
    }

    fragment float4 clay_fragment(ClayVarying v [[stage_in]],
                                  constant FrameUniforms &frame [[buffer(1)]],
                                  constant ObjectUniforms &object [[buffer(2)]],
                                  constant FrameConstants &kestrel [[buffer(3)]],
                                  constant WaterWaveGPU *waves [[buffer(4)]],
                                  SurfaceTextures maps,
                                  depth2d<float> shadowMap [[texture(0)]],
                                  sampler shadowSampler [[sampler(0)]])
    {
        float3 N = normalize(v.worldNormal);
        float3 V = normalize(frame.cameraPosition.xyz - v.worldPosition);
        if (dot(N, V) < 0.0) {
            N = -N;
        }

        Surface surface = surface_sample(
            SurfacePoint{v.worldPosition, N, v.uv, v.rest, v.restNormal}, object, maps, kestrel, waves);
        float rough = clamp(frame.clayA.x * surface.roughness, 0.05, 1.0);
        N = surface.normal;
        N = clay_bumped_normal(N, v.worldPosition, frame.clayA.w, frame.shadowParams.y, frame.clayA.z);

        float3 L = normalize(frame.lightDirection.xyz);
        float3 base = surface.base * surface.occlusion;

        float ndl = dot(N, L);
        float shadow = 1.0;
        if (frame.clayC.w > 0.5) {
            shadow = clay_shadow(v.lightPosition, N, L, shadowMap, shadowSampler, frame.shadowParams.x, frame.clayB.z);
            shadow = mix(1.0, shadow, frame.shade.w);
        }

        // Soft wrapped diffuse: matte clay, light wraps a little past the terminator.
        float wrap = 0.35;
        float diffuse = saturate((ndl + wrap) / (1.0 + wrap));
        diffuse *= mix(1.0, 0.82, rough);

        float3 key = frame.keyColor.rgb * frame.clayB.x * shadow;
        float3 ambient = mix(frame.groundColor.rgb, frame.skyColor.rgb, N.y * 0.5 + 0.5) * frame.clayB.y;

        // Slight subsurface feel: warm scatter where light grazes the surface.
        float scatter = saturate((ndl + 0.6) / 1.6) * frame.clayA.y * shadow;
        float3 scatterColor = frame.subsurfaceColor.rgb * scatter * frame.keyColor.rgb;

        // Broad, soft sheen. Rough clay never looks like glossy plastic.
        float3 H = normalize(L + V);
        float spec = pow(saturate(dot(N, H)), mix(48.0, 6.0, rough)) * frame.shadowParams.z * (1.0 - rough * 0.7) * shadow;

        float3 color = base * (key * diffuse + ambient + scatterColor) + key * spec;
        color += base * point_light_sum(N, v.worldPosition, frame);
        color += surface.emissive;

        // Warm film grade.
        color *= frame.clayB.w;
        float luma = dot(color, float3(0.2126, 0.7152, 0.0722));
        color = mix(color, color * float3(1.06, 1.0, 0.92), frame.clayC.x);
        color = mix(float3(luma, luma, luma), color, 1.06);
        float2 q = v.position.xy * frame.viewport.zw * 2.0 - 1.0;
        float vig = 1.0 - frame.clayC.y * dot(q, q) * 0.5;
        color *= vig;
        color = pow(saturate(color), float3(1.0 / 2.2));

        // Depth of field: circle of confusion in alpha (0 = sharp, 1 = max blur).
        float coc = 0.0;
        if (frame.clayC.w > 0.5) {
            float z = max(v.viewDepth, 0.05);
            float focus = max(frame.focus.x, 0.05);
            float aperture = 0.55 * (2.8 / max(frame.focus.y, 0.7));
            coc = saturate(abs(z - focus) / z * aperture);
        }
        return float4(color, coc);
    }

    // ------------------------------------------------------------------
    // Toon pass: cel-shaded surface (original look, kept as a style mode)
    // ------------------------------------------------------------------

    struct ToonVarying {
        float4 position [[position]];
        float3 worldPosition;
        float3 worldNormal;
        float4 baseColor;
        float2 uv;
        float3 rest;
        float3 restNormal;
    };

    vertex ToonVarying toon_vertex(uint vertexID [[vertex_id]],
                                   constant Vertex *vertices [[buffer(0)]],
                                   constant FrameUniforms &frame [[buffer(1)]],
                                   constant ObjectUniforms &object [[buffer(2)]])
    {
        Vertex v = vertices[vertexID];
        float4 world = object.model * float4(v.position, 1.0);
        ToonVarying out;
        out.position = frame.viewProjection * world;
        out.worldPosition = world.xyz;
        out.worldNormal = (object.normalMatrix * float4(v.normal, 0.0)).xyz;
        out.baseColor = object.baseColor;
        out.uv = v.uv;
        out.rest = v.rest;
        out.restNormal = v.restNormal;
        return out;
    }

    fragment float4 toon_fragment(ToonVarying varying [[stage_in]],
                                  constant FrameUniforms &frame [[buffer(1)]],
                                  constant ObjectUniforms &object [[buffer(2)]],
                                  constant FrameConstants &kestrel [[buffer(3)]],
                                  constant WaterWaveGPU *waves [[buffer(4)]],
                                  SurfaceTextures maps)
    {
        float3 N = normalize(varying.worldNormal);
        float3 L = normalize(frame.lightDirection.xyz);
        float3 V = normalize(frame.cameraPosition.xyz - varying.worldPosition);

        // Treat back faces as two-sided so thin or open meshes still shade well.
        if (dot(N, V) < 0.0) {
            N = -N;
        }

        // Flat bands of light stay clean: only water moves the normal.
        Surface surface = surface_sample(
            SurfacePoint{varying.worldPosition, N, varying.uv, varying.rest, varying.restNormal},
            object, maps, kestrel, waves);
        float3 base = surface.base;
        if (surface.water > 0.0) { N = surface.normal; }

        float ndl = dot(N, L);
        float band = 0.42;                 // shadow band
        if (ndl > 0.55) {
            band = 1.0;                    // light band
        } else if (ndl > 0.05) {
            band = 0.68;                   // mid band
        }

        float3 color = base * band;
        color += base * point_light_sum(N, varying.worldPosition, frame);

        // Hard-stepped rim light on surfaces turned away from the camera.
        float rim = 1.0 - saturate(dot(N, V));
        float rimStep = smoothstep(0.55, 0.60, pow(rim, frame.shade.z));
        color += rimStep * frame.shade.y * float3(1.0, 0.96, 0.86);

        // Base colors are linear; the target is a plain bgra8Unorm texture,
        // so encode to sRGB here for both the window and the PNG export.
        color = pow(saturate(color), float3(1.0 / 2.2));
        return float4(color, 0.0);
    }

    // ------------------------------------------------------------------
    // Realistic pass: Kestrel's lighting under Kestrel's sky
    // ------------------------------------------------------------------

    struct SkyVarying {
        float4 position [[position]];
        float2 uv;
    };

    vertex SkyVarying sky_vertex(uint vertexID [[vertex_id]])
    {
        float2 pos = float2(vertexID == 1 ? 3.0 : -1.0, vertexID == 2 ? 3.0 : -1.0);
        SkyVarying out;
        out.position = float4(pos, 1.0, 1.0);
        out.uv = float2(pos.x * 0.5 + 0.5, 0.5 - pos.y * 0.5);
        return out;
    }

    // The clear sky in every direction, for lighting and reflections.
    fragment float4 sky_lut_fragment(SkyVarying v [[stage_in]], constant FrameConstants &kestrel [[buffer(3)]])
    {
        return float4(max(atmosphereScatter(skyLutDirection(v.uv), kestrel), float3(0.0)), 1.0);
    }

    float3 realistic_finish(float3 color, float2 pixel, constant FrameUniforms &frame)
    {
        float3 srgb = linearToSrgb(kestrelTonemap(color, frame.clayB.w * 2.0));
        float2 q = pixel * frame.viewport.zw * 2.0 - 1.0;
        srgb *= 1.0 - frame.clayC.y * dot(q, q) * 0.25;
        // Hides banding in smooth skies.
        float n = postInterleavedGradientNoise(floor(pixel)) + postInterleavedGradientNoise(floor(pixel) + float2(17.0, 31.0));
        return clamp(srgb + (n - 1.0) / 255.0, 0.0, 1.0);
    }

    float focus_blur(float viewDepth, constant FrameUniforms &frame)
    {
        if (frame.clayC.w < 0.5) { return 0.0; }
        float z = max(viewDepth, 0.05);
        float aperture = 0.55 * (2.8 / max(frame.focus.y, 0.7));
        return saturate(abs(z - max(frame.focus.x, 0.05)) / z * aperture);
    }

    fragment float4 sky_fragment(SkyVarying v [[stage_in]],
                                 constant FrameUniforms &frame [[buffer(1)]],
                                 constant FrameConstants &kestrel [[buffer(3)]],
                                 constant float4x4 &inverseViewProjection [[buffer(5)]])
    {
        float2 ndc = float2(v.uv.x * 2.0 - 1.0, 1.0 - v.uv.y * 2.0);
        float4 a = inverseViewProjection * float4(ndc, 0.1, 1.0);
        float4 b = inverseViewProjection * float4(ndc, 0.9, 1.0);
        float3 dir = normalize(b.xyz / b.w - a.xyz / a.w);
        float distance = 0.0;
        float2 plane = skyCloudPlanePos(dir, kestrel.cameraPosition.xyz, distance);
        float footprint = max(max(length(dfdx(plane)), length(dfdy(plane))), 1e-4);
        return float4(realistic_finish(kestrelSky(dir, footprint, kestrel), v.position.xy, frame), focus_blur(1e4, frame));
    }

    float3 sky_light(texture2d<float> lut, sampler skySampler, float3 dir, float lod)
    {
        return lut.sample(skySampler, skyLutUV(dir), level(lod)).rgb;
    }

    fragment float4 realistic_fragment(ClayVarying v [[stage_in]],
                                       constant FrameUniforms &frame [[buffer(1)]],
                                       constant ObjectUniforms &object [[buffer(2)]],
                                       constant FrameConstants &kestrel [[buffer(3)]],
                                       constant WaterWaveGPU *waves [[buffer(4)]],
                                       SurfaceTextures maps,
                                       depth2d<float> shadowMap [[texture(0)]],
                                       texture2d<float> skyLut [[texture(5)]],
                                       sampler shadowSampler [[sampler(0)]],
                                       sampler skySampler [[sampler(2)]])
    {
        float3 N = normalize(v.worldNormal);
        float3 V = normalize(frame.cameraPosition.xyz - v.worldPosition);
        if (dot(N, V) < 0.0) { N = -N; }
        float3 shape = N;
        Surface s = surface_sample(
            SurfacePoint{v.worldPosition, N, v.uv, v.rest, v.restNormal}, object, maps, kestrel, waves);
        N = s.normal;
        float roughness = clamp(s.roughness, 0.045, 1.0);
        float3 F0 = mix(float3(mix(0.04, 0.02, s.water)), s.base, s.metallic);
        float NdotV = max(dot(N, V), 1e-4);

        // Light from the whole sky.
        float3 T = normalize(cross(abs(N.y) > 0.9 ? float3(1.0, 0.0, 0.0) : float3(0.0, 1.0, 0.0), N));
        float3 B = cross(N, T);
        float3 irradiance = sky_light(skyLut, skySampler, N, 4.0) * 0.36
            + (sky_light(skyLut, skySampler, normalize(N + T), 4.0) + sky_light(skyLut, skySampler, normalize(N - T), 4.0)
            + sky_light(skyLut, skySampler, normalize(N + B), 4.0) + sky_light(skyLut, skySampler, normalize(N - B), 4.0)) * 0.16;
        float3 R = reflect(-V, N);
        if (s.water > 0.0) { R.y = max(R.y, 0.02); R = normalize(R); }
        float3 mirrored = sky_light(skyLut, skySampler, R, roughness * 5.0);
        // Fit of the usual lookup table (Karis 2014).
        float4 r = roughness * float4(-1.0, -0.0275, -0.572, 0.022) + float4(1.0, 0.0425, 1.04, -0.04);
        float a004 = min(r.x * r.x, exp2(-9.28 * NdotV)) * r.x + r.y;
        float2 brdf = float2(-1.04, 1.04) * a004 + r.zw;
        float ambient = frame.clayB.y / 0.42;
        float3 color = (irradiance * s.base * (1.0 - s.metallic) + mirrored * (F0 * brdf.x + brdf.y)) * s.occlusion * ambient;

        // The sun, with soft shadows.
        float3 L = normalize(frame.lightDirection.xyz);
        float shadow = mix(1.0, clay_shadow(v.lightPosition, shape, L, shadowMap, shadowSampler, frame.shadowParams.x, frame.clayB.z), frame.shade.w);
        shadow *= smoothstep(-0.05, 0.1, dot(shape, L));
        float3 sun = kestrel.skySunColorIlluminance.rgb * kestrel.skySunColorIlluminance.w;
        color += evaluateBrdf(N, V, L, s.base, s.metallic, roughness) * sun * shadow;

        if (s.water > 0.0) {
            // Kestrel's sunlight through the thin tops of waves.
            float towardSun = pow(saturate(dot(L, -V) * 0.5 + 0.5), 4.0);
            color += s.base * sun * (towardSun * (saturate(1.0 - N.y * 0.9) + 0.12) * 0.24) * shadow * s.water;
        }
        if (s.snow > 0.0) {
            // Kestrel's light inside snow, and its glints.
            float raw = dot(N, L);
            float band = saturate(dot(-L, V) * 0.5 + 0.5) * (1.0 - saturate(raw));
            color += float3(0.35, 0.55, 1.0) * (0.06 * band * s.snow) * sun * shadow;
            color += s.base * sun / M_PI_F * saturate((raw + 0.35) / 1.35 - max(raw, 0.0)) * 0.5 * s.snow * shadow;
            float3 cell = floor(v.worldPosition * 90.0 / object.stretch.w);
            float hash = skyHash31(cell);
            float3 random = float3(skyHash31(cell + float3(1.3, 2.7, 5.1)), skyHash31(cell + float3(7.7, 1.1, 9.3)), skyHash31(cell + float3(13.0, 7.0, 3.0))) * 2.0 - 1.0;
            float3 micro = normalize(N + random * 0.125);
            float glint = distributionGGX(max(dot(micro, normalize(V + L)), 0.0), 0.12) * max(dot(micro, L), 0.0);
            float twinkle = 0.6 + 0.4 * sin(kestrel.params.w * 6.0 + hash * 40.0);
            color += glint * 0.00064 * s.snow * twinkle * sun * shadow;
        }

        // Point lights.
        float3 positions[4] = { frame.pointPos0.xyz, frame.pointPos1.xyz, frame.pointPos2.xyz, frame.pointPos3.xyz };
        float3 colors[4] = { frame.pointColor0.rgb, frame.pointColor1.rgb, frame.pointColor2.rgb, frame.pointColor3.rgb };
        for (int i = 0; i < 4; i++) {
            float3 toLight = positions[i] - v.worldPosition;
            float dist = length(toLight);
            if (dist < 1e-4) { continue; }
            color += evaluateBrdf(N, V, toLight / dist, s.base, s.metallic, roughness)
                * colors[i] * (M_PI_F * 2.0 / (1.0 + 0.35 * dist + 0.15 * dist * dist));
        }
        color += s.emissive * 2.0;
        return float4(realistic_finish(color, v.position.xy, frame), focus_blur(v.viewDepth, frame));
    }

    // Pass 1 of the toon look: inverted-hull outline. Draws back faces only,
    // pushed out along the normal by the outline width.
    struct OutlineVarying {
        float4 position [[position]];
    };

    vertex OutlineVarying outline_vertex(uint vertexID [[vertex_id]],
                                         constant Vertex *vertices [[buffer(0)]],
                                         constant FrameUniforms &frame [[buffer(1)]],
                                         constant ObjectUniforms &object [[buffer(2)]])
    {
        Vertex v = vertices[vertexID];
        float4 world = object.model * float4(v.position, 1.0);
        float3 worldNormal = normalize((object.normalMatrix * float4(v.normal, 0.0)).xyz);
        float3 pushed = world.xyz + worldNormal * frame.shade.x;
        OutlineVarying out;
        out.position = frame.viewProjection * float4(pushed, 1.0);
        return out;
    }

    fragment float4 outline_fragment()
    {
        // Dark ink color, already in sRGB.
        return float4(0.045, 0.04, 0.07, 1.0);
    }

    // ------------------------------------------------------------------
    // Shadow pass: depth from the key light (clay style only)
    // ------------------------------------------------------------------

    struct ShadowVarying {
        float4 position [[position]];
    };

    vertex ShadowVarying shadow_vertex(uint vertexID [[vertex_id]],
                                       constant Vertex *vertices [[buffer(0)]],
                                       constant FrameUniforms &frame [[buffer(1)]],
                                       constant ObjectUniforms &object [[buffer(2)]])
    {
        Vertex v = vertices[vertexID];
        float4 world = object.model * float4(v.position, 1.0);
        ShadowVarying out;
        out.position = frame.lightViewProjection * world;
        return out;
    }

    fragment float4 shadow_fragment()
    {
        return float4(1.0);
    }

    // ------------------------------------------------------------------
    // Post pass: depth-of-field blur + pass-through for toon
    // ------------------------------------------------------------------

    struct PostVarying {
        float4 position [[position]];
        float2 uv;
    };

    vertex PostVarying post_vertex(uint vertexID [[vertex_id]])
    {
        float2 pos = float2(vertexID == 1 ? 3.0 : -1.0, vertexID == 2 ? 3.0 : -1.0);
        PostVarying out;
        out.position = float4(pos, 0.0, 1.0);
        out.uv = float2(pos.x * 0.5 + 0.5, 0.5 - pos.y * 0.5);
        return out;
    }

    // Copies the shaded frame into the final target, pixel for pixel.
    fragment float4 copy_fragment(PostVarying v [[stage_in]],
                                  texture2d<float> image [[texture(0)]])
    {
        return float4(image.read(uint2(v.position.xy)).rgb, 1.0);
    }

    fragment float4 post_fragment(PostVarying v [[stage_in]],
                                  constant FrameUniforms &frame [[buffer(1)]],
                                  texture2d<float> sceneColor [[texture(0)]],
                                  sampler linearSampler [[sampler(0)]])
    {
        float4 center = sceneColor.sample(linearSampler, v.uv);
        if (frame.lightDirection.w > 0.5) {
            // Toon style: pass the cel-shaded image through unchanged.
            return float4(center.rgb, 1.0);
        }
        float maxRadius = frame.clayC.z * frame.viewport.y;
        float radius = center.a * maxRadius;
        if (radius < 0.5) {
            return float4(center.rgb, 1.0);
        }
        float3 sum = center.rgb;
        float weightSum = 1.0;
        const int taps = 16;
        for (int i = 0; i < taps; i++) {
            float a = float(i) * 2.39996323;
            float r = sqrt((float(i) + 0.5) / float(taps)) * radius;
            float2 offset = float2(cos(a), sin(a)) * r * frame.viewport.zw;
            float4 s = sceneColor.sample(linearSampler, v.uv + offset);
            float w = saturate(s.a * 4.0) + 0.05;
            sum += s.rgb * w;
            weightSum += w;
        }
        return float4(sum / weightSum, 1.0);
    }
    """# + FilmShaders.source
}
#endif
