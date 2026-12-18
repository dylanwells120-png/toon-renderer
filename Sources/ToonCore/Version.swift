import Foundation

/// Version shown in the window and the About panel. `scripts/install_app.sh`
/// reads these values into the app bundle's `Info.plist`.
public enum ToonStudioVersion {
    public static let name = "Toon Studio"
    public static let version = "0.30.2"
    public static let build = "42"
    public static var displayString: String { "\(name) \(version)" }
}
