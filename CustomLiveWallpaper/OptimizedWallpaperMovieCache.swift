@preconcurrency import AVFoundation
import CoreGraphics
import CoreVideo
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Produces loop-sized, hardware-decodable movies for GIF wallpapers.
///
/// The returned movie contains one complete GIF animation cycle. Playback is
/// expected to loop it with `AVPlayerLooper`.
actor OptimizedWallpaperMovieCache {
    struct Profile: Hashable, Sendable {
        static let balanced = Profile(
            maximumDimension: 1_920,
            maximumFrameRate: 20,
            bitsPerPixelPerSecond: 0.10
        )

        let maximumDimension: Int
        let maximumFrameRate: Int
        let bitsPerPixelPerSecond: Double

        init(
            maximumDimension: Int,
            maximumFrameRate: Int,
            bitsPerPixelPerSecond: Double
        ) {
            precondition(maximumDimension >= 2)
            precondition(maximumFrameRate > 0)
            precondition(bitsPerPixelPerSecond > 0)

            self.maximumDimension = maximumDimension
            self.maximumFrameRate = maximumFrameRate
            self.bitsPerPixelPerSecond = bitsPerPixelPerSecond
        }

        fileprivate var cacheDescription: String {
            [
                "pipeline=\(GIFMovieTranscoder.pipelineVersion)",
                "maxDimension=\(maximumDimension)",
                "maxFrameRate=\(maximumFrameRate)",
                "bitsPerPixelPerSecond=\(bitsPerPixelPerSecond.bitPattern)",
                "codec=h264",
                "container=mov",
                "background=black"
            ].joined(separator: "\n")
        }
    }

    enum CacheError: LocalizedError {
        case sourceDoesNotExist
        case sourceIsNotAFile
        case unsupportedSource
        case invalidAnimation
        case couldNotCreateCacheDirectory
        case couldNotCreatePixelBuffer
        case couldNotCreateBitmapContext
        case couldNotAddWriterInput
        case writerFailed(String)

        var errorDescription: String? {
            switch self {
            case .sourceDoesNotExist:
                return "The selected wallpaper no longer exists."
            case .sourceIsNotAFile:
                return "The selected wallpaper is not a regular file."
            case .unsupportedSource:
                return "The selected wallpaper is not a readable GIF."
            case .invalidAnimation:
                return "The GIF does not contain a valid animation."
            case .couldNotCreateCacheDirectory:
                return "The optimized wallpaper cache could not be created."
            case .couldNotCreatePixelBuffer:
                return "A video frame buffer could not be created."
            case .couldNotCreateBitmapContext:
                return "A video frame drawing context could not be created."
            case .couldNotAddWriterInput:
                return "The video encoder could not be configured."
            case .writerFailed(let message):
                return "The optimized wallpaper movie could not be written: \(message)"
            }
        }
    }

    static let shared = OptimizedWallpaperMovieCache()

    private let fileManager: FileManager
    private let cacheDirectory: URL
    private var inFlightConversions: [String: Task<URL, Error>] = [:]

    init(fileManager: FileManager = .default, cacheDirectory: URL? = nil) {
        self.fileManager = fileManager

        if let cacheDirectory {
            self.cacheDirectory = cacheDirectory
        } else {
            let root = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            let appIdentifier = Bundle.main.bundleIdentifier ?? "CustomLiveWallpaper"
            self.cacheDirectory = root
                .appendingPathComponent(appIdentifier, isDirectory: true)
                .appendingPathComponent("OptimizedWallpapers-v\(GIFMovieTranscoder.pipelineVersion)", isDirectory: true)
        }
    }

    /// Returns a cached movie URL, creating it off the main actor when needed.
    func movieURL(
        forGIFAt sourceURL: URL,
        profile: Profile = .balanced
    ) async throws -> URL {
        let source = sourceURL.standardizedFileURL.resolvingSymlinksInPath()
        let cacheKey = try makeCacheKey(for: source, profile: profile)
        let outputURL = cacheDirectory
            .appendingPathComponent(cacheKey, isDirectory: false)
            .appendingPathExtension("mov")

        if isUsableCachedMovie(at: outputURL) {
            return outputURL
        }

        if let existingTask = inFlightConversions[cacheKey] {
            return try await existingTask.value
        }

        do {
            try fileManager.createDirectory(
                at: cacheDirectory,
                withIntermediateDirectories: true
            )
        } catch {
            throw CacheError.couldNotCreateCacheDirectory
        }

        let task = Task.detached(priority: .utility) {
            try await GIFMovieTranscoder.transcode(
                sourceURL: source,
                destinationURL: outputURL,
                profile: profile
            )
            return outputURL
        }
        inFlightConversions[cacheKey] = task

        defer {
            inFlightConversions[cacheKey] = nil
        }

        return try await task.value
    }

    private func makeCacheKey(for sourceURL: URL, profile: Profile) throws -> String {
        guard fileManager.fileExists(atPath: sourceURL.path) else {
            throw CacheError.sourceDoesNotExist
        }

        let attributes = try fileManager.attributesOfItem(atPath: sourceURL.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            throw CacheError.sourceIsNotAFile
        }

        let size = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
        let modificationDate = attributes[.modificationDate] as? Date
        let creationDate = attributes[.creationDate] as? Date
        let fileNumber = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        let systemNumber = (attributes[.systemNumber] as? NSNumber)?.uint64Value ?? 0

        let identity = [
            "url=\(sourceURL.absoluteString)",
            "size=\(size)",
            "modified=\(dateIdentity(modificationDate))",
            "created=\(dateIdentity(creationDate))",
            "fileNumber=\(fileNumber)",
            "systemNumber=\(systemNumber)",
            profile.cacheDescription
        ].joined(separator: "\n")

        return SHA256.hash(data: Data(identity.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private func dateIdentity(_ date: Date?) -> String {
        guard let date else { return "unknown" }
        return String(date.timeIntervalSince1970.bitPattern)
    }

    private func isUsableCachedMovie(at url: URL) -> Bool {
        guard
            let attributes = try? fileManager.attributesOfItem(atPath: url.path),
            attributes[.type] as? FileAttributeType == .typeRegular,
            let size = attributes[.size] as? NSNumber
        else {
            return false
        }

        return size.uint64Value > 0
    }
}

private enum GIFMovieTranscoder {
    static let pipelineVersion = 3

    private struct GIFFrame {
        let sourceIndex: Int
        let presentationTime: Double
    }

    private struct Animation {
        let imageSource: CGImageSource
        let width: Int
        let height: Int
        let frames: [GIFFrame]
        let duration: Double
    }

    static func transcode(
        sourceURL: URL,
        destinationURL: URL,
        profile: OptimizedWallpaperMovieCache.Profile
    ) async throws {
        let temporaryURL = destinationURL
            .deletingLastPathComponent()
            .appendingPathComponent(".\(UUID().uuidString).partial.mov")

        try? FileManager.default.removeItem(at: temporaryURL)

        do {
            let animation = try readAnimation(at: sourceURL, profile: profile)
            try await write(
                animation: animation,
                to: temporaryURL,
                profile: profile
            )
            try publish(temporaryURL: temporaryURL, destinationURL: destinationURL)
        } catch {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw error
        }
    }

    private static func readAnimation(
        at sourceURL: URL,
        profile: OptimizedWallpaperMovieCache.Profile
    ) throws -> Animation {
        guard
            let imageSource = CGImageSourceCreateWithURL(
                sourceURL as CFURL,
                [kCGImageSourceTypeIdentifierHint: UTType.gif.identifier] as CFDictionary
            ),
            CGImageSourceGetType(imageSource) == UTType.gif.identifier as CFString
        else {
            throw OptimizedWallpaperMovieCache.CacheError.unsupportedSource
        }

        let frameCount = CGImageSourceGetCount(imageSource)
        guard
            frameCount > 0,
            let firstImage = CGImageSourceCreateImageAtIndex(imageSource, 0, nil),
            firstImage.width > 0,
            firstImage.height > 0
        else {
            throw OptimizedWallpaperMovieCache.CacheError.invalidAnimation
        }

        let durations = (0..<frameCount).map {
            frameDuration(at: $0, in: imageSource)
        }
        let totalDuration = durations.reduce(0, +)
        guard totalDuration.isFinite, totalDuration > 0 else {
            throw OptimizedWallpaperMovieCache.CacheError.invalidAnimation
        }

        let sourceProperties = CGImageSourceCopyProperties(imageSource, nil)
            as? [CFString: Any]
        let canvasWidth = (sourceProperties?[kCGImagePropertyPixelWidth] as? NSNumber)?
            .intValue ?? firstImage.width
        let canvasHeight = (sourceProperties?[kCGImagePropertyPixelHeight] as? NSNumber)?
            .intValue ?? firstImage.height
        let outputSize = scaledSize(
            width: canvasWidth,
            height: canvasHeight,
            maximumDimension: profile.maximumDimension
        )
        let frames = outputFrames(
            durations: durations,
            totalDuration: totalDuration,
            maximumFrameRate: profile.maximumFrameRate
        )
        guard !frames.isEmpty else {
            throw OptimizedWallpaperMovieCache.CacheError.invalidAnimation
        }

        return Animation(
            imageSource: imageSource,
            width: outputSize.width,
            height: outputSize.height,
            frames: frames,
            duration: totalDuration
        )
    }

    private static func frameDuration(at index: Int, in source: CGImageSource) -> Double {
        guard
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil)
                as? [CFString: Any],
            let gifProperties = properties[kCGImagePropertyGIFDictionary]
                as? [CFString: Any]
        else {
            return 0.1
        }

        let unclamped = gifProperties[kCGImagePropertyGIFUnclampedDelayTime] as? NSNumber
        let clamped = gifProperties[kCGImagePropertyGIFDelayTime] as? NSNumber
        let reportedDuration = (unclamped ?? clamped)?.doubleValue ?? 0.1

        // Zero-length frames are not representable on a media timeline. ImageIO
        // and browsers commonly treat absent or invalid GIF delays as 100 ms.
        guard reportedDuration.isFinite, reportedDuration > 0 else {
            return 0.1
        }
        return reportedDuration
    }

    private static func outputFrames(
        durations: [Double],
        totalDuration: Double,
        maximumFrameRate: Int
    ) -> [GIFFrame] {
        let sampleInterval = 1.0 / Double(maximumFrameRate)
        if durations.allSatisfy({ $0 >= sampleInterval }) {
            var time = 0.0
            return durations.enumerated().map { index, duration in
                defer { time += duration }
                return GIFFrame(sourceIndex: index, presentationTime: time)
            }
        }

        var sampledFrames: [GIFFrame] = []
        var sampleTime = 0.0
        var sourceIndex = 0
        var sourceEndTime = durations[0]

        while sampleTime < totalDuration {
            while sourceIndex < durations.count - 1, sampleTime >= sourceEndTime {
                sourceIndex += 1
                sourceEndTime += durations[sourceIndex]
            }

            if sampledFrames.last?.sourceIndex != sourceIndex {
                sampledFrames.append(
                    GIFFrame(sourceIndex: sourceIndex, presentationTime: sampleTime)
                )
            }
            sampleTime += sampleInterval
        }

        return sampledFrames
    }

    private static func scaledSize(
        width: Int,
        height: Int,
        maximumDimension: Int
    ) -> (width: Int, height: Int) {
        let largestDimension = max(width, height)
        let scale = min(1, Double(maximumDimension) / Double(largestDimension))

        // H.264 encoders are most reliable with even frame dimensions.
        let scaledWidth = max(2, Int((Double(width) * scale).rounded()) & ~1)
        let scaledHeight = max(2, Int((Double(height) * scale).rounded()) & ~1)
        return (scaledWidth, scaledHeight)
    }

    private static func write(
        animation: Animation,
        to outputURL: URL,
        profile: OptimizedWallpaperMovieCache.Profile
    ) async throws {
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        let bitRate = max(
            1_000_000,
            Int(
                Double(animation.width)
                    * Double(animation.height)
                    * Double(profile.maximumFrameRate)
                    * profile.bitsPerPixelPerSecond
            )
        )
        let outputSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: animation.width,
            AVVideoHeightKey: animation.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitRate,
                AVVideoExpectedSourceFrameRateKey: profile.maximumFrameRate,
                AVVideoMaxKeyFrameIntervalKey: profile.maximumFrameRate * 2
            ]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: outputSettings)
        input.expectsMediaDataInRealTime = false

        let pixelBufferAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: animation.width,
            kCVPixelBufferHeightKey as String: animation.height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: pixelBufferAttributes
        )

        guard writer.canAdd(input) else {
            throw OptimizedWallpaperMovieCache.CacheError.couldNotAddWriterInput
        }
        writer.add(input)

        guard writer.startWriting() else {
            throw writerError(writer)
        }
        writer.startSession(atSourceTime: .zero)

        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, Error>) in
            let queue = DispatchQueue(
                label: "com.customlivewallpaper.gif-transcoder",
                qos: .utility
            )
            var frameCursor = 0
            var didFinish = false

            input.requestMediaDataWhenReady(on: queue) {
                guard !didFinish else { return }

                while input.isReadyForMoreMediaData, frameCursor < animation.frames.count {
                    let frame = animation.frames[frameCursor]

                    do {
                        try autoreleasepool {
                            guard let image = CGImageSourceCreateImageAtIndex(
                                animation.imageSource,
                                frame.sourceIndex,
                                [
                                    kCGImageSourceShouldCache: false,
                                    kCGImageSourceShouldCacheImmediately: false
                                ] as CFDictionary
                            ) else {
                                throw OptimizedWallpaperMovieCache.CacheError.invalidAnimation
                            }

                            guard let pool = adaptor.pixelBufferPool else {
                                throw OptimizedWallpaperMovieCache.CacheError.couldNotCreatePixelBuffer
                            }

                            var optionalPixelBuffer: CVPixelBuffer?
                            let result = CVPixelBufferPoolCreatePixelBuffer(
                                kCFAllocatorDefault,
                                pool,
                                &optionalPixelBuffer
                            )
                            guard
                                result == kCVReturnSuccess,
                                let pixelBuffer = optionalPixelBuffer
                            else {
                                throw OptimizedWallpaperMovieCache.CacheError.couldNotCreatePixelBuffer
                            }

                            try draw(
                                image,
                                into: pixelBuffer,
                                width: animation.width,
                                height: animation.height
                            )
                            let presentationTime = CMTime(
                                seconds: frame.presentationTime,
                                preferredTimescale: 60_000
                            )
                            guard adaptor.append(
                                pixelBuffer,
                                withPresentationTime: presentationTime
                            ) else {
                                throw writerError(writer)
                            }
                        }
                    } catch {
                        didFinish = true
                        input.markAsFinished()
                        writer.cancelWriting()
                        continuation.resume(throwing: error)
                        return
                    }

                    frameCursor += 1
                }

                guard frameCursor == animation.frames.count else {
                    return
                }

                didFinish = true
                input.markAsFinished()
                writer.endSession(
                    atSourceTime: CMTime(
                        seconds: animation.duration,
                        preferredTimescale: 60_000
                    )
                )
                writer.finishWriting {
                    if writer.status == .completed {
                        continuation.resume()
                    } else {
                        continuation.resume(throwing: writerError(writer))
                    }
                }
            }
        }
    }

    private static func draw(
        _ image: CGImage,
        into pixelBuffer: CVPixelBuffer,
        width: Int,
        height: Int
    ) throws {
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard
            let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer),
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                space: colorSpace,
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue
                    | CGImageAlphaInfo.premultipliedFirst.rawValue
            )
        else {
            throw OptimizedWallpaperMovieCache.CacheError.couldNotCreateBitmapContext
        }

        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(CGColor.black)
        context.fill(bounds)

        // Drawing directly into the bitmap context produces the row order
        // expected by AVAssetWriter. Applying the usual AppKit-to-Quartz
        // coordinate flip here would invert the encoded video vertically.
        context.setBlendMode(.normal)
        context.interpolationQuality = .high
        context.draw(image, in: bounds)
    }

    private static func publish(temporaryURL: URL, destinationURL: URL) throws {
        let fileManager = FileManager.default

        do {
            try fileManager.moveItem(at: temporaryURL, to: destinationURL)
        } catch CocoaError.fileWriteFileExists {
            // A second app process may have completed the same conversion first.
            try? fileManager.removeItem(at: temporaryURL)
        }
    }

    private static func writerError(_ writer: AVAssetWriter) -> Error {
        OptimizedWallpaperMovieCache.CacheError.writerFailed(
            writer.error.map(String.init(describing:)) ?? "unknown encoder error"
        )
    }
}
