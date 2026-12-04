import Foundation

/// Build 24: lets the automated UI tests (Pohutukawa Coast CalendarUITests) run against a clean, signed-out app that
/// never writes to the live database. Compiled to `false` in Release, so it can't affect App Store builds.
///   -ccUITest        : analytics calls are skipped; one in-memory test listing is shown in the feed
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

    #if DEBUG
    /// Stable ids so the host page can find the same in-memory listing. Not a real row in the database.
    static let stubListingID = UUID(uuidString: "00000000-0000-4000-8000-000000000024")!
    static let stubHostID = UUID(uuidString: "00000000-0000-4000-8000-000000000025")!
    static let stubAuthorID = UUID(uuidString: "00000000-0000-4000-8000-000000000026")!

    static var stubListing: LocalEvent {
        let start = Date()
        return LocalEvent(
            id: stubListingID,
            title: "UI Test Listing (not a real event)",
            category: .community,
            town: .beachlands,
            locationDisplayName: "Beachlands",
            venue: "UI Test Venue",
            startDate: start,
            endDate: start.addingTimeInterval(2 * 60 * 60),
            priceLabel: "Free",
            isFree: true,
            audience: "Everyone",
            shortDescription: "A fake listing used only by the automated UI tests. It is not a real event.",
            longDescription: "This listing exists only in memory while the app is launched with -ccUITest. It is never saved to the server.",
            contactName: nil,
            contactPhone: nil,
            contactEmail: nil,
            businessProfileID: stubHostID,
            organisationName: "UI Test Host (not a real organisation)",
            submittedBy: stubAuthorID,
            isFeatured: false,
            isPaidPush: false,
            listingStatus: .published,
            listingKind: .event
        )
    }
    #endif

    /// Prepends the in-memory test listing when UI tests are running. Never writes to the server.
    /// Pass `hostID` or `authorID` when the call is for one host, so the stub only appears on that host's page.
    static func withStubListing(_ events: [LocalEvent], hostID: UUID? = nil, authorID: UUID? = nil) -> [LocalEvent] {
        #if DEBUG
        guard isActive else { return events }
        if let hostID, hostID != stubHostID { return events }
        if let authorID, authorID != stubAuthorID { return events }
        let stub = stubListing
        if events.contains(where: { $0.id == stub.id }) { return events }
        if BlockedContentSnapshot.shared.hides(stub) { return events }
        return [stub] + events
        #else
        return events
        #endif
    }
}
