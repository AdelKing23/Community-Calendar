import Foundation

#if !DEBUG
/// t295 (audit N11): release builds (TestFlight / App Store) never write debug lines to the device log.
/// Some of the app's diagnostic `print` calls include email addresses or account IDs; inside this module this
/// function shadows `Swift.print`, so those calls do nothing outside Debug builds. Debug builds are unchanged.
@inline(__always)
func print(_ items: Any..., separator: String = " ", terminator: String = "\n") {}
#endif
