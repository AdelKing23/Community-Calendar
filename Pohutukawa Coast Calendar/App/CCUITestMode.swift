import Foundation

/// Build 24: lets the automated UI tests (Pohutukawa Coast CalendarUITests) run against a clean, signed-out app that
/// never writes to the live database. Compiled to `false` in Release, so it can't affect App Store builds.
///   -ccUITest        : analytics calls (record_app_open, record_event_analytics) are skipped
///   -ccUITestReset   : saved settings (UserDefaults) are cleared once at launch
enum CCUITestMode {
    static var isActive: Bool {
        #if DEBUG
        return CommandLine.arguments.contains("-ccUITest")
        #else
        return false
        #endif
    }

    static func resetIfRequested() {
        #if DEBUG
        guard CommandLine.arguments.contains("-ccUITestReset"), let id = Bundle.main.bundleIdentifier else { return }
        UserDefaults.standard.removePersistentDomain(forName: id)
        #endif
    }
}
