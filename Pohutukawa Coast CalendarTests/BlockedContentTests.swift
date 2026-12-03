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

/// Build 24: account sync merges lists, sends pending unblocks and falls back to device-only when the table is missing.
private actor FakeBlockedHostsServer: BlockedHostsSyncing {
    var rows: [UUID: BlockedHost] = [:]
    var tableExists = true
    var removed: [UUID] = []

    func setRows(_ hosts: [BlockedHost]) { rows = Dictionary(uniqueKeysWithValues: hosts.map { ($0.id, $0) }) }
    func setTableExists(_ value: Bool) { tableExists = value }
    func ids() -> Set<UUID> { Set(rows.keys) }

    func fetch(session: UserSession) async throws -> [BlockedHost] {
        guard tableExists else { throw BlockedHostsSyncError.unavailable }
        return Array(rows.values)
    }

    func add(_ hosts: [BlockedHost], session: UserSession) async throws {
        guard tableExists else { throw BlockedHostsSyncError.unavailable }
        for host in hosts where rows[host.id] == nil { rows[host.id] = host }
    }

    func remove(_ ids: [UUID], session: UserSession) async throws {
        guard tableExists else { throw BlockedHostsSyncError.unavailable }
        for id in ids { rows[id] = nil; removed.append(id) }
    }
}

@MainActor
final class BlockedContentSyncTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suiteName = "BlockedContentSyncTests"
    private let session = UserSession(accessToken: "t", refreshToken: "r", userID: UUID(), email: nil, isEmailVerified: true, fullName: nil, expiresAt: nil)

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

    func testSignInMergesDeviceAndAccountLists() async {
        let server = FakeBlockedHostsServer()
        let remote = BlockedHost(id: UUID(), kind: .organisation, displayName: "From account", blockedAt: Date())
        await server.setRows([remote])
        let store = BlockedContentStore(defaults: defaults, sync: server)
        let localID = UUID()
        store.block(id: localID, kind: .person, displayName: "On device")

        await store.syncWithAccount(session: session)

        XCTAssertTrue(store.isBlocked(remote.id))
        XCTAssertTrue(store.isBlocked(localID))
        let serverIDs = await server.ids()
        XCTAssertEqual(serverIDs, [remote.id, localID])
    }

    func testUnblockWhileSignedOutIsSentAtNextSignIn() async {
        let server = FakeBlockedHostsServer()
        let host = BlockedHost(id: UUID(), kind: .organisation, displayName: "Club", blockedAt: Date())
        await server.setRows([host])
        let store = BlockedContentStore(defaults: defaults, sync: server)
        await store.syncWithAccount(session: session)
        XCTAssertTrue(store.isBlocked(host.id))

        await store.syncWithAccount(session: nil)
        store.unblock(id: host.id)
        await store.syncWithAccount(session: session)

        XCTAssertFalse(store.isBlocked(host.id))
        let serverIDs = await server.ids()
        XCTAssertTrue(serverIDs.isEmpty)
    }

    func testMissingTableFallsBackToDeviceOnly() async {
        let server = FakeBlockedHostsServer()
        await server.setTableExists(false)
        let store = BlockedContentStore(defaults: defaults, sync: server)
        let id = UUID()
        store.block(id: id, kind: .organisation, displayName: "Club")

        await store.syncWithAccount(session: session)

        XCTAssertTrue(store.isBlocked(id))
        XCTAssertTrue(BlockedContentStore(defaults: defaults).isBlocked(id))
    }

    func testMissingTableDetection() {
        XCTAssertTrue(BlockedHostsSyncService.isMissingTable(status: 404, body: Data()))
        XCTAssertTrue(BlockedHostsSyncService.isMissingTable(status: 400, body: Data(#"{"code":"PGRST205"}"#.utf8)))
        XCTAssertFalse(BlockedHostsSyncService.isMissingTable(status: 401, body: Data()))
    }
}
