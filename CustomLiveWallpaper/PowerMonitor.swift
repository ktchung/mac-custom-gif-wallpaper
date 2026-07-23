import Foundation
import IOKit.ps

struct BatteryState {
    let percentage: Int?
    let isUsingBatteryPower: Bool

    var shouldPauseBelowTwentyPercent: Bool {
        isUsingBatteryPower && (percentage ?? 100) < 20
    }
}

enum PowerMonitor {
    static func currentState() -> BatteryState {
        guard
            let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let sourceList = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef]
        else {
            return BatteryState(percentage: nil, isUsingBatteryPower: false)
        }

        for source in sourceList {
            guard
                let unmanagedDescription = IOPSGetPowerSourceDescription(snapshot, source),
                let description = unmanagedDescription.takeUnretainedValue() as? [String: Any],
                let currentCapacity = description[kIOPSCurrentCapacityKey] as? Int,
                let maximumCapacity = description[kIOPSMaxCapacityKey] as? Int,
                maximumCapacity > 0
            else {
                continue
            }

            let percentage = Int((Double(currentCapacity) / Double(maximumCapacity) * 100).rounded())
            let powerSource = description[kIOPSPowerSourceStateKey] as? String
            return BatteryState(
                percentage: percentage,
                isUsingBatteryPower: powerSource == kIOPSBatteryPowerValue
            )
        }

        return BatteryState(percentage: nil, isUsingBatteryPower: false)
    }
}
