@preconcurrency import AVFoundation
import CoreGraphics
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

@main
struct OptimizedWallpaperMovieCacheSmokeTest {
    private static let fixtureWidth = 1_931
    private static let fixtureHeight = 65
    private static let frameDelays = [0.02, 0.02, 0.02, 0.12, 0.18, 0.11]

    static func main() async {
        do {
            try await run()
            print("OptimizedWallpaperMovieCache smoke test passed")
        } catch {
            FileHandle.standardError.write(
                Data("OptimizedWallpaperMovieCache smoke test failed: \(error)\n".utf8)
            )
            exit(EXIT_FAILURE)
        }
    }

    private static func run() async throws {
        let fileManager = FileManager.default
        let temporaryRoot = fileManager.temporaryDirectory
            .appendingPathComponent(
                "OptimizedWallpaperMovieCacheSmokeTest-\(UUID().uuidString)",
                isDirectory: true
            )
        defer {
            try? fileManager.removeItem(at: temporaryRoot)
        }

        let fixtureURL = temporaryRoot.appendingPathComponent("variable-delays.gif")
        let cacheDirectory = temporaryRoot.appendingPathComponent("cache", isDirectory: true)
        try fileManager.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        try createAnimatedGIFFixture(at: fixtureURL)

        let originalDuration = try gifLoopDuration(at: fixtureURL)
        try require(originalDuration > 0, "GIF fixture has a non-positive duration")
        try require(
            frameDelays.contains { $0 < 1.0 / Double(
                OptimizedWallpaperMovieCache.Profile.balanced.maximumFrameRate
            ) },
            "GIF fixture does not contain a short frame burst"
        )

        let cache = OptimizedWallpaperMovieCache(cacheDirectory: cacheDirectory)
        let firstURL = try await cache.movieURL(forGIFAt: fixtureURL)

        let firstAttributes = try fileManager.attributesOfItem(atPath: firstURL.path)
        let firstSize = (firstAttributes[.size] as? NSNumber)?.uint64Value ?? 0
        try require(fileManager.fileExists(atPath: firstURL.path), "movie output is missing")
        try require(firstSize > 0, "movie output is empty")

        let asset = AVURLAsset(url: firstURL)
        let playable = try await asset.load(.isPlayable)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        try require(playable, "movie asset is not playable")
        try require(!videoTracks.isEmpty, "movie has no video track")

        let naturalSize = try await videoTracks[0].load(.naturalSize)
        let width = Int(abs(naturalSize.width).rounded())
        let height = Int(abs(naturalSize.height).rounded())
        let maximumDimension =
            OptimizedWallpaperMovieCache.Profile.balanced.maximumDimension
        try require(width > 0 && height > 0, "video track has invalid dimensions")
        try require(width.isMultiple(of: 2), "video width \(width) is not even")
        try require(height.isMultiple(of: 2), "video height \(height) is not even")
        try require(
            max(width, height) <= maximumDimension,
            "video dimensions \(width)x\(height) exceed balanced maximum \(maximumDimension)"
        )
        try verifyMovieOrientation(movieURL: firstURL, sourceGIFURL: fixtureURL)

        let movieDuration = try await asset.load(.duration).seconds
        let durationTolerance = max(0.05, originalDuration * 0.05)
        try require(
            movieDuration.isFinite && movieDuration > 0,
            "movie has an invalid duration: \(movieDuration)"
        )
        try require(
            abs(movieDuration - originalDuration) <= durationTolerance,
            "movie duration \(movieDuration) differs from GIF duration "
                + "\(originalDuration) by more than \(durationTolerance) seconds"
        )

        // A recognizable old timestamp makes cache reuse observable even on file
        // systems whose modification timestamps have coarse resolution.
        let sentinelModificationDate = Date(timeIntervalSince1970: 946_684_800)
        try fileManager.setAttributes(
            [.modificationDate: sentinelModificationDate],
            ofItemAtPath: firstURL.path
        )
        let secondURL = try await cache.movieURL(forGIFAt: fixtureURL)
        let secondAttributes = try fileManager.attributesOfItem(atPath: secondURL.path)
        let secondModificationDate = try requireValue(
            secondAttributes[.modificationDate] as? Date,
            "cached movie has no modification date"
        )

        try require(
            secondURL.standardizedFileURL == firstURL.standardizedFileURL,
            "second cache lookup returned a different URL"
        )
        try require(
            abs(secondModificationDate.timeIntervalSince(sentinelModificationDate)) < 1,
            "second cache lookup rewrote the existing movie"
        )

        let partialMovies = try partialMovieURLs(in: cacheDirectory, fileManager: fileManager)
        try require(
            partialMovies.isEmpty,
            "partial movies remain in cache: \(partialMovies.map(\.lastPathComponent))"
        )
    }

