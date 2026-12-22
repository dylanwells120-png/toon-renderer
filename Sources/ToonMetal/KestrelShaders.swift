#if canImport(Metal)
/// Shader code from the Kestrel engine (engine/renderer_metal/shaders), used
/// by the realistic 3D look, the Kestrel 2D shaders and custom shaders.
///
/// The functions are Kestrel's own. `FrameConstants` is cut down to the sky
/// fields they read; it must match `KestrelFrame`.
enum KestrelShaders {
    static let source = #"""
struct FrameConstants {
  float4 cameraPosition;         // xyz position
  float4 params;                 // w timeSeconds
  float4 skyParams0;             // x turbidity, y rayleighScale, z mieScale, w mieAnisotropy
  float4 skyParams1;             // x sunDiskIntensity, y cloudCoverage, z cloudDensity, w cloudSpeed
  float4 skyParams2;             // x exposure, w cloudQuality (0..4)
  float4 skyParams3;             // x cloudOpacity, y cloudFluffiness, zw cloud wind direction (x, z)
  float4 sunDirectionToSun;      // xyz unit direction toward the sun
  float4 skySunColorIlluminance; // rgb sun color, w scene-referred illuminance
  float4 skyGrade0;              // x exposure multiplier, y contrast, z saturation
  float4 skyGrade1;              // rgb tint
};

// Per-surface colour grade (sky dome, water) in scene-linear HDR, before the shared post chain.
// Contrast pivots around mid-grey in log space so highlights and shadows spread evenly.
inline float3 applyLookGrade(float3 color, float4 grade0, float4 grade1) {
  float3 c = max(color, float3(0.0)) * max(grade0.x, 0.0) * max(grade1.rgb, float3(0.0));
  const float contrast = grade0.y;
  if (abs(contrast - 1.0) > 1e-3) {
    const float midGrey = 0.18;
    c = midGrey * pow(max(c / midGrey, float3(1e-6)), float3(contrast));
  }
  const float luma = dot(c, float3(0.2126, 0.7152, 0.0722));
  c = max(mix(float3(luma), c, grade0.z), float3(0.0));
  return c;
}

inline float3 safeNormalize(float3 v, float3 fallback) {
  const float len = length(v);
  return len > 1e-6 ? v / len : fallback;
}

inline float distributionGGX(float NdotH, float roughness) {
  const float a = roughness * roughness;
  const float a2 = a * a;
  const float denom = NdotH * NdotH * (a2 - 1.0) + 1.0;
  return a2 / max(3.14159265359 * denom * denom, 1e-6);
}

inline float geometrySchlickGGX(float NdotV, float roughness) {
  const float k = (roughness + 1.0) * (roughness + 1.0) / 8.0;
  return NdotV / max(NdotV * (1.0 - k) + k, 1e-6);
}

inline float geometrySmith(float NdotV, float NdotL, float roughness) {
  return geometrySchlickGGX(NdotV, roughness) * geometrySchlickGGX(NdotL, roughness);
}

inline float3 fresnelSchlick(float cosTheta, float3 F0) {
  return F0 + (1.0 - F0) * pow(clamp(1.0 - cosTheta, 0.0, 1.0), 5.0);
}

inline float3 evaluateBrdf(float3 N, float3 V, float3 L, float3 baseColor, float metallic, float roughness) {
  const float NdotL = max(dot(N, L), 0.0);
  const float NdotV = max(dot(N, V), 1e-4);
  if (NdotL <= 0.0) {
    return float3(0.0);
  }
  const float3 H = safeNormalize(V + L, N);
  const float NdotH = max(dot(N, H), 0.0);
  const float VdotH = max(dot(V, H), 0.0);

  const float3 F0 = mix(float3(0.04), baseColor, metallic);
  const float D = distributionGGX(NdotH, roughness);
  const float G = geometrySmith(NdotV, NdotL, roughness);
  const float3 F = fresnelSchlick(VdotH, F0);
  const float3 specular = (D * G * F) / max(4.0 * NdotV * NdotL, 1e-5);
  const float3 kD = (float3(1.0) - F) * (1.0 - metallic);
  const float3 diffuse = kD * baseColor / 3.14159265359;
  return (diffuse + specular) * NdotL;
}

// ---- sky ----

inline float2 skyLutUV(float3 direction) {
  const float3 d = normalize(direction);
  // Straight up or down has no azimuth.
  float azimuth = abs(d.x) + abs(d.z) > 1e-7 ? atan2(d.x, d.z) : 0.0;
  if (azimuth < 0.0) {
    azimuth += 2.0 * 3.14159265359;
  }
  const float u = azimuth / (2.0 * 3.14159265359);
  const float v = asin(clamp(d.y, -1.0, 1.0)) / 3.14159265359 + 0.5;
  return float2(u, v);
}

inline float3 skyLutDirection(float2 uv) {
  const float azimuth = uv.x * 2.0 * 3.14159265359;
  const float elevation = (uv.y - 0.5) * 3.14159265359;
  const float cosEl = cos(elevation);
  return float3(cosEl * sin(azimuth), sin(elevation), cosEl * cos(azimuth));
}

inline float skyHash31(float3 p) {
  float3 q = fract(p * 0.1031);
  q += dot(q, q.yzx + 33.33);
  return fract((q.x + q.y) * q.z);
}

inline float skyValueNoise(float3 p) {
  const float3 i = floor(p);
  const float3 f = fract(p);
  const float3 u = f * f * (3.0 - 2.0 * f);
  const float n000 = skyHash31(i + float3(0.0, 0.0, 0.0));
  const float n100 = skyHash31(i + float3(1.0, 0.0, 0.0));
  const float n010 = skyHash31(i + float3(0.0, 1.0, 0.0));
  const float n110 = skyHash31(i + float3(1.0, 1.0, 0.0));
  const float n001 = skyHash31(i + float3(0.0, 0.0, 1.0));
  const float n101 = skyHash31(i + float3(1.0, 0.0, 1.0));
  const float n011 = skyHash31(i + float3(0.0, 1.0, 1.0));
  const float n111 = skyHash31(i + float3(1.0, 1.0, 1.0));
  const float nx00 = mix(n000, n100, u.x);
  const float nx10 = mix(n010, n110, u.x);
  const float nx01 = mix(n001, n101, u.x);
  const float nx11 = mix(n011, n111, u.x);
  const float nxy0 = mix(nx00, nx10, u.y);
  const float nxy1 = mix(nx01, nx11, u.y);
  return mix(nxy0, nxy1, u.z);
}

inline float skyFbm(float3 p) {
  float sum = 0.0;
  float amplitude = 0.5;
  float3 q = p;
  for (int octave = 0; octave < 4; ++octave) {
    sum += amplitude * skyValueNoise(q);
    q = q * 2.03 + float3(17.1, 3.7, 9.2);
    amplitude *= 0.5;
  }
  return sum / 0.9375;
}

inline float3 skyAmbientBase(constant FrameConstants& frame) {
  const float day = saturate(max(frame.skySunColorIlluminance.w, 0.0) / 4.0);
  return float3(0.010, 0.014, 0.028) * (0.25 + 0.75 * day);
}

// Integer hash (PCG-style finalizer) for cloud noise. It does not depend on fast-math
// sin/fract precision, so noise stays stable at large world coordinates.
inline uint skyCloudHash(uint x, uint y, uint seed) {
  uint h = x * 0x9E3779B1u ^ y * 0x85EBCA77u ^ seed * 0xC2B2AE3Du;
  h ^= h >> 16;
  h *= 0x7FEB352Du;
  h ^= h >> 15;
  h *= 0x846CA68Bu;
  h ^= h >> 16;
  return h;
}

inline float2 skyCloudGradient(uint2 cell, uint seed) {
  const uint h = skyCloudHash(cell.x, cell.y, seed);
  const float angle = float(h) * 1.4629180792671596e-9;  // 2*pi / 2^32
  float c = 0.0;
  const float s = sincos(angle, c);
  return float2(c, s);
}

// 2D gradient (Perlin) noise with quintic interpolation, roughly in [-1, 1].
// Gradient noise has no square grid lobes, so cloud shapes read as organic wisps.
inline float skyGradientNoise2(float2 p, uint seed) {
  const float2 i = floor(p);
  const float2 f = fract(p);
  const float2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
  const int2 ii = int2(i);
  const float2 g00 = skyCloudGradient(uint2(ii), seed);
  const float2 g10 = skyCloudGradient(uint2(ii + int2(1, 0)), seed);
  const float2 g01 = skyCloudGradient(uint2(ii + int2(0, 1)), seed);
  const float2 g11 = skyCloudGradient(uint2(ii + int2(1, 1)), seed);
  const float n00 = dot(g00, f);
  const float n10 = dot(g10, f - float2(1.0, 0.0));
  const float n01 = dot(g01, f - float2(0.0, 1.0));
  const float n11 = dot(g11, f - float2(1.0, 1.0));
  return mix(mix(n00, n10, u.x), mix(n01, n11, u.x), u.y) * 1.4;
}

// Footprint-aware fBm for clouds. `footprint` is the pixel footprint in the same units
// as p. Every octave fades out smoothly before its feature size drops below the pixel
// footprint, so distant clouds lose fine detail gradually instead of aliasing into
// blocky noise. The base octave always stays, so nothing pops as detail disappears.
// Octave count is a template parameter so each quality level compiles to a fully unrolled loop.
template <int Octaves>
inline float skyCloudFbm(float2 p, float footprint, uint seed) {
  const float2x2 rot = float2x2(0.80, -0.60, 0.60, 0.80);
  float sum = 0.0;
  float norm = 0.0;
  float amplitude = 0.5;
  float frequency = 1.0;
  float2 q = p;
  for (int i = 0; i < Octaves; ++i) {
    const float fade = i == 0 ? 1.0 : 1.0 - smoothstep(0.28, 0.85, footprint * frequency);
    sum += amplitude * fade * skyGradientNoise2(q, seed + uint(i) * 131u);
    norm += amplitude * fade;
    q = rot * (q * 2.02) + float2(13.7, 5.3);
    frequency *= 2.02;
    amplitude *= 0.5;
  }
  return sum / max(norm, 1e-4);
}

// fBm that can turn each octave into "billow" noise (2|n| - 1): rounded puffs separated by
// sharp creases, which is what gives cumulus its cauliflower look. billow = 0 is plain fBm.
// The billow octaves are re-centred so coverage stays roughly the same as billow changes.
template <int Octaves>
inline float skyCloudBillowFbm(float2 p, float footprint, uint seed, float billow) {
  const float2x2 rot = float2x2(0.80, -0.60, 0.60, 0.80);
  float sum = 0.0;
  float norm = 0.0;
  float amplitude = 0.5;
  float frequency = 1.0;
  float2 q = p;
  for (int i = 0; i < Octaves; ++i) {
    const float fade = i == 0 ? 1.0 : 1.0 - smoothstep(0.28, 0.85, footprint * frequency);
    const float n = skyGradientNoise2(q, seed + uint(i) * 131u);
    const float v = mix(n, 2.0 * abs(n) - 0.55, billow);
    sum += amplitude * fade * v;
    norm += amplitude * fade;
    q = rot * (q * 2.02) + float2(13.7, 5.3);
    frequency *= 2.02;
    amplitude *= 0.5;
  }
  return sum / max(norm, 1e-4);
}

// Distant cloud layer. Clouds sit on a horizontal plane above the camera, so each view ray
// samples the layer once: there is no ray-march to step or band, and the layer only costs
// a handful of 2D noise octaves. The pixel footprint on the plane drives LOD instead.
// Used by the sky dome and by the water's sky reflection, so both show the same clouds.
constant float kCloudAltitude = 1700.0;       // metres above the camera
constant float kCloudShapeScale = 0.85;       // cycles per km for the base cloud body
constant float kCloudDetailScale = 3.1;       // cycles per km for puffy edge detail
constant float kCloudHazeDistance = 15000.0;  // metres for aerial perspective fade
constant float kCloudHorizonFade = 0.075;     // sin(elevation) over which clouds merge into haze
constant float kCloudWindMetresPerSecond = 450.0;  // drift per unit of cloudSpeed

// Where a view ray meets the cloud plane, in km of world XZ (no wind drift applied).
inline float2 skyCloudPlanePos(float3 dir, float3 cameraPosition, thread float& cloudDistance) {
  const float safeY = max(dir.y, 0.001);
  const float altitude = kCloudAltitude + max(cameraPosition.y, 0.0);
  cloudDistance = altitude / safeY;
  return (cameraPosition.xz + dir.xz * cloudDistance) * 0.001;
}

struct SkyCloudSample {
  float density;
  float shadow;
  float relief;  // 0..1, 1 on the sun-facing side of a puff, 0 in the crease behind it
};

struct SkyCloudMotion {
  float2 weather;  // offsets in km, subtracted from the plane position per layer
  float2 shape;
  float2 detail;
  float2 evolve;   // slow domain shift of the warp field: shapes grow, merge and break up
};

// Real clouds do not slide as one rigid sheet: the large weather systems drift slower than
// the individual clouds, the small puffs on their edges move a little faster and shear
// across the wind, and the shapes themselves keep changing as they go.
inline SkyCloudMotion skyCloudMotion(float time, float speed, float2 wind) {
  const float2 w = length(wind) > 1e-4 ? normalize(wind) : float2(0.0, 1.0);
  const float2 cross = float2(-w.y, w.x);
  const float travel = time * speed * kCloudWindMetresPerSecond * 0.001;  // km
  SkyCloudMotion m;
  m.weather = w * travel * 0.65;
  m.shape = w * travel;
  m.detail = w * travel * 1.25 + cross * travel * 0.12;
  m.evolve = cross * (time * speed * 0.28) + w * (time * speed * 0.11);
  return m;
}

template <int Octaves>
inline float skyCloudShape(float2 p, float footprint, float2 warp, uint seed, float billow) {
  return skyCloudBillowFbm<Octaves>(p * kCloudShapeScale + warp, footprint * kCloudShapeScale,
                                    seed, billow);
}

// Samples the whole cloud field for one quality level. Every octave count is a compile-time
// constant, so the compiler unrolls the noise loops and the branch stays uniform per draw.
template <int WarpOctaves, int WeatherOctaves, int ShapeOctaves, int DetailOctaves,
          int ShadowNearOctaves, int ShadowFarOctaves>
inline SkyCloudSample skyCloudSample(float2 planePos, float footprint, float coverage,
                                     float fluffiness, SkyCloudMotion motion, float2 sunOffset,
                                     float2 sunDir2D) {
  const float2 shapePos = planePos - motion.shape;
  // Large-scale domain warp curls the cloud field into organic shapes. Its input drifts with
  // the clouds plus a slow extra shift, so the shapes evolve instead of staying frozen.
  const float2 warpPos = shapePos * 0.42 + motion.evolve;
  const float2 warp = float2(
                           skyCloudFbm<WarpOctaves>(warpPos + float2(11.3, 4.7),
                                                    footprint * 0.42, 101u),
                           skyCloudFbm<WarpOctaves>(warpPos + float2(71.9, 23.1),
                                                    footprint * 0.42, 211u)) * 0.62;
  // Slow weather noise varies local coverage between clear gaps and dense banks.
  const float weather = skyCloudFbm<WeatherOctaves>((planePos - motion.weather) * 0.17 +
                                                        float2(5.2, 1.3),
                                                    footprint * 0.17, 409u);
  const float localCoverage = saturate(coverage + weather * (0.42 - 0.20 * coverage));
  const float threshold = 0.24 - 0.47 * localCoverage - 0.12 * localCoverage * localCoverage;

  const float shapeBillow = 0.6 * fluffiness;
  const float shape = skyCloudShape<ShapeOctaves>(shapePos, footprint, warp, 307u, shapeBillow);
  // Soft, wide falloff: cloud bodies fade out gently at the rim instead of ending in a hard line.
  const float body = smoothstep(threshold - 0.14, threshold + 0.30, shape);
  // Edge detail. With fluffiness the detail is billow noise, so the rim breaks into rounded
  // puffs; plain fBm gives ragged, wispy edges. The dense core is barely eroded, which keeps
  // clouds solid inside instead of riddled with small holes.
  const float2 detailPos =
      (planePos - motion.detail) * kCloudDetailScale + warp * 1.4 + float2(19.1, 7.7);
  const float detailNoise = skyCloudBillowFbm<DetailOctaves>(
      detailPos, footprint * kCloudDetailScale, 503u, fluffiness);
  const float erosion = 0.5 - 0.5 * detailNoise;
  const float edge = 1.0 - body;
  float density = saturate(body * (1.08 + 0.32 * body) -
                           (erosion - 0.40) * (0.35 + 0.95 * edge) * (0.75 + 0.35 * fluffiness));
  // Fluffy clouds gain density quickly inside the rim: rounded, billowing masses.
  density = mix(density, density * (2.0 - density), fluffiness * 0.6);

  float shadow = 0.0;
  float relief = 0.5;
  if (density > 0.002) {
    // Relief: treat the puffy detail as a height field and compare it with a tap nudged toward
    // the sun. Puffs light up on their sun side and fall into shade behind, which is what makes
    // a flat layer read as rounded, fluffy volumes.
    const float detailToSun = skyCloudBillowFbm<DetailOctaves>(
        detailPos + sunDir2D * 0.22, footprint * kCloudDetailScale, 503u, fluffiness);
    const float bodyToSun = skyCloudShape<ShadowNearOctaves>(
        shapePos + sunDir2D * 0.05, footprint, warp, 307u, shapeBillow);
    relief = saturate(0.5 + (detailNoise - detailToSun) * 1.6 + (shape - bodyToSun) * 2.2);
    // Two shape taps toward the sun give soft self-shadowing across neighbouring clouds.
    const float shapeNear = skyCloudShape<ShadowNearOctaves>(
        shapePos + sunOffset * 0.16, footprint, warp, 307u, shapeBillow);
    const float shapeFar = skyCloudShape<ShadowFarOctaves>(
        shapePos + sunOffset * 0.42, footprint, warp, 307u, shapeBillow);
    const float shadowNear = smoothstep(threshold - 0.09, threshold + 0.34, shapeNear);
    const float shadowFar = smoothstep(threshold - 0.09, threshold + 0.34, shapeFar);
    shadow = saturate(shadowNear * 0.62 + shadowFar * 0.55);
  }
  return {density, shadow, relief};
}

inline float skyHenyeyGreenstein(float cosTheta, float g) {
  const float g2 = g * g;
  const float denom = max(1.0 + g2 - 2.0 * g * cosTheta, 1e-4);
  return (1.0 - g2) / (4.0 * 3.14159265359 * denom * sqrt(denom));
}

// Lit, translucent cloud colour (rgb) and coverage (a) for one view direction. skyColor is the
// clear-sky radiance behind the cloud in that direction; the caller blends with mix(bg, rgb, a).
// cloudLevel: 0 off, 1 low, 2 medium, 3 high, 4 ultra (uniform per draw).
inline float4 skyCloudLayer(float3 dir, float3 skyColor, float2 planePos, float footprint,
                            float cloudDistance, int cloudLevel,
                            constant FrameConstants& frame) {
  const float coverage = saturate(frame.skyParams1.y);
  const float cloudDensity = max(frame.skyParams1.z, 0.0);
  const float opacity = saturate(frame.skyParams3.x);
  if (cloudLevel <= 0 || dir.y <= 0.0005 || coverage <= 0.001 || cloudDensity <= 0.0001 ||
      opacity <= 0.0) {
    return float4(skyColor, 0.0);
  }
  const float fluffiness = saturate(frame.skyParams3.y);
  const SkyCloudMotion motion =
      skyCloudMotion(frame.params.w, max(frame.skyParams1.w, 0.0), frame.skyParams3.zw);
  const float3 toSun = safeNormalize(frame.sunDirectionToSun.xyz, float3(0.0, 1.0, 0.0));
  const float sunIlluminance = max(frame.skySunColorIlluminance.w, 0.0);
  const float day = saturate(sunIlluminance / 4.0);
  const float3 sunRadiance = frame.skySunColorIlluminance.rgb * sunIlluminance;
  const float2 sunOffset = toSun.xz * (1.0 / max(toSun.y, 0.15));
  // Horizontal direction toward the sun, scaled down as the sun climbs (no side light at noon).
  const float sunFlat = length(toSun.xz);
  const float2 sunDir2D = sunFlat > 1e-3 ? toSun.xz / sunFlat * saturate(sunFlat * 1.5) : float2(0.0);

  SkyCloudSample cloud;
  if (cloudLevel >= 4) {
    cloud = skyCloudSample<3, 3, 5, 4, 4, 3>(planePos, footprint, coverage, fluffiness, motion,
                                             sunOffset, sunDir2D);
  } else if (cloudLevel == 3) {
    cloud = skyCloudSample<3, 3, 4, 3, 2, 2>(planePos, footprint, coverage, fluffiness, motion,
                                             sunOffset, sunDir2D);
  } else if (cloudLevel == 2) {
    cloud = skyCloudSample<2, 2, 3, 3, 2, 2>(planePos, footprint, coverage, fluffiness, motion,
                                             sunOffset, sunDir2D);
  } else {
    cloud = skyCloudSample<1, 1, 2, 2, 1, 1>(planePos, footprint, coverage, fluffiness, motion,
                                             sunOffset, sunDir2D);
  }
  const float density = cloud.density;
  const float horizonT = saturate(dir.y / kCloudHorizonFade);
  const float horizonFade = horizonT * horizonT * (3.0 - 2.0 * horizonT);
  if (density <= 0.002 || horizonFade <= 0.0) {
    return float4(skyColor, 0.0);
  }

  const float tau = density * (0.35 + cloudDensity * 1.55);
  const float thickness = saturate(tau * 0.85);
  const float sunVisibility = exp(-cloud.shadow * (1.35 + 1.25 * saturate(cloudDensity)));
  const float edgeTransmit = exp(-thickness * 1.4);

  // Phase: strong forward lobe (silver lining when the sun is behind thin cloud edges) plus a
  // weak back lobe, relative to an isotropic medium.
  const float cosTheta = dot(dir, toSun);
  const float phase = (0.75 * skyHenyeyGreenstein(cosTheta, 0.65) +
                       0.25 * skyHenyeyGreenstein(cosTheta, -0.15)) * (4.0 * 3.14159265359);
  // Powder term: sunlit cloud interiors brighten as light scatters in, but very thin wisps
  // stay a little dim, which gives the puffs visible volume.
  const float powder = 1.0 - 0.45 * exp(-tau * 3.0);
  const float silverLining = phase * edgeTransmit;
  const float reliefLight = mix(1.0, 0.35 + 1.3 * cloud.relief, fluffiness);
  const float sunAmount =
      sunVisibility * powder * (0.30 + 0.70 * edgeTransmit) * 0.75 * reliefLight +
      sunVisibility * silverLining * 0.22;

  // Ambient: sky light from above and a little bounce from the ground below. Seen from below,
  // thick cores are lit mostly by the ground bounce, so cloud bases read grey and their thin
  // sunlit rims bright.
  const float3 skyAmbient = skyColor * 0.85 + float3(0.020, 0.024, 0.032) * (0.35 + 0.65 * day);
  const float3 groundBounce = sunRadiance * 0.035 * max(toSun.y, 0.0) + skyColor * 0.15;
  const float3 ambient = mix(skyAmbient, groundBounce + skyAmbient * 0.45, thickness * 0.7);
  const float3 cloudLit = ambient * (0.62 + 0.38 * (1.0 - 0.6 * thickness)) *
                              mix(1.0, 0.8 + 0.4 * cloud.relief, fluffiness) +
                          sunRadiance * (0.42 * sunAmount);

  // Aerial perspective: distant clouds dissolve into the horizon haze colour, and the layer
  // fades out fully by the horizon so it blends with the sky with no seam.
  const float haze = saturate((1.0 - exp(-cloudDistance / kCloudHazeDistance)) * 0.92);
  const float3 cloudColor = mix(cloudLit, skyColor, haze);
  // Translucent: even the densest cloud lets a little sky through (opacity), and thin cloud
  // lets through much more, so the layer reads as soft vapour rather than a painted sheet.
  const float alpha = saturate(1.0 - exp(-tau * 1.1)) * opacity * horizonFade;
  return float4(cloudColor, alpha);
}

// Approximate single-scattering Rayleigh + Mie atmosphere for directions above the horizon.
// The camera sits just above a spherical planet of radius 6360 km with a 100 km atmosphere.
inline float3 atmosphereScatterSky(float3 dir, constant FrameConstants& frame) {
  const float kPi = 3.14159265359;
  const float3 base = skyAmbientBase(frame);
  const float sunIlluminance = max(frame.skySunColorIlluminance.w, 0.0);
  if (sunIlluminance <= 0.0) {
    return base;
  }
  const float3 sunDir = safeNormalize(frame.sunDirectionToSun.xyz, float3(0.0, 1.0, 0.0));
  const float3 sunTint = frame.skySunColorIlluminance.rgb * sunIlluminance;

  const float3 betaR = float3(5.8e-6, 13.5e-6, 33.1e-6) * frame.skyParams0.y;
  const float betaM = 21.0e-6 * frame.skyParams0.x * frame.skyParams0.z;
  const float planetRadius = 6360000.0;
  const float atmosphereTop = planetRadius + 100000.0;
  const float rayleighHeight = 8000.0;
  const float mieHeight = 1200.0;

  const float originRadius = planetRadius + 10.0 + max(frame.cameraPosition.y, 0.0);
  const float3 origin = float3(0.0, originRadius, 0.0);
  const float b = dot(origin, dir);
  const float c = dot(origin, origin) - atmosphereTop * atmosphereTop;
  const float discriminant = b * b - c;
  if (discriminant <= 0.0) {
    return base;
  }
  const float tMax = -b + sqrt(discriminant);

  const float cosTheta = dot(dir, sunDir);
  const float phaseR = (3.0 / (16.0 * kPi)) * (1.0 + cosTheta * cosTheta);
  const float g = clamp(frame.skyParams0.w, -0.2, 0.95);
  const float g2 = g * g;
  const float mieDenom = 1.0 + g2 - 2.0 * g * cosTheta;
  const float phaseM = (1.0 - g2) / (4.0 * kPi * max(mieDenom * sqrt(mieDenom), 1e-4));

  const int viewSteps = 12;
  const int lightSteps = 6;
  const float dt = tMax / float(viewSteps);
  float3 sum = float3(0.0);
  float3 transmittance = float3(1.0);

  for (int i = 0; i < viewSteps; ++i) {
    const float t = (float(i) + 0.5) * dt;
    const float3 p = origin + dir * t;
    const float h = length(p) - planetRadius;
    if (h < 0.0) {
      continue;
    }
    const float densR = exp(-h / rayleighHeight);
    const float densM = exp(-h / mieHeight);

    const float bL = dot(p, sunDir);
    const float cL = dot(p, p) - atmosphereTop * atmosphereTop;
    const float discL = bL * bL - cL;
    const float tLight = max(0.0, -bL + sqrt(max(discL, 0.0)));
    const float dl = tLight / float(lightSteps);
    float tauR = 0.0;
    float tauM = 0.0;
    for (int j = 0; j < lightSteps; ++j) {
      const float t2 = (float(j) + 0.5) * dl;
      const float3 p2 = p + sunDir * t2;
      const float h2 = length(p2) - planetRadius;
      tauR += exp(-max(h2, 0.0) / rayleighHeight) * dl;
      tauM += exp(-max(h2, 0.0) / mieHeight) * dl;
    }
    const float3 sunTrans = exp(-(betaR * tauR + betaM * 1.11 * tauM));
    const float3 scatter = betaR * densR * phaseR + betaM * densM * phaseM;
    sum += transmittance * sunTrans * scatter * dt;
    transmittance *= exp(-(betaR * densR + betaM * 1.11 * densM) * dt);
  }
  return base + sum * sunTint * 2.0;
}

inline float3 atmosphereScatter(float3 direction, constant FrameConstants& frame) {
  const float3 dir = normalize(direction);
  const float3 base = skyAmbientBase(frame);
  if (dir.y >= 0.0) {
    return atmosphereScatterSky(dir, frame);
  }
  // Below the horizon the sky continues as distant aerial-perspective haze. It matches the
  // horizon glow exactly at dir.y == 0 and eases into a dimmer ground tint further down, so
  // the sky LUT has no hard step or flat dark slab across the horizon line.
  const float flatLen = length(dir.xz);
  const float3 horizonDir = flatLen > 1e-5 ? float3(dir.x / flatLen, 0.0, dir.z / flatLen)
                                           : float3(0.0, 0.0, 1.0);
  const float3 horizon = atmosphereScatterSky(horizonDir, frame);
  const float day = saturate(max(frame.skySunColorIlluminance.w, 0.0) / 4.0);
  const float3 groundTint = mix(float3(0.20, 0.23, 0.28), float3(0.25, 0.23, 0.21), 1.0 - day);
  const float3 ground = horizon * groundTint + base * (0.25 + 0.35 * day);
  return mix(horizon, ground, smoothstep(0.0, 0.55, -dir.y));
}

// ---- water ----

#define KESTREL_WATER_WAVE_COUNT 16

// One travelling wave, built on the CPU (see core/ocean_waves.hpp) so gameplay floats on exactly the
// surface drawn here. Phases already hold this frame's and the last frame's time.
struct WaterWaveGPU {
  float4 shape;   // xy direction (world x, z), z wavenumber, w amplitude
  float4 motion;  // x horizontal reach, y phase now, z phase last frame, w wavelength
};

struct WaveResult {
  float3 displacement;
  float3 previousDisplacement;
  float3 normal;
  float crest;  // how far the surface is squeezed together: 0 at rest, 1 about to fold
};

// `smallest` is the shortest wavelength that can be drawn here; shorter ones fade out.
inline WaveResult evaluateWaves(constant WaterWaveGPU* waves, float2 baseXZ, float smallest) {
  WaveResult result;
  result.displacement = float3(0.0);
  result.previousDisplacement = float3(0.0);
  float axx = 1.0;
  float azz = 1.0;
  float axz = 0.0;
  float ayx = 0.0;
  float ayz = 0.0;
  for (int i = 0; i < KESTREL_WATER_WAVE_COUNT; ++i) {
    const float keep = smoothstep(smallest * 0.5, smallest, waves[i].motion.w);
    if (keep <= 0.0) continue;
    const float2 dir = waves[i].shape.xy;
    const float k = waves[i].shape.z;
    const float amplitude = waves[i].shape.w * keep;
    const float reach = waves[i].motion.x * keep;
    const float along = k * dot(dir, baseXZ);
    const float s = sin(along + waves[i].motion.y);
    const float c = cos(along + waves[i].motion.y);
    result.displacement += float3(dir.x * reach * c, amplitude * s, dir.y * reach * c);
    const float before = along + waves[i].motion.z;
    result.previousDisplacement +=
        float3(dir.x * reach * cos(before), amplitude * sin(before), dir.y * reach * cos(before));
    const float pinch = k * reach * s;
    const float slope = k * amplitude * c;
    axx -= pinch * dir.x * dir.x;
    azz -= pinch * dir.y * dir.y;
    axz -= pinch * dir.x * dir.y;
    ayx += slope * dir.x;
    ayz += slope * dir.y;
  }
  result.normal = safeNormalize(cross(float3(axz, ayz, azz), float3(axx, ayx, axz)), float3(0.0, 1.0, 0.0));
  result.crest = saturate(1.0 - (axx * azz - axz * axz));
  return result;
}

inline float2 foamHash(float2 cell) {
  const float3 p = fract(float3(cell.xyx) * float3(0.1031, 0.1030, 0.0973));
  const float3 q = p + dot(p, p.yzx + 33.33);
  return fract((q.xx + q.yz) * q.zy);
}

// Sea foam is a net of bubbles around open holes: 1 on the threads, 0 in the holes.
inline float foamNet(float2 uv, float time) {
  const float2 cell = floor(uv);
  const float2 inside = fract(uv);
  float nearest = 8.0;
  float second = 8.0;
  for (int y = -1; y <= 1; ++y) {
    for (int x = -1; x <= 1; ++x) {
      const float2 offset = float2(float(x), float(y));
      const float2 seed = foamHash(cell + offset);
      const float2 point = offset + 0.5 + 0.38 * sin(time * 0.6 + 6.2831853 * seed) - inside;
      const float away = dot(point, point);
      if (away < nearest) {
        second = nearest;
        nearest = away;
      } else {
        second = min(second, away);
      }
    }
  }
  return 1.0 - smoothstep(0.02, 0.24, sqrt(second) - sqrt(nearest));
}

// ---- post ----

inline float3 linearToSrgb(float3 c) {
  const float3 lo = c * 12.92;
  const float3 hi = 1.055 * pow(max(c, float3(0.0)), float3(1.0 / 2.4)) - 0.055;
  return mix(lo, hi, step(float3(0.0031308), c));
}

inline float3 srgbToLinear(float3 c) {
  const float3 lo = c / 12.92;
  const float3 hi = pow((c + 0.055) / 1.055, float3(2.4));
  return mix(lo, hi, step(float3(0.04045), c));
}

inline float postInterleavedGradientNoise(float2 pixel) {
  return fract(52.9829189 * fract(dot(pixel, float2(0.06711056, 0.00583715))));
}

// Full-frame color grade in display sRGB space: tint, contrast around mid-grey, then saturation.
inline float3 applyPostGrade(float3 srgb, float contrast, float saturation, float3 tint) {
  float3 c = srgb * max(tint, float3(0.0));
  c = (c - 0.5) * max(contrast, 0.0) + 0.5;
  const float luma = dot(c, float3(0.2126, 0.7152, 0.0722));
  c = mix(float3(luma), c, max(saturation, 0.0));
  return clamp(c, 0.0, 1.0);
}

// ACES filmic curve (Narkowicz fit), as in Kestrel's tonemap pass.
inline float3 kestrelTonemap(float3 color, float exposure) {
  color = max(color, float3(0.0)) * max(exposure, 0.0) * 0.5;
  return clamp((color * (2.51 * color + 0.03)) / (color * (2.43 * color + 0.59) + 0.14), 0.0, 1.0);
}

// The whole sky in one direction: atmosphere, sun disk and clouds, scene-linear.
// planePos/footprint come from skyCloudPlanePos.
inline float3 kestrelSky(float3 dir, float footprint, constant FrameConstants& frame) {
  float3 sky = atmosphereScatter(dir, frame);
  const float3 toSun = safeNormalize(frame.sunDirectionToSun.xyz, float3(0.0, 1.0, 0.0));
  float3 color = sky;
  const float sunRadius = 0.53 * 3.14159265359 / 180.0;
  const float cosAngle = dot(dir, toSun);
  if (toSun.y > 0.0 && cosAngle > cos(sunRadius)) {
    const float r = saturate(acos(clamp(cosAngle, -1.0, 1.0)) / sunRadius);
    color += frame.skySunColorIlluminance.rgb * (frame.skyParams1.x * 40.0) * sqrt(max(1.0 - r * r, 0.0));
  }
  float cloudDistance = 0.0;
  const float2 planePos = skyCloudPlanePos(dir, frame.cameraPosition.xyz, cloudDistance);
  const float4 clouds = skyCloudLayer(dir, sky, planePos, footprint, cloudDistance,
                                      int(clamp(frame.skyParams2.w, 0.0, 4.0) + 0.5), frame);
  color = mix(color, clouds.rgb, clouds.a);
  return applyLookGrade(color, frame.skyGrade0, frame.skyGrade1);
}
"""#
}
#endif
