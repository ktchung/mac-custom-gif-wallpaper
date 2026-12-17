import AppKit

@MainActor
final class WallpaperManager {
    enum PlaybackState: Equatable {
        case noWallpaper
        case preparing
        case failed(String)
        case playing
        case pausedManually
        case pausedForLowBattery(Int?)
        case pausedForFullscreen
        case sleeping
        case displaySleeping
        case sessionLocked

        var description: String {
            switch self {
            case .noWallpaper:
                return "No wallpaper selected"
            case .preparing:
                return "Optimizing wallpaper…"
            case .failed(let message):
                return "Could not prepare wallpaper: \(message)"
            case .playing:
                return "Animation is playing"
            case .pausedManually:
                return "Animation is paused"
            case .pausedForLowBattery(let percentage):
                if let percentage {
                    return "Paused: battery is at \(percentage)%"
                }
                return "Paused: low battery"
            case .pausedForFullscreen:
                return "Paused: a full-screen app is active"
            case .sleeping:
                return "Paused while your Mac sleeps"
            case .displaySleeping:
                return "Paused while the display sleeps"
            case .sessionLocked:
                return "Paused behind the secure Lock Screen"
            }
        }
    }

    private let settings: AppSettings
    private var windowControllers: [WallpaperWindowController] = []
    private var movieURL: URL?
    private var preparationTask: Task<Void, Never>?
    private var preparationGeneration = 0
    private var isPreparing = false
    private var preparationErrorDescription: String?
    private var policyTimer: Timer?
    private var isPausedManually = false
    private var isSleeping = false
    private var isDisplaySleeping = false
    private var isSessionActive = true
    private var lastPlaybackState: PlaybackState = .noWallpaper

    var onStateChanged: ((PlaybackState) -> Void)?

    var playbackState: PlaybackState {
        lastPlaybackState
    }

    var currentWallpaperURL: URL? {
        settings.wallpaperURL
    }

    var isManuallyPaused: Bool {
        isPausedManually
    }

    init(settings: AppSettings) {
        self.settings = settings
    }

