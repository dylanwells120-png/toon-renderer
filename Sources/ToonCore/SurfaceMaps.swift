import Foundation

/// An encoded picture (PNG, JPEG, ...) carried by a model. A reference type,
/// so meshes that are copied every frame share one picture, and the renderer
/// can keep one GPU texture per picture.
public final class EncodedImage: Equatable, Sendable {
    public let name: String
    public let data: Data

    public init(name: String, data: Data) {
        self.name = name
        self.data = data
    }

    public static func == (a: EncodedImage, b: EncodedImage) -> Bool {
        a === b || (a.name == b.name && a.data == b.data)
    }
}

/// The pictures a model wraps around one mesh part. They multiply the
/// matching values of the part's `Material`.
public struct SurfaceMaps: Equatable, Sendable {
    public var baseColor: EncodedImage?
    public var normal: EncodedImage?
    /// glTF packing: green = roughness, blue = metallic.
    public var metallicRoughness: EncodedImage?
    public var emissive: EncodedImage?
    public var normalScale: Float
    /// Pixels with less alpha than this are cut out. 0 keeps everything.
    public var alphaCutoff: Float
    public var isDoubleSided: Bool

    public init(
        baseColor: EncodedImage? = nil,
        normal: EncodedImage? = nil,
        metallicRoughness: EncodedImage? = nil,
        emissive: EncodedImage? = nil,
        normalScale: Float = 1,
        alphaCutoff: Float = 0,
        isDoubleSided: Bool = false
    ) {
        self.baseColor = baseColor
        self.normal = normal
        self.metallicRoughness = metallicRoughness
        self.emissive = emissive
        self.normalScale = normalScale
        self.alphaCutoff = alphaCutoff
        self.isDoubleSided = isDoubleSided
    }

    public var isEmpty: Bool {
        baseColor == nil && normal == nil && metallicRoughness == nil && emissive == nil
            && !isDoubleSided
    }
}
