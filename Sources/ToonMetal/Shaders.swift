#if canImport(Metal)
import Foundation

/// Metal Shading Language source for the toon renderer.
///
/// It is compiled at runtime with `device.makeLibrary(source:options:)`, so
/// `swift build` works without Xcode's offline Metal compiler.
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
    };

    struct FrameUniforms {
        float4x4 viewProjection;
        float4 cameraPosition;
        float4 lightDirection;   // xyz = unit vector pointing TO the light
        float4 shade;            // x = outline width (world units), y = rim strength, z = rim power
    };

    struct ObjectUniforms {
        float4x4 model;
        float4x4 normalMatrix;   // inverse-transpose of model's upper-left 3x3
        float4 baseColor;        // linear RGBA from the glTF material
    };

    struct ToonVarying {
        float4 position [[position]];
        float3 worldPosition;
        float3 worldNormal;
        float4 baseColor;
    };

    // Pass 2: cel-shaded surface.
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
        return out;
    }

    fragment float4 toon_fragment(ToonVarying varying [[stage_in]],
                                  constant FrameUniforms &frame [[buffer(1)]])
    {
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

        float3 color = varying.baseColor.rgb * band;

        // Hard-stepped rim light on surfaces turned away from the camera.
        float rim = 1.0 - saturate(dot(N, V));
        float rimStep = smoothstep(0.55, 0.60, pow(rim, frame.shade.z));
        color += rimStep * frame.shade.y * float3(1.0, 0.96, 0.86);

        // Base colors are linear; the target is a plain bgra8Unorm texture,
        // so encode to sRGB here for both the window and the PNG export.
        color = pow(saturate(color), float3(1.0 / 2.2));
        return float4(color, 1.0);
    }

    // Pass 1: inverted-hull outline. Draws back faces only, pushed out along
    // the normal by the outline width.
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
    """#
}
#endif
