import Foundation

/// Version shown in the window and the About panel. `scripts/install_app.sh`
/// reads these values into the app bundle's `Info.plist`.
public enum ToonStudioVersion {
    public static let name = "Toon Studio"
    public static let version = "0.17.0"
    public static let build = "25"
    public static var displayString: String { "\(name) \(version)" }
}
