import Combine
import Foundation

/// Build 24 (Guideline 1.2 - User-Generated Content): lets a person block an organisation (host) or an individual
/// listing author. Blocked hosts' listings, polls, notices and directory cards are hidden for that person straight
/// away. Works signed in or out; nothing is sent to the host.
///
/// Storage: always on-device (UserDefaults, small JSON list), so blocking works offline and signed out.
/// When signed in, the list is also kept in the account (table `user_blocked_hosts`, see
/// supabase/migrations/20261203120000_b24_user_blocked_hosts.sql): on sign-in the device and account lists are merged,
/// and each block/unblock is sent to the server. If the table isn't there yet (migration not applied), the request
/// fails or returns 404, and the app quietly stays device-only for the rest of the launch. It never blocks the UI.
nonisolated struct BlockedHost: Codable, Identifiable, Equatable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case organisation
        case person
    }

    /// business_profiles.id for an organisation, or the author's user id for a listing with no organisation.
    let id: UUID
    let kind: Kind
    let displayName: String
    let blockedAt: Date
}

@MainActor
final class BlockedContentStore: ObservableObject {
    static let shared = BlockedContentStore(defaults: .standard, sync: (serverSyncEnabled && !CCUITestMode.isActive) ? (BlockedHostsSyncService() as any BlockedHostsSyncing) : nil)

    /// Master switch for the account copy. Safe while the table is missing: any failure falls back to device-only.
    static let serverSyncEnabled = true

    @Published private(set) var blocked: [BlockedHost] = []

    private let defaults: UserDefaults
    private let sync: (any BlockedHostsSyncing)?
    private var syncSession: UserSession?
    private var serverUnavailable = false
    private static var storageKey: String { BlockedContentSnapshot.storageKey }
    private static let pendingUnblocksKey = "communityCalendar.blockedHosts.pendingUnblocks.v1"

    /// Device-only store (tests).
    convenience init(defaults: UserDefaults = .standard) {
        self.init(defaults: defaults, sync: nil)
    }

    init(defaults: UserDefaults, sync: (any BlockedHostsSyncing)?) {
        self.defaults = defaults
        self.sync = sync
        let loaded = Self.load(from: defaults)
        blocked = loaded
        BlockedContentSnapshot.shared.replace(with: Set(loaded.map(\.id)))
    }

    func isBlocked(_ id: UUID?) -> Bool {
        guard let id else { return false }
        return blocked.contains { $0.id == id }
    }

    func block(id: UUID, kind: BlockedHost.Kind, displayName: String) {
        guard !isBlocked(id) else { return }
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = BlockedHost(id: id, kind: kind, displayName: name.isEmpty ? "Unnamed host" : name, blockedAt: Date())
        blocked.append(host)
        if kind == .organisation { clearBelongCache(for: id) }
        var pending = pendingUnblocks
        pending.remove(id)
        pendingUnblocks = pending
        persist()
        pushToServer { sync, session in try await sync.add([host], session: session) }
    }

    /// Blocking an organisation also ends Belong (the server removes the follow when the block is saved to the account).
    /// Clear this device's cached "Belonging" state so the host page doesn't show it before the server answers.
    private func clearBelongCache(for id: UUID) {
        let suffix = "-" + id.uuidString.lowercased()
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("member-follow-") && key.hasSuffix(suffix) {
            defaults.set(false, forKey: key)
        }
    }

    func unblock(id: UUID) {
        blocked.removeAll { $0.id == id }
        var pending = pendingUnblocks
        pending.insert(id)
        pendingUnblocks = pending
        persist()
        pushToServer { [weak self] sync, session in
            try await sync.remove([id], session: session)
            self?.clearPendingUnblock(id)
        }
    }

