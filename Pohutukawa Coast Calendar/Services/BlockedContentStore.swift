import Combine
import Foundation

/// Build 24 (Guideline 1.2 - User-Generated Content): lets a person block an organisation (host) or an individual
/// listing author. Blocked hosts' listings, polls, notices and directory cards are hidden for that person on this
/// device straight away. Works signed in or out; nothing is sent to the host.
///
/// Storage: on-device (UserDefaults, small JSON list). An optional server copy (table `user_blocked_hosts`,
/// see supabase/migrations/20261203_b24_user_blocked_hosts.sql) is prepared but NOT live; `serverSyncEnabled`
/// stays false until Isaac approves and applies that migration, so this build never calls a missing endpoint.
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
    static let shared = BlockedContentStore()

    /// Off until the server table exists (migration file only in build 24).
    static let serverSyncEnabled = false

    @Published private(set) var blocked: [BlockedHost] = []

    private let defaults: UserDefaults
    private static var storageKey: String { BlockedContentSnapshot.storageKey }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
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
        blocked.append(BlockedHost(id: id, kind: kind, displayName: name.isEmpty ? "Unnamed host" : name, blockedAt: Date()))
        persist()
    }

    func unblock(id: UUID) {
        blocked.removeAll { $0.id == id }
        persist()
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

/// Thread-safe read-only copy of the blocked ids, used by the network layer (which runs off the main actor)
/// to drop blocked content before any screen sees it.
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
