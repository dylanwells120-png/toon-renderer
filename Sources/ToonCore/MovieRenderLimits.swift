import Foundation

/// Output size for a movie frame.
public struct MovieVideoSize: Equatable, Sendable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

/// Errors raised while counting movie frames against a limit.
public enum MovieFrameLimitError: Error, Equatable, Sendable {
    case invalidClipRange
    case tooManyFrames(limit: Int)
}

/// Limits and sizing rules shared by movie previews and full movie exports.
public enum MovieRenderLimits {
    /// The largest width or height of a movie preview, in pixels.
    public static let previewMaximumDimension = 960
    /// The most frames a movie preview can contain.
    public static let previewMaximumFrames = 3_600
    /// The most frames a full movie export can contain.
    public static let fullMaximumFrames = 1_000_000

    public static func maximumFrames(isPreview: Bool) -> Int {
        isPreview ? previewMaximumFrames : fullMaximumFrames
    }

    /// Scales frame dimensions down so the longest side fits `maximumDimension`.
    /// Preview sizes round down to even values; full exports round odd
    /// dimensions up. Both are at least 2 pixels and never upscale.
    public static func outputSize(
        width: Int,
        height: Int,
        maximumDimension: Int?
    ) -> MovieVideoSize {
        let longestSide = max(1, max(width, height))
        let scale: Double
        if let maximumDimension {
            scale = min(1, Double(maximumDimension) / Double(longestSide))
        } else {
            scale = 1
        }
        return MovieVideoSize(
            width: dimension(width, scale: scale, roundUp: maximumDimension == nil),
            height: dimension(height, scale: scale, roundUp: maximumDimension == nil)
        )
    }

    /// Adds clip frame counts and rejects invalid ranges, overflow, or more
    /// than `limit` frames.
    public static func totalFrames(of clips: [MovieClip], limit: Int) throws -> Int {
        var total = 0
        for clip in clips {
            guard let count = clip.frameCount else {
                throw MovieFrameLimitError.invalidClipRange
            }
            let sum = total.addingReportingOverflow(count)
            guard !sum.overflow, sum.partialValue <= limit else {
                throw MovieFrameLimitError.tooManyFrames(limit: limit)
            }
            total = sum.partialValue
        }
        return total
    }

    private static func dimension(_ value: Int, scale: Double, roundUp: Bool) -> Int {
        let scaled = max(2, Int((Double(value) * scale).rounded(.down)))
        let even = roundUp && scaled.isMultiple(of: 2) == false ? scaled + 1 : scaled - scaled % 2
        return max(2, even)
    }
}
