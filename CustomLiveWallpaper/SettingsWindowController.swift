import AppKit

@MainActor
final class SettingsWindowController: NSWindowController {
    private let settings: AppSettings
    private let wallpaperManager: WallpaperManager
    private let chooseWallpaperHandler: () -> Void
    private let launchAtLoginHandler: (Bool) throws -> Void

    private let pathLabel = NSTextField(wrappingLabelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let scalingPopUp = NSPopUpButton()
    private let lowBatteryCheckbox = NSButton(checkboxWithTitle: "Pause animation below 20% battery", target: nil, action: nil)
    private let fullscreenCheckbox = NSButton(checkboxWithTitle: "Pause animation while another app is full screen", target: nil, action: nil)
    private let launchAtLoginCheckbox = NSButton(checkboxWithTitle: "Launch at login", target: nil, action: nil)
    private let manualPauseButton = NSButton(title: "Pause Animation", target: nil, action: nil)

    init(
        settings: AppSettings,
        wallpaperManager: WallpaperManager,
        chooseWallpaperHandler: @escaping () -> Void,
        launchAtLoginHandler: @escaping (Bool) throws -> Void
    ) {
        self.settings = settings
        self.wallpaperManager = wallpaperManager
        self.chooseWallpaperHandler = chooseWallpaperHandler
        self.launchAtLoginHandler = launchAtLoginHandler

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 430),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Custom Live Wallpaper"
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        buildInterface()
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func refresh() {
        pathLabel.stringValue = wallpaperManager.currentWallpaperURL?.path
            ?? "No GIF selected yet."
        statusLabel.stringValue = wallpaperManager.playbackState.description
        statusLabel.textColor = statusColor(for: wallpaperManager.playbackState)

        if let index = WallpaperScalingMode.allCases.firstIndex(of: settings.scalingMode) {
            scalingPopUp.selectItem(at: index)
        }

        lowBatteryCheckbox.state = settings.pauseOnLowBattery ? .on : .off
        fullscreenCheckbox.state = settings.pauseInFullscreen ? .on : .off
        launchAtLoginCheckbox.state = LaunchAtLoginManager.isEnabled ? .on : .off

        manualPauseButton.title = wallpaperManager.isManuallyPaused
            ? "Resume Animation"
            : "Pause Animation"
        manualPauseButton.isEnabled = wallpaperManager.currentWallpaperURL != nil
    }

    private func buildInterface() {
        guard let contentView = window?.contentView else { return }

        let titleLabel = NSTextField(labelWithString: "Animated desktop wallpaper")
        titleLabel.font = .systemFont(ofSize: 20, weight: .semibold)

        let subtitleLabel = NSTextField(wrappingLabelWithString:
            "Choose a local animated GIF. The app stays in the menu bar and draws it behind your desktop icons."
        )
        subtitleLabel.textColor = .secondaryLabelColor

        let chooseButton = NSButton(title: "Choose GIF…", target: self, action: #selector(chooseWallpaper))
        chooseButton.bezelStyle = .rounded

        let fileRow = NSStackView(views: [pathLabel, chooseButton])
        fileRow.orientation = .horizontal
        fileRow.alignment = .centerY
        fileRow.spacing = 12
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        chooseButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        let scalingLabel = NSTextField(labelWithString: "Image sizing:")
        scalingLabel.setContentHuggingPriority(.required, for: .horizontal)

        scalingPopUp.addItems(withTitles: WallpaperScalingMode.allCases.map(\.displayName))
        scalingPopUp.target = self
        scalingPopUp.action = #selector(scalingModeChanged)

        let scalingRow = NSStackView(views: [scalingLabel, scalingPopUp])
        scalingRow.orientation = .horizontal
        scalingRow.alignment = .centerY
        scalingRow.spacing = 10

        lowBatteryCheckbox.target = self
        lowBatteryCheckbox.action = #selector(lowBatterySettingChanged)

        fullscreenCheckbox.target = self
        fullscreenCheckbox.action = #selector(fullscreenSettingChanged)

        launchAtLoginCheckbox.target = self
        launchAtLoginCheckbox.action = #selector(launchAtLoginSettingChanged)

        manualPauseButton.target = self
        manualPauseButton.action = #selector(toggleManualPause)
        manualPauseButton.bezelStyle = .rounded

        statusLabel.font = .systemFont(ofSize: 13, weight: .medium)

        let statusRow = NSStackView(views: [
            NSTextField(labelWithString: "Status:"),
            statusLabel,
            NSView(),
            manualPauseButton
        ])
        statusRow.orientation = .horizontal
        statusRow.alignment = .centerY
        statusRow.spacing = 8

        let lockScreenNote = NSTextField(wrappingLabelWithString:
            "Lock Screen note: macOS does not provide a public API for custom animated Lock Screen backgrounds. "
            + "The selected GIF is also set as the system wallpaper, so its still frame remains visible when this app cannot draw."
        )
        lockScreenNote.textColor = .secondaryLabelColor
        lockScreenNote.font = .systemFont(ofSize: 11)

        let stack = NSStackView(views: [
            titleLabel,
            subtitleLabel,
            fileRow,
            scalingRow,
            lowBatteryCheckbox,
            fullscreenCheckbox,
            launchAtLoginCheckbox,
            statusRow,
            lockScreenNote
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -24),
            fileRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            statusRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            subtitleLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            lockScreenNote.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    private func statusColor(for state: WallpaperManager.PlaybackState) -> NSColor {
        switch state {
        case .playing:
            return .systemGreen
        case .noWallpaper:
            return .secondaryLabelColor
        default:
            return .systemOrange
        }
    }

    @objc private func chooseWallpaper() {
        chooseWallpaperHandler()
    }

    @objc private func scalingModeChanged() {
        let index = scalingPopUp.indexOfSelectedItem
        guard WallpaperScalingMode.allCases.indices.contains(index) else { return }
        wallpaperManager.setScalingMode(WallpaperScalingMode.allCases[index])
        refresh()
    }

    @objc private func lowBatterySettingChanged() {
        wallpaperManager.setPauseOnLowBattery(lowBatteryCheckbox.state == .on)
        refresh()
    }

    @objc private func fullscreenSettingChanged() {
        wallpaperManager.setPauseInFullscreen(fullscreenCheckbox.state == .on)
        refresh()
    }

    @objc private func launchAtLoginSettingChanged() {
        let requestedValue = launchAtLoginCheckbox.state == .on
        do {
            try launchAtLoginHandler(requestedValue)
        } catch {
            let alert = NSAlert(error: error)
            alert.informativeText += "\n\nFor reliable login-item registration, copy the built app to your Applications folder and launch it from there."
            alert.runModal()
        }
        refresh()
    }

    @objc private func toggleManualPause() {
        wallpaperManager.toggleManualPause()
        refresh()
    }
}
