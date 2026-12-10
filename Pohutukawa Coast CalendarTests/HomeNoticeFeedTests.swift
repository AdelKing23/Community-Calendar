import XCTest
@testable import Pohutukawa_Coast_Calendar

/// Build 24 (10 Dec): the rules for which Notices reach the Home feed.
final class HomeNoticeFeedTests: XCTestCase {
    private let hostA = UUID()
    private let hostB = UUID()
    private let hostC = UUID()

    private func record(host: UUID, kind: MemberNoticeKind = .notice, status: String = "published", title: String, daysAgo: Double) -> MemberNoticeRecord {
        let date = Date().addingTimeInterval(-daysAgo * 86_400)
        return MemberNoticeRecord(id: UUID(), businessProfileID: host, ownerUserID: host, title: title, summary: nil, body: nil, templateStyle: kind.rawValue, status: status, heroImageURL: nil, publishedAt: date, createdAt: date, updatedAt: date)
    }

    func testShowsOnlyNoticesFromOrganisationsStillBelongedWith() {
        let items = HomeNoticeFeed.items(
            followed: [hostA],
            notices: [record(host: hostA, title: "Mine", daysAgo: 1), record(host: hostB, title: "Left or never joined", daysAgo: 1)],
            names: [hostA: "A", hostB: "B"],
            isBlocked: { _ in false }
        )
        XCTAssertEqual(items.map(\.notice.title), ["Mine"])
        XCTAssertEqual(items.first?.organiserName, "A")
    }

    func testBlockedOrganisationsAreExcluded() {
        let items = HomeNoticeFeed.items(
            followed: [hostA, hostB],
            notices: [record(host: hostA, title: "A", daysAgo: 1), record(host: hostB, title: "B", daysAgo: 2)],
            names: [:],
            isBlocked: { $0 == hostA }
        )
        XCTAssertEqual(items.map(\.notice.title), ["B"])
    }

    func testLettersAndUnpublishedAreNotShown() {
        let items = HomeNoticeFeed.items(
            followed: [hostA],
            notices: [
                record(host: hostA, kind: .letter, title: "Letter", daysAgo: 1),
                record(host: hostA, status: "draft", title: "Draft", daysAgo: 1),
                record(host: hostA, title: "Notice", daysAgo: 1)
            ],
            names: [:],
            isBlocked: { _ in false }
        )
        XCTAssertEqual(items.map(\.notice.title), ["Notice"])
    }

    func testNewestFirstAndLimited() {
        let notices = (0..<5).map { record(host: hostC, title: "n\($0)", daysAgo: Double($0)) }.reversed()
        let items = HomeNoticeFeed.items(followed: [hostC], notices: Array(notices), names: [hostC: "C"], isBlocked: { _ in false }, limit: 3)
        XCTAssertEqual(items.map(\.notice.title), ["n0", "n1", "n2"])
    }

    func testMissingNameFallsBackToPlainWording() {
        let items = HomeNoticeFeed.items(followed: [hostA], notices: [record(host: hostA, title: "x", daysAgo: 0)], names: [:], isBlocked: { _ in false })
        XCTAssertEqual(items.first?.organiserName, "An organisation you Belong with")
    }
}
