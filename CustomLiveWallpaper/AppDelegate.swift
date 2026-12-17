import AppKit
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var settings: AppSettings!
    private var wallpaperManager: WallpaperManager!
    private var settingsWindowController: SettingsWindowController!
    private var statusItem: NSStatusItem!
    private var statusMenuItem: NSMenuItem!
    private var resetMenuItem: NSMenuItem!
    private var pauseMenuItem: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        settings = AppSettings()
        wallpaperManager = WallpaperManager(settings: settings)
        wallpaperManager.onStateChanged = { [weak self] _ in
            self?.refreshInterface()
        }

        settingsWindowController = SettingsWindowController(
            settings: settings,
            wallpaperManager: wallpaperManager,
            chooseWallpaperHandler: { [weak self] in
                self?.chooseWallpaper()
            },
            launchAtLoginHandler: { enabled in
                try LaunchAtLoginManager.setEnabled(enabled)
            }
        )

        configureStatusItem()
        wallpaperManager.start()
        refreshInterface()

        if wallpaperManager.currentWallpaperURL == nil {
            DispatchQueue.main.async { [weak self] in
                self?.showSettings()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        wallpaperManager.stop()
    }

    private func configureStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = statusItem.button {
            button.image = MenuBarIcon.make()
            button.imagePosition = .imageOnly
            button.setAccessibilityLabel("Custom Live Wallpaper")
            button.toolTip = "Custom Live Wallpaper"
        }

        let menu = NSMenu()
        menu.autoenablesItems = false

        statusMenuItem = NSMenuItem(title: "No wallpaper selected", action: nil, keyEquivalent: "")
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)
        menu.addItem(.separator())

        menu.addItem(
            withTitle: "Choose GIF…",
            action: #selector(chooseWallpaperFromMenu),
            keyEquivalent: ""
        ).target = self

        menu.addItem(
            withTitle: "Settings…",
            action: #selector(showSettingsFromMenu),
            keyEquivalent: ","
        ).target = self

        pauseMenuItem = menu.addItem(
            withTitle: "Pause Animation",
            action: #selector(toggleManualPauseFromMenu),
            keyEquivalent: ""
        )
        pauseMenuItem.target = self

        resetMenuItem = menu.addItem(
            withTitle: "Reset Wallpaper",
            action: #selector(resetWallpaperFromMenu),
            keyEquivalent: ""
        )
        resetMenuItem.target = self

        menu.addItem(.separator())
        menu.addItem(
            withTitle: "Quit Custom Live Wallpaper",
            action: #selector(quit),
            keyEquivalent: "q"
        ).target = self

        statusItem.menu = menu
    }

    private func chooseWallpaper() {
        NSApp.activate(ignoringOtherApps: true)

        let panel = NSOpenPanel()
        panel.title = "Choose an animated GIF"
        panel.prompt = "Use as Wallpaper"
        panel.allowedContentTypes = [.gif]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }

            Task { @MainActor in
                guard let self else { return }
                do {
                    try await self.wallpaperManager.selectWallpaper(at: url)
                    self.refreshInterface()
                } catch {
                    NSAlert(error: error).runModal()
                }
            }
        }
    }

    private func showSettings() {
        NSApp.activate(ignoringOtherApps: true)
        settingsWindowController.refresh()
        settingsWindowController.showWindow(nil)
        settingsWindowController.window?.makeKeyAndOrderFront(nil)
    }

    private func refreshInterface() {
        guard wallpaperManager != nil else { return }

        statusMenuItem?.title = wallpaperManager.playbackState.description
        pauseMenuItem?.title = wallpaperManager.isManuallyPaused
            ? "Resume Animation"
            : "Pause Animation"
        resetMenuItem?.isEnabled = wallpaperManager.canResetPlayback
        pauseMenuItem?.isEnabled = wallpaperManager.currentWallpaperURL != nil
        settingsWindowController?.refresh()
    }

    @objc private func chooseWallpaperFromMenu() {
        chooseWallpaper()
    }

    @objc private func showSettingsFromMenu() {
        showSettings()
    }

    @objc private func toggleManualPauseFromMenu() {
        wallpaperManager.toggleManualPause()
        refreshInterface()
    }

    @objc private func resetWallpaperFromMenu() {
        wallpaperManager.resetPlayback()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