    /// Call when the signed-in account changes (or at launch). Signed out: device-only. Signed in: send pending
    /// unblocks, then merge the account list and the device list (union), then upload anything only on this device.
    func syncWithAccount(session: UserSession?) async {
        syncSession = session
        if CCUITestMode.isActive { return } // UI tests stay device-only; no server writes
        guard let session, let sync, !serverUnavailable else { return }
        do {
            let pending = pendingUnblocks
            if !pending.isEmpty {
                try await sync.remove(Array(pending), session: session)
                pendingUnblocks = []
            }
            let remote = try await sync.fetch(session: session)
            guard syncSession?.userID == session.userID else { return }
            let remoteIDs = Set(remote.map(\.id))
            let localOnly = blocked.filter { !remoteIDs.contains($0.id) }
            var merged = blocked
            for host in remote where !merged.contains(where: { $0.id == host.id }) {
                merged.append(host)
            }
            if merged != blocked {
                blocked = merged
                persist()
            }
            if !localOnly.isEmpty {
                try await sync.add(localOnly, session: session)
            }
        } catch {
            handleSyncError(error)
        }
    }

    /// The id that a block on this listing applies to: its organisation, otherwise its author.
    static func blockTarget(for event: LocalEvent) -> (id: UUID, kind: BlockedHost.Kind, name: String)? {
        if let profileID = event.businessProfileID {
            return (profileID, .organisation, event.organisationName ?? event.contactName ?? "this host")
        }
        if let author = event.submittedBy {
            return (author, .person, event.contactName ?? event.organisationName ?? "this person")
        }
        return nil
    }

    private func pushToServer(_ work: @escaping (any BlockedHostsSyncing, UserSession) async throws -> Void) {
        if CCUITestMode.isActive { return } // UI tests stay device-only; no server writes
        guard let sync, let session = syncSession, !serverUnavailable else { return }
        Task { [weak self] in
            do {
                try await work(sync, session)
            } catch {
                self?.handleSyncError(error)
            }
        }
    }

    private func handleSyncError(_ error: Error) {
        // Table missing (migration not applied) or endpoint gone: stay device-only for this launch.
        if case BlockedHostsSyncError.unavailable = error {
            serverUnavailable = true
        }
        // Anything else (offline, expired token): keep the device list; the next sign-in or launch retries.
    }

    private func clearPendingUnblock(_ id: UUID) {
        var pending = pendingUnblocks
        pending.remove(id)
        pendingUnblocks = pending
    }

    private var pendingUnblocks: Set<UUID> {
        get {
            guard let data = defaults.data(forKey: Self.pendingUnblocksKey),
                  let ids = try? JSONDecoder().decode(Set<UUID>.self, from: data) else { return [] }
            return ids
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Self.pendingUnblocksKey)
            }
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(blocked) {
            defaults.set(data, forKey: Self.storageKey)
        }
        BlockedContentSnapshot.shared.replace(with: Set(blocked.map(\.id)))
        NotificationCenter.default.post(name: BlockedContentSnapshot.didChangeNotification, object: nil)
    }

    private static func load(from defaults: UserDefaults) -> [BlockedHost] {
        guard let data = defaults.data(forKey: storageKey),
              let list = try? JSONDecoder().decode([BlockedHost].self, from: data) else { return [] }
        return list
    }
}

nonisolated final class BlockedContentSnapshot: @unchecked Sendable {
    static let shared = BlockedContentSnapshot()
    static let didChangeNotification = Notification.Name("communityCalendar.blockedHostsDidChange")

    private let lock = NSLock()
    private var ids: Set<UUID>

    /// Reads the saved list itself, so content is filtered even before any screen touches BlockedContentStore.
    init(defaults: UserDefaults = .standard) {
        if let data = defaults.data(forKey: BlockedContentSnapshot.storageKey),
           let list = try? JSONDecoder().decode([BlockedHost].self, from: data) {
            ids = Set(list.map(\.id))
        } else {
            ids = []
        }
    }

    static let storageKey = "communityCalendar.blockedHosts.v1"

    func replace(with newIDs: Set<UUID>) {
        lock.lock(); ids = newIDs; lock.unlock()
    }

    func contains(_ id: UUID?) -> Bool {
        guard let id else { return false }
        lock.lock(); defer { lock.unlock() }
        return ids.contains(id)
    }

    func isEmpty() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return ids.isEmpty
    }

    /// Hidden if the listing's organisation or its author is blocked.
    @MainActor func hides(_ event: LocalEvent) -> Bool {
        contains(event.businessProfileID) || contains(event.submittedBy)
    }

    @MainActor func filter(_ events: [LocalEvent]) -> [LocalEvent] {
        guard !isEmpty() else { return events }
        return events.filter { !hides($0) }
    }
}
