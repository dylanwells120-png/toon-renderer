import Foundation

/// One texture of the app's library (`library/textures`).
public struct LibraryTexture: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var category: String
    /// Size of one repeat in scene units (meters).
    public var tileSize: Float
    /// Linear color the picture is multiplied by to get its usual look.
    /// White for textures that carry their own colors.
    public var tint: [Float]

    public var tintColor: Vec3 {
        tint.count == 3 ? Vec3(tint[0], tint[1], tint[2]) : Vec3(1, 1, 1)
    }

    /// `tintColor` for 2D art, which is drawn in display (sRGB) colors.
    public var displayTint: Vec4 {
        func encode(_ c: Float) -> Float {
            min(max(c <= 0.0031308 ? c * 12.92 : 1.055 * Float(pow(Double(c), 1 / 2.4)) - 0.055, 0), 1)
        }
        let c = tintColor
        return Vec4(encode(c.x), encode(c.y), encode(c.z), 1)
    }
}

/// The surface and fabric textures that come with the app.
public final class TextureLibrary: Sendable {
    public static let shared = TextureLibrary(folder: defaultFolder())

    public let folder: URL?
    public let textures: [LibraryTexture]
    private let maps = LockedMaps()

    public init(folder: URL?) {
        self.folder = folder
        let index = folder?.appendingPathComponent("library.json")
        textures = index.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([LibraryTexture].self, from: $0) } ?? []
    }

    /// Finds a texture by id or name, ignoring case.
    public func texture(named raw: String) -> LibraryTexture? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let id = key.replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "-", with: "_")
        return textures.first { $0.id == id } ?? textures.first { $0.name.lowercased() == key }
    }

    /// Categories in library order, each with its textures.
    public var categories: [(name: String, textures: [LibraryTexture])] {
        var result: [(name: String, textures: [LibraryTexture])] = []
        for texture in textures {
            if let index = result.firstIndex(where: { $0.name == texture.category }) {
                result[index].textures.append(texture)
            } else {
                result.append((texture.category, [texture]))
            }
        }
        return result
    }

    public func colorURL(_ id: String) -> URL? {
        guard textures.contains(where: { $0.id == id }) else { return nil }
        return folder?.appendingPathComponent(id).appendingPathComponent("color.jpg")
    }

    /// The pictures of a texture, read once and then shared. The packing of
    /// `metallicRoughness` is red = occlusion, green = roughness.
    public func surfaceMaps(_ id: String) -> SurfaceMaps? {
        guard let folder, textures.contains(where: { $0.id == id }) else { return nil }
        return maps.value(for: id) {
            func picture(_ name: String) -> EncodedImage? {
                let url = folder.appendingPathComponent(id).appendingPathComponent(name + ".jpg")
                return (try? Data(contentsOf: url)).map { EncodedImage(name: "\(id)/\(name)", data: $0) }
            }
            return SurfaceMaps(
                baseColor: picture("color"), normal: picture("normal"), metallicRoughness: picture("surface"))
        }
    }

    /// Looks in the app bundle, next to the running tool, then up from the
    /// working folder and the tool (a source checkout).
    private static func defaultFolder() -> URL? {
        var candidates: [URL] = []
        if let path = ProcessInfo.processInfo.environment["TOON_LIBRARY_PATH"], !path.isEmpty {
            candidates.append(URL(fileURLWithPath: path))
        }
        if let resources = Bundle.main.resourceURL {
            candidates.append(resources.appendingPathComponent("library"))
        }
        for start in [
            Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent(),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath),
            URL(fileURLWithPath: #filePath).deletingLastPathComponent(),
        ] {
            guard var folder = start else { continue }
            for _ in 0..<6 {
                candidates.append(folder.appendingPathComponent("library"))
                folder.deleteLastPathComponent()
            }
        }
        return candidates.map { $0.appendingPathComponent("textures") }.first {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("library.json").path)
        }
    }

    private final class LockedMaps: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String: SurfaceMaps] = [:]

        func value(for id: String, make: () -> SurfaceMaps) -> SurfaceMaps {
            lock.lock()
            defer { lock.unlock() }
            if let value = values[id] { return value }
            let value = make()
            values[id] = value
            return value
        }
    }
}