    func start() {
        observeSystemEvents()

        if let url = settings.wallpaperURL {
            restoreWallpaper(from: url)
        } else {
            updatePlaybackPolicy()
        }

        policyTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.updatePlaybackPolicy()
            }
        }
        policyTimer?.tolerance = 0.5
    }

    func stop() {
        preparationGeneration += 1
        preparationTask?.cancel()
        preparationTask = nil
        policyTimer?.invalidate()
        policyTimer = nil
        closeWallpaperWindows()
    }

    func selectWallpaper(at url: URL) async throws {
        try validateWallpaperURL(url)

        preparationGeneration += 1
        let generation = preparationGeneration
        preparationTask?.cancel()
        isPreparing = true
        preparationErrorDescription = nil
        updatePlaybackPolicy()

        do {
            let optimizedURL = try await OptimizedWallpaperMovieCache.shared.movieURL(
                forGIFAt: url
            )
            try Task.checkCancellation()
            guard generation == preparationGeneration else { return }

            movieURL = optimizedURL
            settings.wallpaperURL = url
            setStaticSystemWallpaper(to: url)
            isPreparing = false
            preparationErrorDescription = nil
            rebuildWallpaperWindows()
            updatePlaybackPolicy()
        } catch {
            guard generation == preparationGeneration else { return }
            isPreparing = false
            updatePlaybackPolicy()
            throw error
        }
    }

    func setScalingMode(_ scalingMode: WallpaperScalingMode) {
        settings.scalingMode = scalingMode
        windowControllers.forEach { $0.setScalingMode(scalingMode) }
    }

    func setPauseOnLowBattery(_ enabled: Bool) {
        settings.pauseOnLowBattery = enabled
        updatePlaybackPolicy()
    }

    func setPauseInFullscreen(_ enabled: Bool) {
        settings.pauseInFullscreen = enabled
        updatePlaybackPolicy()
    }

    var canResetPlayback: Bool {
        movieURL != nil || (settings.wallpaperURL != nil && !isPreparing)
    }

    func resetPlayback() {
        if movieURL != nil {
            rebuildWallpaperWindows()
            updatePlaybackPolicy()
        } else if !isPreparing, let url = settings.wallpaperURL {
            restoreWallpaper(from: url)
        }
    }

    func toggleManualPause() {
        isPausedManually.toggle()
        updatePlaybackPolicy()
    }

    func setManualPause(_ paused: Bool) {
        isPausedManually = paused
        updatePlaybackPolicy()
    }

    private func validateWallpaperURL(_ url: URL) throws {
        guard url.pathExtension.lowercased() == "gif" else {
            throw WallpaperError.unsupportedFile
        }

        guard FileManager.default.fileExists(atPath: url.path) else {
            throw WallpaperError.fileNotFound
        }
    }

    private func restoreWallpaper(from url: URL) {
        preparationGeneration += 1
        let generation = preparationGeneration
        isPreparing = true
        preparationErrorDescription = nil
        updatePlaybackPolicy()

        preparationTask = Task { [weak self] in
            guard let self else { return }

            do {
                try self.validateWallpaperURL(url)
                let optimizedURL = try await OptimizedWallpaperMovieCache.shared.movieURL(
                    forGIFAt: url
                )
                try Task.checkCancellation()
                guard generation == self.preparationGeneration else { return }

                self.movieURL = optimizedURL
                self.isPreparing = false
                self.preparationErrorDescription = nil
                self.rebuildWallpaperWindows()
                self.updatePlaybackPolicy()
            } catch {
                guard generation == self.preparationGeneration else { return }
                self.movieURL = nil
                self.isPreparing = false
                self.preparationErrorDescription = error.localizedDescription
                self.updatePlaybackPolicy()
            }
        }
    }

    private func setStaticSystemWallpaper(to url: URL) {
        for screen in NSScreen.screens {
            try? NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [:])
        }
    }

    private func observeSystemEvents() {
        let workspaceNotifications = NSWorkspace.shared.notificationCenter

        workspaceNotifications.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isSleeping = true
                self?.updatePlaybackPolicy()
            }
        }

        workspaceNotifications.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isSleeping = false
                self.updatePlaybackPolicy()
            }
        }

        workspaceNotifications.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isDisplaySleeping = true
                self?.updatePlaybackPolicy()
            }
        }

        workspaceNotifications.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isDisplaySleeping = false
                self.updatePlaybackPolicy()
            }
        }

        workspaceNotifications.addObserver(
            forName: NSWorkspace.sessionDidResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isSessionActive = false
                self?.updatePlaybackPolicy()
            }
        }

        workspaceNotifications.addObserver(
            forName: NSWorkspace.sessionDidBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isSessionActive = true
                self.updatePlaybackPolicy()
            }
        }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.rebuildWallpaperWindows()
                self?.updatePlaybackPolicy()
            }
        }
    }

    private func rebuildWallpaperWindows() {
        closeWallpaperWindows()
        guard let movieURL else { return }

        windowControllers = NSScreen.screens.map {
            WallpaperWindowController(
                screen: $0,
                movieURL: movieURL,
                scalingMode: settings.scalingMode,
                initiallyPaused: true
            )
        }
    }

    private func closeWallpaperWindows() {
        windowControllers.forEach { $0.close() }
        windowControllers.removeAll()
    }

    private func updatePlaybackPolicy() {
        let state: PlaybackState

        if isPreparing && movieURL == nil {
            state = .preparing
        } else if let preparationErrorDescription, movieURL == nil {
            state = .failed(preparationErrorDescription)
        } else if movieURL == nil {
            state = .noWallpaper
        } else if isSleeping {
            state = .sleeping
        } else if isDisplaySleeping {
            state = .displaySleeping
        } else if !isSessionActive {
            state = .sessionLocked
        } else if isPausedManually {
            state = .pausedManually
        } else {
            let battery = PowerMonitor.currentState()
            if settings.pauseOnLowBattery && battery.shouldPauseBelowTwentyPercent {
                state = .pausedForLowBattery(battery.percentage)
            } else if settings.pauseInFullscreen && FullscreenMonitor.isFrontmostApplicationFullscreen() {
                state = .pausedForFullscreen
            } else {
                state = .playing
            }
        }

        let shouldPause = state != .playing && state != .preparing
        windowControllers.forEach { $0.setPaused(shouldPause) }

        if state != lastPlaybackState {
            lastPlaybackState = state
            onStateChanged?(state)
        }
    }
}

enum WallpaperError: LocalizedError {
    case unsupportedFile
    case fileNotFound

    var errorDescription: String? {
        switch self {
        case .unsupportedFile:
            return "Please choose an animated GIF file."
        case .fileNotFound:
            return "The selected GIF could not be found."
        }
    }
}
