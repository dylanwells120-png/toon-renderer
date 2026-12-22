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
    static let source = #"""
    #include <metal_stdlib>
    using namespace metal;

    struct Vertex {
        float3 position;
        float3 normal;
        float2 uv;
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

    float3 surface_base_color(float3 color, float2 uv, constant ObjectUniforms &object, SurfaceTextures maps)
    {
        if (object.maps.x < 0.5) { return color; }
        float4 texel = maps.baseColor.sample(maps.wrap, uv);
        if (texel.a * object.baseColor.a < object.mapParams.y) { discard_fragment(); }
        return color * texel.rgb;
    }

    // Tilts N by the normal picture. The tangent frame comes from how the
    // position and uv change across the screen, so models need no tangents.
    float3 surface_normal(float3 N, float3 worldPosition, float2 uv, constant ObjectUniforms &object, SurfaceTextures maps)
    {
        float3 dp1 = dfdx(worldPosition), dp2 = dfdy(worldPosition);
        float2 duv1 = dfdx(uv), duv2 = dfdy(uv);
        if (object.maps.y < 0.5) { return N; }
        float3 texel = maps.normal.sample(maps.wrap, uv).xyz * 2.0 - 1.0;
        texel.xy *= object.mapParams.x;
        float3 dp2perp = cross(dp2, N), dp1perp = cross(N, dp1);
        float3 T = dp2perp * duv1.x + dp1perp * duv2.x;
        float3 B = dp2perp * duv1.y + dp1perp * duv2.y;
        float longest = max(dot(T, T), dot(B, B));
        if (longest < 1e-20) { return N; }
        float scale = 1.0 / sqrt(longest);
        // v runs down the picture and green points up it.
        float3 tilted = T * scale * texel.x - B * scale * texel.y + N * max(texel.z, 0.05);
        return normalize(tilted);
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
        return out;
    }

    fragment float4 clay_fragment(ClayVarying v [[stage_in]],
                                  constant FrameUniforms &frame [[buffer(1)]],
                                  constant ObjectUniforms &object [[buffer(2)]],
                                  SurfaceTextures maps,
                                  depth2d<float> shadowMap [[texture(0)]],
                                  sampler shadowSampler [[sampler(0)]])
    {
        float3 N = normalize(v.worldNormal);
        float3 V = normalize(frame.cameraPosition.xyz - v.worldPosition);
        if (dot(N, V) < 0.0) {
            N = -N;
        }

        float roughness = v.materialParams.x;
        if (object.maps.z > 0.5) { roughness *= maps.metallicRoughness.sample(maps.wrap, v.uv).g; }
        float rough = clamp(frame.clayA.x * roughness, 0.05, 1.0);
        N = surface_normal(N, v.worldPosition, v.uv, object, maps);
        N = clay_bumped_normal(N, v.worldPosition, frame.clayA.w, frame.shadowParams.y, frame.clayA.z);

        float3 L = normalize(frame.lightDirection.xyz);
        float3 base = surface_base_color(v.baseColor.rgb, v.uv, object, maps);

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
        float3 glow = v.emissive.rgb;
        if (object.maps.w > 0.5) { glow *= maps.emissive.sample(maps.wrap, v.uv).rgb; }
        color += glow;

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
        return out;
    }

    fragment float4 toon_fragment(ToonVarying varying [[stage_in]],
                                  constant FrameUniforms &frame [[buffer(1)]],
                                  constant ObjectUniforms &object [[buffer(2)]],
                                  SurfaceTextures maps)
    {
        float3 base = surface_base_color(varying.baseColor.rgb, varying.uv, object, maps);
        float3 N = normalize(varying.worldNormal);
        float3 L = normalize(frame.lightDirection.xyz);
        float3 V = normalize(frame.cameraPosition.xyz - varying.worldPosition);

        // Treat back faces as two-sided so thin or open meshes still shade well.
        if (dot(N, V) < 0.0) {
            N = -N;
        }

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
    """#
}
#endif
