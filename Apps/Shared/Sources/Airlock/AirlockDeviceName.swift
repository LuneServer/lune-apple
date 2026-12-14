import UIKit

/// The name this device pairs with Airlock as, shown in the server's device list and in the
/// owner's "new device" notification.
enum AirlockDeviceName {
    @MainActor
    static var current: String {
        let name = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        #if os(tvOS)
        return "Apple TV"
        #else
        return UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
    }
}
