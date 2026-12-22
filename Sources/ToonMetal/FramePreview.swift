import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A rendered still made small enough to send back to an AI client.
public enum FramePreview {
    /// `image_base64` and `mime_type`, which the MCP server turns into image
    /// content. Empty when the file cannot be read as an image.
    public static func fields(pngAt url: URL, maximumDimension: Int = 1280) -> [String: Any] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: maximumDimension,
              ] as CFDictionary) else { return [:] }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.png.identifier as CFString, 1, nil) else { return [:] }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return [:] }
        return ["image_base64": (data as Data).base64EncodedString(), "mime_type": "image/png"]
    }
}
