import AppKit
import CoreGraphics

enum FullscreenMonitor {
    static func isFrontmostApplicationFullscreen() -> Bool {
        guard
            let frontmostApplication = NSWorkspace.shared.frontmostApplication,
            frontmostApplication.processIdentifier != ProcessInfo.processInfo.processIdentifier,
            let windowList = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements],
                kCGNullWindowID
            ) as? [[String: Any]]
        else {
            return false
        }

        let frontmostPID = Int(frontmostApplication.processIdentifier)
        let screenSizes = NSScreen.screens.map(\.frame.size)

        for windowInfo in windowList {
            guard
                let ownerPID = windowInfo[kCGWindowOwnerPID as String] as? Int,
                ownerPID == frontmostPID,
                let layer = windowInfo[kCGWindowLayer as String] as? Int,
                layer == 0,
                let rawBounds = windowInfo[kCGWindowBounds as String]
            else {
                continue
            }

            let boundsDictionary = rawBounds as! CFDictionary
            guard let bounds = CGRect(dictionaryRepresentation: boundsDictionary) else {
                continue
            }

            if screenSizes.contains(where: { approximatelyCovers(bounds.size, screenSize: $0) }) {
                return true
            }
        }

        return false
    }

    private static func approximatelyCovers(_ windowSize: CGSize, screenSize: CGSize) -> Bool {
        let tolerance: CGFloat = 6
        return abs(windowSize.width - screenSize.width) <= tolerance
            && abs(windowSize.height - screenSize.height) <= tolerance
    }
}
