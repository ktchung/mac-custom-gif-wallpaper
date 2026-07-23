import Foundation
import ServiceManagement

enum LaunchAtLoginError: LocalizedError {
    case registrationFailed(Error)
    case unregistrationFailed(Error)

    var errorDescription: String? {
        switch self {
        case .registrationFailed(let error):
            return "Could not enable Launch at Login: \(error.localizedDescription)"
        case .unregistrationFailed(let error):
            return "Could not disable Launch at Login: \(error.localizedDescription)"
        }
    }
}

enum LaunchAtLoginManager {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func setEnabled(_ enabled: Bool) throws {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            if enabled {
                throw LaunchAtLoginError.registrationFailed(error)
            } else {
                throw LaunchAtLoginError.unregistrationFailed(error)
            }
        }
    }
}
