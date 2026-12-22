#if canImport(Metal)
/// Metal source of the animated-film look. It is appended to
/// `ToonShaders.source`, so it shares its vertex layout, frame values and
/// surface pictures. `FilmUniforms` must match the struct in FilmLook.swift.
enum FilmShaders {
    static let source = #"""

    // ------------------------------------------------------------------
    // Film pass: big soft lights, light under the skin, bounce, bloom
    // ------------------------------------------------------------------

    struct FilmUniforms {
        float4 key;                 // x = shadow map texel (0..1), y = map width in the world, z = map depth range, w = tangent of the light's half size
        float4 dome;                // x = number of directions, y = map texel (0..1), z = map width in the world, w = map depth range
        float4 pass;                // x = pass index, y = pass count, z = 1 when depth of field is on
        float4 fillDirection;       // xyz = toward the fill light
        float4 rimDirection;        // xyz = toward the rim light
    };

    struct DomeLight {
        float4x4 viewProjection;
        float4 direction;           // xyz = unit vector toward the light
    };

    struct DomeVarying {
        float4 position [[position]];
        uint layer [[render_target_array_index]];
    };

    // Draws every direction's depth map in one go: one instance per layer.
    vertex DomeVarying film_dome_vertex(uint vertexID [[vertex_id]],
                                        uint light [[instance_id]],
                                        constant Vertex *vertices [[buffer(0)]],
                                        constant ObjectUniforms &object [[buffer(2)]],
                                        constant DomeLight *dome [[buffer(7)]])
    {
        DomeVarying out;
        out.position = dome[light].viewProjection * (object.model * float4(vertices[vertexID].position, 1.0));
        out.layer = light;
        return out;
    }

    // Edge of a softbox seen in a surface; blur = 1 is a matte surface.
    float film_softbox(float cosine, float size, float blur)
    {
        float edge = mix(0.03, 1.0, blur);
        return smoothstep(size - edge, size + edge, cosine) * mix(1.0, 0.75, blur);
    }

    // Light arriving from one direction of the studio, without the key light.
    float3 film_studio(float3 dir, float blur, constant FrameUniforms &frame, constant FilmUniforms &film)
    {
        float ambient = frame.clayB.y / 0.42;
        float key = frame.clayB.x / 1.15;
        float3 sky = frame.skyColor.rgb, ground = frame.groundColor.rgb;
        float up = smoothstep(-0.25 - blur * 0.3, 0.35 + blur * 0.4, dir.y);
        float3 light = mix(ground * 0.7, sky * mix(0.75, 1.15, saturate(dir.y)), up) * ambient;
        light += sky * 1.5 * ambient * film_softbox(dot(dir, film.fillDirection.xyz), 0.86, blur);
        light += mix(float3(1.0), frame.keyColor.rgb, 0.35) * 2.6 * key
            * film_softbox(dot(dir, film.rimDirection.xyz), 0.90, blur);
        return light;
    }

    // The painted wall behind the set: lighter near the horizon.
    float3 film_backdrop(float3 dir, constant FrameUniforms &frame, constant FilmUniforms &film)
    {
        float3 sky = frame.skyColor.rgb, ground = frame.groundColor.rgb;
        // The sky color, deeper overhead and warmed by the key at eye level.
        float3 deep = sky * sky / max(dot(sky, float3(0.2126, 0.7152, 0.0722)), 1e-3);
        float3 light = mix(deep, frame.keyColor.rgb * 0.9, 0.22) * 0.85;
        float3 color = mix(light, deep * deep * 0.75, smoothstep(-0.1, 0.65, dir.y));
        color = mix(color, mix(ground, sky, 0.4) * 0.6, smoothstep(0.05, -0.6, dir.y));
        return color * (frame.clayB.y / 0.42);
    }

    float2 film_vogel(int i, int count, float turn)
    {
        float r = sqrt((float(i) + 0.5) / float(count));
        float a = float(i) * 2.39996323 + turn;
        return float2(cos(a), sin(a)) * r;
    }

