import Foundation

/// Build 24: account copy of the block list (table `public.user_blocked_hosts`, owner-only RLS).
nonisolated enum BlockedHostsSyncError: Error {
    /// The table or endpoint isn't there (migration not applied yet). The app stays device-only.
    case unavailable
    case failed
}

nonisolated protocol BlockedHostsSyncing: Sendable {
    func fetch(session: UserSession) async throws -> [BlockedHost]
    func add(_ hosts: [BlockedHost], session: UserSession) async throws
    func remove(_ ids: [UUID], session: UserSession) async throws
}

nonisolated struct BlockedHostsSyncService: BlockedHostsSyncing {
    private let urlSession: URLSession
    // Read once on the main actor (SupabaseConfiguration is main-actor by default) so requests can run off it.
    private let restURL: URL?
    private let publishableKey: String

    @MainActor
    init(urlSession: URLSession = .shared) {
        self.urlSession = urlSession
        self.restURL = SupabaseConfiguration.restURL
        self.publishableKey = SupabaseConfiguration.publishableKey
    }

    nonisolated private struct Row: Codable, Sendable {
        let user_id: UUID
        let blocked_id: UUID
        let blocked_kind: String
        let display_name: String?
        let created_at: Date?
    }

    private var tableURL: URL? {
        restURL?.appendingPathComponent("user_blocked_hosts")
    }

    func fetch(session: UserSession) async throws -> [BlockedHost] {
        guard let base = tableURL, var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            throw BlockedHostsSyncError.unavailable
        }
        components.queryItems = [
            URLQueryItem(name: "select", value: "user_id,blocked_id,blocked_kind,display_name,created_at"),
            URLQueryItem(name: "user_id", value: "eq.\(session.userID.uuidString.lowercased())")
        ]
        guard let url = components.url else { throw BlockedHostsSyncError.unavailable }
        let data = try await send(request(url: url, method: "GET", session: session))
        let rows = try Self.decoder.decode([Row].self, from: data)
        return rows.map { row in
            BlockedHost(
                id: row.blocked_id,
                kind: BlockedHost.Kind(rawValue: row.blocked_kind) ?? .organisation,
                displayName: row.display_name ?? "Unnamed host",
                blockedAt: row.created_at ?? Date()
            )
        }
    }

    func add(_ hosts: [BlockedHost], session: UserSession) async throws {
        guard !hosts.isEmpty else { return }
        guard let url = tableURL else { throw BlockedHostsSyncError.unavailable }
        var request = request(url: url, method: "POST", session: session)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // ON CONFLICT DO NOTHING: re-sending a block that's already there is fine.
        request.setValue("resolution=ignore-duplicates,return=minimal", forHTTPHeaderField: "Prefer")
        let rows = hosts.map {
            Row(user_id: session.userID, blocked_id: $0.id, blocked_kind: $0.kind.rawValue, display_name: $0.displayName, created_at: $0.blockedAt)
        }
        request.httpBody = try Self.encoder.encode(rows)
        _ = try await send(request)
    }

    func remove(_ ids: [UUID], session: UserSession) async throws {
        guard !ids.isEmpty else { return }
        guard let base = tableURL, var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            throw BlockedHostsSyncError.unavailable
        }
        let list = ids.map { $0.uuidString.lowercased() }.joined(separator: ",")
        components.queryItems = [
            URLQueryItem(name: "user_id", value: "eq.\(session.userID.uuidString.lowercased())"),
            URLQueryItem(name: "blocked_id", value: "in.(\(list))")
        ]
        guard let url = components.url else { throw BlockedHostsSyncError.unavailable }
        var request = request(url: url, method: "DELETE", session: session)
        request.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        _ = try await send(request)
    }

    private func request(url: URL, method: String, session: UserSession) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 15
        request.setValue(publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BlockedHostsSyncError.failed }
        if (200..<300).contains(http.statusCode) { return data }
        if Self.isMissingTable(status: http.statusCode, body: data) { throw BlockedHostsSyncError.unavailable }
        throw BlockedHostsSyncError.failed
    }

    /// PostgREST answers 404 with code PGRST205 (or 42P01 from Postgres) when the table doesn't exist.
    static func isMissingTable(status: Int, body: Data) -> Bool {
        if status == 404 { return true }
        let text = String(data: body, encoding: .utf8) ?? ""
        return text.contains("PGRST205") || text.contains("42P01")
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            let withFraction = ISO8601DateFormatter()
            withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = withFraction.date(from: text) ?? ISO8601DateFormatter().date(from: text) {
                return date
            }
            return Date()
        }
        return decoder
    }
}
