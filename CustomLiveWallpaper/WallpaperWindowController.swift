import AppKit
import AVFoundation
import CoreGraphics

@MainActor
final class WallpaperWindowController {
    let window: NSWindow
    private let wallpaperView: WallpaperContentView
    private var isClosed = false

    init(
        screen: NSScreen,
        movieURL: URL,
        scalingMode: WallpaperScalingMode,
        initiallyPaused: Bool
    ) {
        wallpaperView = WallpaperContentView(
            movieURL: movieURL,
            scalingMode: scalingMode,
            initiallyPaused: initiallyPaused
        )

        window = NSWindow(
            contentRect: screen.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false,
            screen: screen
        )

        let desktopLevel = Int(CGWindowLevelForKey(.desktopWindow))
        window.level = NSWindow.Level(rawValue: desktopLevel + 1)
        window.backgroundColor = .black
        window.contentView = wallpaperView
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isMovable = false
        window.isMovableByWindowBackground = false
        window.isOpaque = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [
            .canJoinAllSpaces,
            .stationary,
            .ignoresCycle,
            .fullScreenAuxiliary
        ]
        window.setFrame(screen.frame, display: true)
        window.orderFrontRegardless()
    }

    func setMovieURL(_ movieURL: URL) {
        wallpaperView.setMovieURL(movieURL)
    }

    func setScalingMode(_ scalingMode: WallpaperScalingMode) {
        wallpaperView.scalingMode = scalingMode
    }

    func setPaused(_ paused: Bool) {
        wallpaperView.setPaused(paused)
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true

        wallpaperView.invalidate()
        window.orderOut(nil)
        window.close()
    }
}

@MainActor
private final class WallpaperContentView: NSView {
    private let player = AVQueuePlayer()
    private var playerLooper: AVPlayerLooper?
    private var isPaused: Bool
    private var isInvalidated = false

    private var playerLayer: AVPlayerLayer {
        guard let playerLayer = layer as? AVPlayerLayer else {
            fatalError("WallpaperContentView must be backed by AVPlayerLayer")
        }
        return playerLayer
    }

    var scalingMode: WallpaperScalingMode {
        didSet { updateVideoGravity() }
    }

    init(
        movieURL: URL,
        scalingMode: WallpaperScalingMode,
        initiallyPaused: Bool
    ) {
        self.scalingMode = scalingMode
        isPaused = initiallyPaused
        super.init(frame: .zero)

        wantsLayer = true
        player.isMuted = true
        player.volume = 0
        player.actionAtItemEnd = .none
        player.automaticallyWaitsToMinimizeStalling = false
        player.preventsDisplaySleepDuringVideoPlayback = false

        playerLayer.player = player
        updateVideoGravity()
        setMovieURL(movieURL)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func makeBackingLayer() -> CALayer {
        let playerLayer = AVPlayerLayer()
        playerLayer.backgroundColor = NSColor.black.cgColor
        playerLayer.masksToBounds = true
        return playerLayer
    }

    func setMovieURL(_ movieURL: URL) {
        guard !isInvalidated else { return }

        player.pause()
        playerLooper?.disableLooping()
        playerLooper = nil
        player.removeAllItems()

        let item = AVPlayerItem(url: movieURL)
        playerLooper = AVPlayerLooper(player: player, templateItem: item)

        if !isPaused {
            player.play()
        }
    }

    func setPaused(_ paused: Bool) {
        guard !isInvalidated, paused != isPaused else { return }
        isPaused = paused

        if paused {
            player.pause()
        } else {
            player.play()
        }
    }

    func invalidate() {
        guard !isInvalidated else { return }
        isInvalidated = true
        isPaused = true

        player.pause()
        playerLooper?.disableLooping()
        playerLooper = nil
        player.removeAllItems()
        playerLayer.player = nil
    }

    private func updateVideoGravity() {
        switch scalingMode {
        case .fit:
            playerLayer.videoGravity = .resizeAspect
        case .stretch:
            playerLayer.videoGravity = .resize
        case .fill:
            playerLayer.videoGravity = .resizeAspectFill
        }
    }
}
