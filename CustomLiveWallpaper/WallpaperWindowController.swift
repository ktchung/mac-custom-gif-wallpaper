import AppKit
import CoreGraphics

@MainActor
final class WallpaperWindowController {
    let window: NSWindow
    private let wallpaperView: WallpaperContentView

    init(screen: NSScreen, image: NSImage, scalingMode: WallpaperScalingMode) {
        wallpaperView = WallpaperContentView(image: image, scalingMode: scalingMode)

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

    func setImage(_ image: NSImage) {
        wallpaperView.setImage(image)
    }

    func setScalingMode(_ scalingMode: WallpaperScalingMode) {
        wallpaperView.scalingMode = scalingMode
    }

    func setPaused(_ paused: Bool) {
        wallpaperView.isPaused = paused
    }

    func close() {
        window.orderOut(nil)
        window.close()
    }
}

@MainActor
private final class WallpaperContentView: NSView {
    private let imageView = NSImageView()

    var scalingMode: WallpaperScalingMode {
        didSet { needsLayout = true }
    }

    var isPaused = false {
        didSet {
            imageView.animates = !isPaused
        }
    }

    init(image: NSImage, scalingMode: WallpaperScalingMode) {
        self.scalingMode = scalingMode
        super.init(frame: .zero)

        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.masksToBounds = true

        imageView.image = image
        imageView.imageAlignment = .alignCenter
        imageView.animates = true
        imageView.wantsLayer = true
        addSubview(imageView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setImage(_ image: NSImage) {
        imageView.animates = false
        imageView.image = image
        imageView.animates = !isPaused
        needsLayout = true
    }

    override func layout() {
        super.layout()

        guard bounds.width > 0, bounds.height > 0 else { return }

        switch scalingMode {
        case .fit:
            imageView.imageScaling = .scaleProportionallyUpOrDown
            imageView.frame = bounds

        case .stretch:
            imageView.imageScaling = .scaleAxesIndependently
            imageView.frame = bounds

        case .fill:
            imageView.imageScaling = .scaleAxesIndependently
            guard
                let imageSize = imageView.image?.size,
                imageSize.width > 0,
                imageSize.height > 0
            else {
                imageView.frame = bounds
                return
            }

            let imageAspect = imageSize.width / imageSize.height
            let viewAspect = bounds.width / bounds.height
            let targetSize: CGSize

            if imageAspect > viewAspect {
                targetSize = CGSize(
                    width: bounds.height * imageAspect,
                    height: bounds.height
                )
            } else {
                targetSize = CGSize(
                    width: bounds.width,
                    height: bounds.width / imageAspect
                )
            }

            imageView.frame = CGRect(
                x: (bounds.width - targetSize.width) / 2,
                y: (bounds.height - targetSize.height) / 2,
                width: targetSize.width,
                height: targetSize.height
            )
        }
    }
}
