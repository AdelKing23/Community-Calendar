import XCTest
@testable import Pohutukawa_Coast_Calendar

/// Build 24 (Guideline 1.2): blocking is saved, survives a relaunch and can be undone.
@MainActor
final class BlockedContentTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suiteName = "BlockedContentTests"

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        BlockedContentSnapshot.shared.replace(with: [])
        super.tearDown()
    }

    func testBlockPersistsAndUnblockRemoves() {
        let id = UUID()
        let store = BlockedContentStore(defaults: defaults)
        store.block(id: id, kind: .organisation, displayName: "Test Club")
        XCTAssertTrue(store.isBlocked(id))
        XCTAssertTrue(BlockedContentSnapshot.shared.contains(id))

        let relaunched = BlockedContentStore(defaults: defaults)
        XCTAssertTrue(relaunched.isBlocked(id))

        relaunched.unblock(id: id)
        XCTAssertFalse(relaunched.isBlocked(id))
        XCTAssertFalse(BlockedContentSnapshot.shared.contains(id))
        XCTAssertFalse(BlockedContentStore(defaults: defaults).isBlocked(id))
    }

    func testBlockingTwiceKeepsOneEntryAndBlankNameIsReplaced() {
        let id = UUID()
        let store = BlockedContentStore(defaults: defaults)
        store.block(id: id, kind: .person, displayName: "  ")
        store.block(id: id, kind: .person, displayName: "Someone")
        XCTAssertEqual(store.blocked.count, 1)
        XCTAssertEqual(store.blocked.first?.displayName, "Unnamed host")
    }
}
