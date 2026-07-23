import Foundation

enum WallpaperScalingMode: String, CaseIterable {
    case fill
    case fit
    case stretch

    var displayName: String {
        switch self {
        case .fill: return "Fill Screen"
        case .fit: return "Fit Entire Image"
        case .stretch: return "Stretch"
        }
    }
}

@MainActor
final class AppSettings {
    private enum Key {
        static let wallpaperPath = "wallpaperPath"
        static let scalingMode = "scalingMode"
        static let pauseOnLowBattery = "pauseOnLowBattery"
        static let pauseInFullscreen = "pauseInFullscreen"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.scalingMode: WallpaperScalingMode.fill.rawValue,
            Key.pauseOnLowBattery: true,
            Key.pauseInFullscreen: true
        ])
    }

    var wallpaperURL: URL? {
        get {
            guard let path = defaults.string(forKey: Key.wallpaperPath), !path.isEmpty else {
                return nil
            }
            return URL(fileURLWithPath: path)
        }
        set {
            defaults.set(newValue?.path, forKey: Key.wallpaperPath)
        }
    }

    var scalingMode: WallpaperScalingMode {
        get {
            let rawValue = defaults.string(forKey: Key.scalingMode) ?? ""
            return WallpaperScalingMode(rawValue: rawValue) ?? .fill
        }
        set {
            defaults.set(newValue.rawValue, forKey: Key.scalingMode)
        }
    }

    var pauseOnLowBattery: Bool {
        get { defaults.bool(forKey: Key.pauseOnLowBattery) }
        set { defaults.set(newValue, forKey: Key.pauseOnLowBattery) }
    }

    var pauseInFullscreen: Bool {
        get { defaults.bool(forKey: Key.pauseInFullscreen) }
        set { defaults.set(newValue, forKey: Key.pauseInFullscreen) }
    }
}
