import Foundation

struct RemoteItem: Sendable {
    var source: SourceKind
    var kind: ItemKind
    var externalID: String
    var title: String
    var dueDate: Date?
    var url: URL?
    var notes: String?
    var createdAt: Date
    var blocksOthers: Bool
    var needsAction: Bool
    var ciStatus: CIStatus?
    var waitingSince: Date?
    var slack: SlackReference?

    func makeItem() -> Item {
        Item(
            source: source,
            kind: kind,
            title: title,
            dueDate: dueDate,
            notes: notes,
            url: url,
            externalID: externalID,
            createdAt: createdAt,
            blocksOthers: blocksOthers,
            needsAction: needsAction,
            ciStatus: ciStatus,
            waitingSince: waitingSince,
            slack: slack
        )
    }
}

enum IntegrationKind: String, CaseIterable, Identifiable, Sendable {
    case github
    case linear
    case slack

    var id: String { rawValue }

    var title: String {
        switch self {
        case .github: return "GitHub"
        case .linear: return "Linear"
        case .slack: return "Slack"
        }
    }

    var tokenAccount: String {
        switch self {
        case .github: return TokenAccount.github
        case .linear: return TokenAccount.linear
        case .slack: return TokenAccount.slack
        }
    }

    var tokenPlaceholder: String {
        switch self {
        case .github: return "ghp_… or github_pat_…"
        case .linear: return "lin_api_…"
        case .slack: return "xoxp-… (user token recommended)"
        }
    }

    var helpText: String {
        switch self {
        case .github:
            return "Classic token with repo scope, or fine-grained token with read access to pull requests and checks."
        case .linear:
            return "Personal API key with read access to your assigned issues."
        case .slack:
            return "User token with im:history, im:read, users:read, search:read (for @-mentions), and chat:write is not required."
        }
    }
}

enum APIError: LocalizedError {
    case invalidURL
    case missingToken(IntegrationKind)
    case http(status: Int, message: String)
    case provider(String)
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid URL."
        case .missingToken(let kind): return "No \(kind.title) token configured."
        case .http(let status, let message): return "HTTP \(status): \(message)"
        case .provider(let message): return message
        case .decoding(let message): return "Unexpected response: \(message)"
        }
    }
}

enum APIClient {
    static func request(_ url: URL, method: String = "GET", headers: [String: String] = [:], body: Data? = nil) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue("DevDay/1.0", forHTTPHeaderField: "User-Agent")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        if let body {
            request.httpBody = body
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.provider("No HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let message = extractErrorMessage(from: data) ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw APIError.http(status: http.statusCode, message: message)
        }
        return (data, http)
    }

    static func json(_ data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError.decoding("Expected a JSON object.")
        }
        return object
    }

    static func jsonArray(_ data: Data) throws -> [[String: Any]] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw APIError.decoding("Expected a JSON array.")
        }
        return object
    }

    private static func extractErrorMessage(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300).description
        }
        if let message = object["message"] as? String { return message }
        if let error = object["error"] as? String { return error }
        if let errors = object["errors"] as? [[String: Any]], let first = errors.first, let message = first["message"] as? String {
            return message
        }
        return nil
    }
}

extension DateUtils {
    static func parseISO8601(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: raw) { return date }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: raw)
    }
}
