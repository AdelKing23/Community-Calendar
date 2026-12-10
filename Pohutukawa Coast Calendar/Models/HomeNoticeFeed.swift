import Combine
import Foundation

/// Build 24 (10 Dec): one Notice in the Home feed, with the organisation it came from.
struct HomeNoticeItem: Identifiable, Equatable {
    let notice: MemberNoticeRecord
    let organiserName: String
    var id: UUID { notice.id }
}

/// What the Home feed shows for a signed-in person: how many organisations they Belong with, and those organisations' Notices.
/// Letters are deliberately not included yet.
struct HomeNoticeFeed: Equatable {
    var followedCount: Int
    var items: [HomeNoticeItem]

    static let empty = HomeNoticeFeed(followedCount: 0, items: [])

    /// The rules, in one place (unit tested): only organisations still Belonged with, never a blocked organisation,
    /// only published Notices (not letters or drafts), newest first.
    static func items(
        followed: [UUID],
        notices: [MemberNoticeRecord],
        names: [UUID: String],
        isBlocked: (UUID) -> Bool,
        limit: Int = 30
    ) -> [HomeNoticeItem] {
        let belongs = Set(followed)
        return notices
            .filter { belongs.contains($0.businessProfileID) }
            .filter { !isBlocked($0.businessProfileID) }
            .filter { $0.status == "published" && $0.templateStyle == MemberNoticeKind.notice.rawValue }
            .sorted { ($0.publishedAt ?? $0.createdAt) > ($1.publishedAt ?? $1.createdAt) }
            .prefix(limit)
            .map { HomeNoticeItem(notice: $0, organiserName: names[$0.businessProfileID] ?? "An organisation you Belong with") }
    }
}

@MainActor
final class HomeNoticesStore: ObservableObject {
    static let followDidChangeNotification = Notification.Name("communityCalendar.followDidChange")

    @Published private(set) var feed = HomeNoticeFeed.empty
    @Published private(set) var didFail = false
    private let service: HomeNoticeFeedFetching

    init(service: HomeNoticeFeedFetching = SupabaseEventService()) {
        self.service = service
    }

    #if DEBUG
    /// Debug UI tests only (-ccUITest -ccUITestNotices): two in-memory sample Notices so the Home feed can be photographed
    /// without an account. Never compiled into Release.
    static var fixtureActive: Bool { CCUITestMode.isActive && CommandLine.arguments.contains("-ccUITestNotices") }
    #else
    static var fixtureActive: Bool { false }
    #endif

    func reload(session: UserSession?) async {
        #if DEBUG
        if Self.fixtureActive {
            let hostA = UUID(uuidString: "00000000-0000-4000-8000-000000000031")!
            let hostB = UUID(uuidString: "00000000-0000-4000-8000-000000000032")!
            func notice(_ id: String, host: UUID, title: String, summary: String, daysAgo: Double) -> MemberNoticeRecord {
                let date = Date().addingTimeInterval(-daysAgo * 86_400)
                return MemberNoticeRecord(id: UUID(uuidString: id)!, businessProfileID: host, ownerUserID: host, title: title, summary: summary, body: summary + " Please bring a warm layer and arrive ten minutes early.", templateStyle: MemberNoticeKind.notice.rawValue, status: "published", heroImageURL: nil, publishedAt: date, createdAt: date, updatedAt: date)
            }
            feed = HomeNoticeFeed(followedCount: 2, items: [
                HomeNoticeItem(notice: notice("00000000-0000-4000-8000-000000000041", host: hostA, title: "Working bee moved to Saturday", summary: "Rain is forecast on Sunday so the beach clean-up moves to Saturday at 9am.", daysAgo: 0.2), organiserName: "Beachlands Sample Surf Club"),
                HomeNoticeItem(notice: notice("00000000-0000-4000-8000-000000000042", host: hostB, title: "Term dates and pick-up changes", summary: "A short note on pick-up times for the last week of term.", daysAgo: 2), organiserName: "Sample School PTA")
            ])
            didFail = false
            return
        }
        #endif
        guard let session else {
            feed = .empty
            didFail = false
            return
        }
        do {
            let loaded = try await service.fetchHomeNoticeFeed(userID: session.userID, accessToken: session.accessToken)
            feed = loaded
            didFail = false
        } catch {
            // Keep whatever was showing; Notices are an extra on Home, so a failure must not break the feed.
            didFail = true
        }
    }

    /// Applies a Block or Leave straight away without waiting for the network.
    func refilterBlocked() {
        let kept = feed.items.filter { !BlockedContentSnapshot.shared.contains($0.notice.businessProfileID) }
        if kept.count != feed.items.count { feed.items = kept }
    }
}