    // Share of a large key light seen from a point: sharp where things
    // touch, softer the farther the shadow falls.
    float film_key_shadow(float4 lightClip, float3 N, float3 L, float turn,
                          depth2d<float> shadowMap, sampler shadowSampler, sampler depthSampler,
                          constant FilmUniforms &film)
    {
        float3 p = lightClip.xyz / lightClip.w;
        float2 uv = float2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5);
        if (any(uv < 0.0) || any(uv > 1.0)) { return 1.0; }
        float texelWorld = film.key.x * film.key.y;
        float slope = 1.0 - saturate(dot(N, L));
        float bias = texelWorld * (1.0 + 2.0 * slope) / film.key.z;
        float search = clamp(film.key.w * 0.2, film.key.x * 2.0, 0.05);
        float sum = 0.0, found = 0.0;
        int looks = film.pass.y > 1.0 ? 24 : 14, taps = film.pass.y > 1.0 ? 32 : 18;
        for (int i = 0; i < looks; i++) {
            float2 o = film_vogel(i, looks, turn) * search;
            float d = shadowMap.sample(depthSampler, uv + o, level(0));
            float grow = length(o) * film.key.y * (0.4 + slope) / film.key.z;
            if (d < p.z - bias - grow) { sum += d; found += 1.0; }
        }
        if (found < 0.5) { return 1.0; }
        float gap = (p.z - sum / found) * film.key.z;
        float radius = clamp(gap * film.key.w / film.key.y, film.key.x * 1.5, 0.05);
        float light = 0.0;
        for (int i = 0; i < taps; i++) {
            float2 o = film_vogel(i, taps, turn) * radius;
            float grow = length(o) * film.key.y * (0.4 + slope) / film.key.z;
            light += shadowMap.sample_compare(shadowSampler, uv + o, p.z - bias - min(grow, gap * 0.5 / film.key.z));
        }
        return light / float(taps);
    }

    fragment float4 film_fragment(ClayVarying v [[stage_in]],
                                  constant FrameUniforms &frame [[buffer(1)]],
                                  constant ObjectUniforms &object [[buffer(2)]],
                                  constant FrameConstants &kestrel [[buffer(3)]],
                                  constant WaterWaveGPU *waves [[buffer(4)]],
                                  constant FilmUniforms &film [[buffer(6)]],
                                  constant DomeLight *dome [[buffer(7)]],
                                  SurfaceTextures maps,
                                  depth2d<float> shadowMap [[texture(0)]],
                                  depth2d_array<float> domeMaps [[texture(6)]],
                                  sampler shadowSampler [[sampler(0)]],
                                  sampler depthSampler [[sampler(3)]])
    {
        float3 N = normalize(v.worldNormal);
        float3 V = normalize(frame.cameraPosition.xyz - v.worldPosition);
        if (dot(N, V) < 0.0) { N = -N; }
        float3 shape = N;
        Surface s = surface_sample(
            SurfacePoint{v.worldPosition, N, v.uv, v.rest, v.restNormal}, object, maps, kestrel, waves);
        N = s.normal;
        float3 base = min(s.base, float3(0.92));
        float rough = clamp(s.roughness * frame.clayA.x, 0.08, 1.0);
        float3 F0 = mix(float3(mix(0.04, 0.02, s.water)), base, s.metallic);
        float NdotV = max(dot(N, V), 1e-3);
        float3 R = reflect(-V, N);
        float turn = postInterleavedGradientNoise(floor(v.position.xy) + film.pass.x * 5.588238) * 6.2831853;

        // Red light travels farthest under skin, wax and leaves, so the edge
        // of a shadow turns warm there.
        float3 under = clamp(frame.clayA.y * 2.6 * frame.subsurfaceColor.rgb, 0.0, 0.8) * (1.0 - s.metallic);

        // Many soft lights all around, each with its own shadow map.
        int count = int(film.dome.x), taps = film.pass.y > 1.0 ? 4 : 2;
        float texelWorld = film.dome.y * film.dome.z;
        float3 place = v.worldPosition + shape * texelWorld * 1.6;
        float3 soft = float3(0.0);
        float open = 0.0, openTotal = 0.0, mirrorOpen = 0.0, mirrorTotal = 1e-3;
        for (int i = 0; i < count; i++) {
            float3 D = dome[i].direction.xyz;
            float facing = dot(N, D);
            float mirror = saturate(dot(R, D));
            mirror *= mirror; mirror *= mirror;
            float3 wrapped = saturate((facing + under) / (1.0 + under)) / (1.0 + under);
            if (wrapped.r <= 0.0 && mirror < 0.01) { continue; }
            float4 clip = dome[i].viewProjection * float4(place, 1.0);
            float2 uv = float2(clip.x * 0.5 + 0.5, 0.5 - clip.y * 0.5);
            float seen = 1.0;
            if (all(uv > 0.0) && all(uv < 1.0)) {
                float bias = texelWorld * (1.0 + 1.5 * (1.0 - saturate(dot(shape, D)))) / film.dome.w;
                seen = 0.0;
                for (int k = 0; k < taps; k++) {
                    float2 o = film_vogel(k, taps, turn + float(i)) * film.dome.y * 2.5;
                    seen += domeMaps.sample_compare(shadowSampler, uv + o, uint(i), clip.z - bias);
                }
                seen /= float(taps);
            }
            soft += film_studio(D, 1.0, frame, film) * wrapped * seen;
            float weight = max(facing, 0.0);
            open += weight * seen; openTotal += weight;
            mirrorOpen += mirror * seen; mirrorTotal += mirror;
        }
        open = openTotal > 0.05 ? open / openTotal : 0.6;
        soft *= 1.45 / float(max(count, 1));

        // Light bounced up from the floor, and between surfaces: pale and
        // colorful parts lose less light in their creases.
        float key = frame.clayB.x * 2.0;
        float3 bounce = frame.groundColor.rgb * (frame.clayB.y * 0.7 + key * 0.16) * (0.5 - 0.5 * N.y);
        float ao = mix(1.0, open, frame.shade.w / 0.72) * s.occlusion;
        soft = mix(soft / max(open, 0.05), soft, saturate(frame.shade.w / 0.72)) * s.occlusion + bounce * sqrt(ao);
        float3 a = 2.0404 * base - 0.3324, b = -4.7951 * base + 0.6417, c = 2.7552 * base + 0.6903;
        float3 lifted = max(float3(ao), ((ao * a + b) * ao + c) * ao);
        soft *= clamp(lifted / max(ao, 0.05), 1.0, 2.2);

        // The key light.
        float3 L = normalize(frame.lightDirection.xyz);
        float ndl = dot(N, L);
        float shadow = 1.0;
        if (ndl + under.r > 0.0) {
            shadow = film_key_shadow(v.lightPosition, shape, L, turn, shadowMap, shadowSampler, depthSampler, film);
            shadow = mix(1.0, shadow, saturate(frame.shade.w / 0.72));
        }
        float3 lit = saturate((ndl + under) / (1.0 + under)) / (1.0 + under);
        float3 keyLight = frame.keyColor.rgb * key;
        float3 edge = pow(float3(max(shadow, 1e-4)), 1.0 - under * 0.7);
        float3 color = base * (1.0 - s.metallic) * (keyLight * lit * edge + soft);

        // Highlights: the key is a wide source, so it never makes a pin point.
        float alpha = saturate(rough * rough + film.key.w * 0.35);
        float3 H = normalize(L + V);
        float highlight = distributionGGX(saturate(dot(N, H)), sqrt(alpha))
            * geometrySmith(NdotV, max(ndl, 1e-3), rough) / max(4.0 * NdotV * max(ndl, 1e-3), 1e-3);
        float sheen = frame.shadowParams.z / 0.35;
        color += keyLight * fresnelSchlick(saturate(dot(V, H)), F0)
            * min(highlight * 3.14159265, 12.0) * saturate(ndl * 4.0) * saturate(ndl) * shadow * sheen;

        // Reflections of the softboxes and the room (Karis 2014 fit).
        float4 r = rough * float4(-1.0, -0.0275, -0.572, 0.022) + float4(1.0, 0.0425, 1.04, -0.04);
        float a004 = min(r.x * r.x, exp2(-9.28 * NdotV)) * r.x + r.y;
        float2 brdf = float2(-1.04, 1.04) * a004 + r.zw;
        float mirrorSeen = mix(0.35 * open, 1.0, saturate(mirrorOpen / mirrorTotal));
        color += film_studio(R, rough, frame, film) * (F0 * brdf.x + brdf.y) * mirrorSeen * s.occlusion * sheen;

        // Peach fuzz and cloth fibers catch light at grazing angles.
        float fuzz = pow(1.0 - NdotV, 4.0) * rough * (1.0 - s.metallic) * (1.0 - s.water);
        color += mix(base, float3(1.0), 0.25) * soft * fuzz * 0.55;

        float3 positions[4] = { frame.pointPos0.xyz, frame.pointPos1.xyz, frame.pointPos2.xyz, frame.pointPos3.xyz };
        float3 colors[4] = { frame.pointColor0.rgb, frame.pointColor1.rgb, frame.pointColor2.rgb, frame.pointColor3.rgb };
        for (int i = 0; i < 4; i++) {
            float3 toLight = positions[i] - v.worldPosition;
            float dist = length(toLight);
            if (dist < 1e-4) { continue; }
            float3 P = toLight / dist;
            float3 light = colors[i] * (2.0 / (1.0 + 0.35 * dist + 0.15 * dist * dist));
            float3 around = saturate((dot(N, P) + under) / (1.0 + under)) / (1.0 + under);
            color += base * (1.0 - s.metallic) * light * around * mix(open, 1.0, 0.5);
            float3 Hp = normalize(P + V);
            color += light * fresnelSchlick(saturate(dot(V, Hp)), F0) * saturate(dot(N, P))
                * min(distributionGGX(saturate(dot(N, Hp)), max(rough, 0.2)) * 0.8, 10.0) * sheen;
        }
        color += s.emissive * 3.0;

        // Alpha carries the blur: below 0 in front of the focus, above behind.
        float blur = 0.0;
        if (film.pass.z > 0.5) {
            float z = max(v.viewDepth, 0.05);
            blur = clamp((z - max(frame.focus.x, 0.05)) / z * 0.55 * (2.8 / max(frame.focus.y, 0.7)), -1.0, 1.0);
        }
        return float4(clamp(color, 0.0, 24.0), blur);
    }

    fragment float4 film_backdrop_fragment(SkyVarying v [[stage_in]],
                                           constant FrameUniforms &frame [[buffer(1)]],
                                           constant FilmUniforms &film [[buffer(6)]],
                                           constant float4x4 &inverseViewProjection [[buffer(5)]])
    {
        float2 ndc = float2(v.uv.x * 2.0 - 1.0, 1.0 - v.uv.y * 2.0);
        float4 a = inverseViewProjection * float4(ndc, 0.1, 1.0);
        float4 b = inverseViewProjection * float4(ndc, 0.9, 1.0);
        float3 dir = normalize(b.xyz / b.w - a.xyz / a.w);
        float blur = film.pass.z > 0.5 ? saturate(0.55 * (2.8 / max(frame.focus.y, 0.7))) : 0.0;
        return float4(film_backdrop(dir, frame, film), blur);
    }

    // Adds one jittered picture to the average of all of them.
    fragment float4 film_add_fragment(PostVarying v [[stage_in]],
                                      constant FilmUniforms &film [[buffer(6)]],
                                      texture2d<float> image [[texture(0)]])
    {
        return image.read(uint2(v.position.xy)) / film.pass.y;
    }

    // Lens blur on scene light, before the film curve, so bright spots open
    // into discs. Things in front blur over what is behind them; a sharp
    // subject never leaks into the background.
    fragment float4 film_lens_fragment(PostVarying v [[stage_in]],
                                       constant FrameUniforms &frame [[buffer(1)]],
                                       constant FilmUniforms &film [[buffer(6)]],
                                       texture2d<float> image [[texture(0)]],
                                       sampler linearSampler [[sampler(0)]])
    {
        float4 center = image.sample(linearSampler, v.uv);
        float most = frame.clayC.z * frame.viewport.y;
        if (film.pass.z < 0.5 || most < 0.5) { return center; }
        float own = abs(center.a) * most;
        float3 sum = center.rgb;
        float total = 1.0;
        int taps = film.pass.y > 1.0 ? 64 : 28; // one pass = interactive
        float turn = postInterleavedGradientNoise(floor(v.position.xy)) * 6.2831853;
        for (int i = 0; i < taps; i++) {
            float2 o = film_vogel(i, taps, turn) * most;
            float4 s = image.sample(linearSampler, v.uv + o * frame.viewport.zw);
            float reach = abs(s.a) * most;
            if (s.a > center.a) { reach = min(reach, own); }
            float weight = smoothstep(-0.75, 0.75, reach - length(o));
            sum += s.rgb * weight;
            total += weight;
        }
        return float4(sum / total, center.a);
    }

    // Light too bright for the film spills into the lens.
    fragment float4 film_glow_fragment(PostVarying v [[stage_in]],
                                       texture2d<float> image [[texture(0)]],
                                       sampler linearSampler [[sampler(0)]])
    {
        float3 color = image.sample(linearSampler, v.uv).rgb;
        float peak = max(color.r, max(color.g, color.b));
        return float4(min(color * smoothstep(1.0, 2.6, peak), 8.0), 1.0);
    }

    // Film curve. Works half on the brightest channel, which keeps hues pure,
    // and half per channel, which lets hot colors fade toward white.
    float3 film_curve(float3 x)
    {
        x *= 0.72;
        return saturate((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14));
    }

    float3 film_develop(float3 color)
    {
        float peak = max(max(color.r, color.g), max(color.b, 1e-5));
        float3 pure = color / peak * film_curve(float3(peak)).x;
        return mix(film_curve(color), pure, 0.55);
    }

    fragment float4 film_print_fragment(PostVarying v [[stage_in]],
                                        constant FrameUniforms &frame [[buffer(1)]],
                                        texture2d<float> image [[texture(0)]],
                                        texture2d<float> glow [[texture(1)]],
                                        sampler linearSampler [[sampler(0)]],
                                        sampler glowSampler [[sampler(1)]])
    {
        float3 color = image.sample(linearSampler, v.uv).rgb;
        float3 halo = float3(0.0);
        int levels = min(int(glow.get_num_mip_levels()), 7);
        for (int l = 1; l < levels; l++) {
            float2 px = 1.0 / float2(glow.get_width(l), glow.get_height(l));
            float3 ring = glow.sample(glowSampler, v.uv, level(l)).rgb * 4.0;
            for (int k = 0; k < 4; k++) {
                float2 side = float2(k < 2 ? -1.0 : 1.0, k % 2 == 0 ? -1.0 : 1.0);
                ring += glow.sample(glowSampler, v.uv + side * px * 0.75, level(l)).rgb * 3.0;
            }
            halo += ring / 16.0;
        }
        color += halo * 0.09;

        color *= frame.clayB.w * mix(float3(1.0), float3(1.05, 1.0, 0.93), frame.clayC.x);
        float2 q = v.position.xy * frame.viewport.zw * 2.0 - 1.0;
        color *= 1.0 - frame.clayC.y * smoothstep(0.2, 2.0, dot(q, q)) * 0.8;
        color = film_develop(color);
        float luma = dot(color, float3(0.2126, 0.7152, 0.0722));
        color = max(mix(float3(luma), color, 1.08), 0.0);
        float3 srgb = linearToSrgb(color);
        float2 cell = floor(v.position.xy);
        float n = postInterleavedGradientNoise(cell) + postInterleavedGradientNoise(cell + float2(17.0, 31.0));
        return float4(clamp(srgb + (n - 1.0) / 255.0, 0.0, 1.0), 1.0);
    }
    """#
}
#endif