    private static func createAnimatedGIFFixture(at url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.gif.identifier as CFString,
            frameDelays.count,
            nil
        ) else {
            throw SmokeTestError.failure("could not create GIF destination")
        }

        let gifProperties: [CFString: Any] = [
            kCGImagePropertyGIFLoopCount: 0
        ]
        CGImageDestinationSetProperties(
            destination,
            [kCGImagePropertyGIFDictionary: gifProperties] as CFDictionary
        )

        for (index, delay) in frameDelays.enumerated() {
            let image = try fixtureImage(frameIndex: index)
            let frameGIFProperties: [CFString: Any] = [
                kCGImagePropertyGIFDelayTime: delay,
                kCGImagePropertyGIFUnclampedDelayTime: delay
            ]
            let frameProperties: [CFString: Any] = [
                kCGImagePropertyGIFDictionary: frameGIFProperties
            ]
            CGImageDestinationAddImage(
                destination,
                image,
                frameProperties as CFDictionary
            )
        }

        try require(CGImageDestinationFinalize(destination), "could not finalize GIF fixture")
    }

    private static func fixtureImage(frameIndex: Int) throws -> CGImage {
        guard
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil,
                width: fixtureWidth,
                height: fixtureHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            throw SmokeTestError.failure("could not create fixture bitmap context")
        }

        let colors: [(CGFloat, CGFloat, CGFloat)] = [
            (0.85, 0.12, 0.12),
            (0.95, 0.48, 0.08),
            (0.90, 0.78, 0.10),
            (0.16, 0.72, 0.28),
            (0.12, 0.46, 0.88),
            (0.50, 0.20, 0.78)
        ]
        let color = colors[frameIndex % colors.count]
        context.setFillColor(
            CGColor(
                colorSpace: colorSpace,
                components: [color.0, color.1, color.2, 1]
            )!
        )
        context.fill(
            CGRect(x: 0, y: 0, width: fixtureWidth, height: fixtureHeight)
        )

        let stripeWidth = fixtureWidth / frameDelays.count
        context.setFillColor(CGColor.white)
        context.fill(
            CGRect(
                x: frameIndex * stripeWidth,
                y: 0,
                width: stripeWidth,
                height: fixtureHeight
            )
        )

        // Persistent, asymmetric corner markers make vertical inversion and
        // horizontal mirroring observable in the encoded movie.
        let markerWidth = fixtureWidth / 10
        let markerHeight = fixtureHeight / 3
        let markers: [(CGRect, CGColor)] = [
            (
                CGRect(x: 0, y: 0, width: markerWidth, height: markerHeight),
                CGColor(colorSpace: colorSpace, components: [1, 0, 0, 1])!
            ),
            (
                CGRect(
                    x: fixtureWidth - markerWidth,
                    y: 0,
                    width: markerWidth,
                    height: markerHeight
                ),
                CGColor(colorSpace: colorSpace, components: [0, 1, 0, 1])!
            ),
            (
                CGRect(
                    x: 0,
                    y: fixtureHeight - markerHeight,
                    width: markerWidth,
                    height: markerHeight
                ),
                CGColor(colorSpace: colorSpace, components: [0, 0, 1, 1])!
            ),
            (
                CGRect(
                    x: fixtureWidth - markerWidth,
                    y: fixtureHeight - markerHeight,
                    width: markerWidth,
                    height: markerHeight
                ),
                CGColor(colorSpace: colorSpace, components: [1, 1, 0, 1])!
            )
        ]
        for (rect, markerColor) in markers {
            context.setFillColor(markerColor)
            context.fill(rect)
        }

        guard let image = context.makeImage() else {
            throw SmokeTestError.failure("could not create fixture image")
        }
        return image
    }

    private static func verifyMovieOrientation(
        movieURL: URL,
        sourceGIFURL: URL
    ) throws {
        guard
            let source = CGImageSourceCreateWithURL(sourceGIFURL as CFURL, nil),
            let sourceFrame = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            throw SmokeTestError.failure("could not read source frame for orientation check")
        }

        let imageGenerator = AVAssetImageGenerator(asset: AVURLAsset(url: movieURL))
        imageGenerator.appliesPreferredTrackTransform = true
        let movieFrame = try imageGenerator.copyCGImage(at: .zero, actualTime: nil)

        let samplePoints = [
            CGPoint(x: 0.03, y: 0.10),
            CGPoint(x: 0.97, y: 0.10),
            CGPoint(x: 0.03, y: 0.90),
            CGPoint(x: 0.97, y: 0.90)
        ]
        for point in samplePoints {
            let sourceColor = try sampleColor(in: sourceFrame, at: point)
            let movieColor = try sampleColor(in: movieFrame, at: point)
            let difference = zip(sourceColor, movieColor)
                .map { abs(Int($0) - Int($1)) }
                .reduce(0, +)
            try require(
                difference < 120,
                "movie orientation differs from source at \(point): "
                    + "source \(sourceColor), movie \(movieColor)"
            )
        }
    }

    private static func sampleColor(
        in image: CGImage,
        at normalizedPoint: CGPoint
    ) throws -> [UInt8] {
        let x = min(
            image.width - 1,
            max(0, Int(CGFloat(image.width) * normalizedPoint.x))
        )
        let y = min(
            image.height - 1,
            max(0, Int(CGFloat(image.height) * normalizedPoint.y))
        )
        guard let sample = image.cropping(
            to: CGRect(x: x, y: y, width: 1, height: 1)
        ) else {
            throw SmokeTestError.failure("could not crop orientation sample")
        }

        var pixel = [UInt8](repeating: 0, count: 4)
        guard
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: &pixel,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            throw SmokeTestError.failure("could not create orientation sample context")
        }

        context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Array(pixel.prefix(3))
    }

    private static func gifLoopDuration(at url: URL) throws -> Double {
        guard
            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            CGImageSourceGetType(source) == UTType.gif.identifier as CFString
        else {
            throw SmokeTestError.failure("could not reopen GIF fixture")
        }

        let frameCount = CGImageSourceGetCount(source)
        try require(
            frameCount == frameDelays.count,
            "GIF fixture contains \(frameCount) frames instead of \(frameDelays.count)"
        )

        return try (0..<frameCount).reduce(0.0) { duration, index in
            guard
                let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil)
                    as? [CFString: Any],
                let gifProperties = properties[kCGImagePropertyGIFDictionary]
                    as? [CFString: Any],
                let delay = (
                    gifProperties[kCGImagePropertyGIFUnclampedDelayTime]
                        ?? gifProperties[kCGImagePropertyGIFDelayTime]
                ) as? NSNumber
            else {
                throw SmokeTestError.failure("GIF frame \(index) has no delay")
            }
            return duration + delay.doubleValue
        }
    }

    private static func partialMovieURLs(
        in directory: URL,
        fileManager: FileManager
    ) throws -> [URL] {
        guard fileManager.fileExists(atPath: directory.path) else {
            return []
        }

        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey]
        ) else {
            throw SmokeTestError.failure("could not inspect cache directory")
        }

        return enumerator.compactMap { entry in
            guard let url = entry as? URL, url.lastPathComponent.hasSuffix(".partial.mov") else {
                return nil
            }
            return url
        }
    }

    private static func require(
        _ condition: @autoclosure () -> Bool,
        _ message: @autoclosure () -> String
    ) throws {
        guard condition() else {
            throw SmokeTestError.failure(message())
        }
    }

    private static func requireValue<T>(
        _ value: T?,
        _ message: @autoclosure () -> String
    ) throws -> T {
        guard let value else {
            throw SmokeTestError.failure(message())
        }
        return value
    }

    private enum SmokeTestError: Error, CustomStringConvertible {
        case failure(String)

        var description: String {
            switch self {
            case .failure(let message):
                return message
            }
        }
    }
}
