import Foundation

struct SlackMessage: Identifiable, Sendable {
    let id: String
    let authorName: String
    let authorID: String?
    let text: String
    let timestamp: Date
    let isFromCurrentUser: Bool
}

struct SlackThreadData: Sendable {
    let messages: [SlackMessage]
    let permalink: URL?
    let currentUserID: String
}

struct SlackClient {
    let token: String

    private let base = URL(string: "https://slack.com/api/")!

    func fetchSnapshot() async throws -> [RemoteItem] {
        let auth = try await call("auth.test")
        guard let myID = auth["user_id"] as? String, let myName = auth["user"] as? String else {
            throw APIError.decoding("auth.test returned no user.")
        }

        let users = try await fetchUsers()
        let mentionItems = try await fetchMentions(meID: myID, myName: myName, users: users)
        let dmItems = try await fetchDirectMessages(meID: myID, myName: myName, users: users)
        return dmItems + mentionItems
    }

    // MARK: - Direct messages

    private func fetchDirectMessages(meID: String, myName: String, users: [String: String]) async throws -> [RemoteItem] {
        var items: [RemoteItem] = []
        var cursor: String?
        var pages = 0

        repeat {
            var query = [
                URLQueryItem(name: "types", value: "im"),
                URLQueryItem(name: "limit", value: "200"),
                URLQueryItem(name: "exclude_archived", value: "true")
            ]
            if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
            let result = try await call("conversations.list", query: query)
            let channels = result["channels"] as? [[String: Any]] ?? []
            cursor = ((result["response_metadata"] as? [String: Any])?["next_cursor"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            pages += 1

            for channel in channels {
                guard let channelID = channel["id"] as? String else { continue }
                guard let otherUserID = channel["user"] as? String, otherUserID != meID else { continue }

                let history = try? await call("conversations.history", query: [
                    URLQueryItem(name: "channel", value: channelID),
                    URLQueryItem(name: "limit", value: "5")
                ])
                let messages = history?["messages"] as? [[String: Any]] ?? []
                // Slack returns newest first.
                guard let latest = messages.first else { continue }
                let senderID = latest["user"] as? String
                guard let senderID, senderID != meID else { continue }
                if latest["bot_id"] != nil { continue }

                guard let ts = latest["ts"] as? String,
                      let timestamp = parseSlackTimestamp(ts) else { continue }
                let rawText = latest["text"] as? String ?? ""
                let authorName = users[senderID] ?? "Someone"
                let cleanText = cleanSlackText(rawText, users: users)
                let preview = truncate(cleanText, to: 90)
                let title = preview.isEmpty ? "New message from \(authorName)" : "\(authorName): \(preview)"
                let threadTS = (latest["thread_ts"] as? String) ?? (((latest["reply_count"] as? Int) ?? 0) > 0 ? ts : nil)

                let ref = SlackReference(
                    channelID: channelID,
                    channelName: nil,
                    messageTS: ts,
                    threadTS: threadTS,
                    authorName: authorName,
                    authorID: senderID,
                    text: rawText
                )

                items.append(RemoteItem(
                    source: .slack,
                    kind: .slackDM,
                    externalID: "slack:dm:\(channelID)",
                    title: title,
                    dueDate: nil,
                    url: (latest["permalink"] as? String).flatMap(URL.init(string:)),
                    notes: nil,
                    createdAt: timestamp,
                    blocksOthers: true,
                    needsAction: false,
                    ciStatus: nil,
                    waitingSince: timestamp,
                    slack: ref
                ))
            }
        } while cursor != nil && pages < 5

        return items
    }

    // MARK: - Mentions

    private func fetchMentions(meID: String, myName: String, users: [String: String]) async throws -> [RemoteItem] {
        // search.messages requires a user token; failures here should not block DMs.
        let result: [String: Any]
        do {
            result = try await call("search.messages", query: [
                URLQueryItem(name: "query", value: "@\(myName)"),
                URLQueryItem(name: "count", value: "30"),
                URLQueryItem(name: "sort", value: "timestamp"),
                URLQueryItem(name: "sort_dir", value: "desc")
            ])
        } catch {
            return []
        }

        let messagesObject = result["messages"] as? [String: Any]
        let matches = messagesObject?["matches"] as? [[String: Any]] ?? []
        var seen = Set<String>()
        var items: [RemoteItem] = []

        for match in matches {
            guard let ts = match["ts"] as? String,
                  let timestamp = parseSlackTimestamp(ts),
                  let userID = match["user"] as? String,
                  userID != meID else { continue }
            let channel = match["channel"] as? [String: Any]
            let channelID = channel?["id"] as? String ?? (match["channel_id"] as? String) ?? ""
            guard !channelID.isEmpty else { continue }
            let channelName = channel?["name"] as? String
            if channel?["is_im"] as? Bool == true { continue }
            let key = "\(channelID):\(ts)"
            if seen.contains(key) { continue }
            seen.insert(key)

            let rawText = match["text"] as? String ?? ""
            let authorName = users[userID] ?? "Someone"
            let cleanText = cleanSlackText(rawText, users: users)
            let preview = truncate(cleanText, to: 80)
            let channelLabel = channelName.map { "#\($0)" } ?? "a channel"
            let title = "\(authorName) in \(channelLabel): \(preview)"
            let threadTS = match["thread_ts"] as? String
            let ref = SlackReference(
                channelID: channelID,
                channelName: channelName,
                messageTS: ts,
                threadTS: threadTS,
                authorName: authorName,
                authorID: userID,
                text: rawText
            )

            items.append(RemoteItem(
                source: .slack,
                kind: .slackMention,
                externalID: "slack:mention:\(key)",
                title: title,
                dueDate: nil,
                url: (match["permalink"] as? String).flatMap(URL.init(string:)),
                notes: nil,
                createdAt: timestamp,
                blocksOthers: false,
                needsAction: false,
                ciStatus: nil,
                waitingSince: nil,
                slack: ref
            ))
        }
        return items
    }

    // MARK: - Thread detail

    func fetchThread(for reference: SlackReference) async throws -> SlackThreadData {
        let auth = try await call("auth.test")
        let myID = auth["user_id"] as? String ?? ""
        let users = try await fetchUsers()

        var rawMessages: [[String: Any]] = []
        if let threadTS = reference.threadTS {
            let result = try await call("conversations.replies", query: [
                URLQueryItem(name: "channel", value: reference.channelID),
                URLQueryItem(name: "ts", value: threadTS),
                URLQueryItem(name: "limit", value: "100")
            ])
            rawMessages = result["messages"] as? [[String: Any]] ?? []
        } else {
            let result = try await call("conversations.history", query: [
                URLQueryItem(name: "channel", value: reference.channelID),
                URLQueryItem(name: "latest", value: reference.messageTS),
                URLQueryItem(name: "inclusive", value: "true"),
                URLQueryItem(name: "limit", value: "1")
            ])
            rawMessages = result["messages"] as? [[String: Any]] ?? []
            if let message = rawMessages.first {
                let hasThread = (message["thread_ts"] as? String) != nil
                    || ((message["reply_count"] as? Int) ?? 0) > 0
                if hasThread {
                    let parentTS = (message["thread_ts"] as? String) ?? reference.messageTS
                    let threadResult = try await call("conversations.replies", query: [
                        URLQueryItem(name: "channel", value: reference.channelID),
                        URLQueryItem(name: "ts", value: parentTS),
                        URLQueryItem(name: "limit", value: "100")
                    ])
                    rawMessages = threadResult["messages"] as? [[String: Any]] ?? rawMessages
                }
            }
        }

        let messages: [SlackMessage] = rawMessages.compactMap { raw in
            guard let ts = raw["ts"] as? String,
                  let timestamp = parseSlackTimestamp(ts) else { return nil }
            let userID = raw["user"] as? String
            let author = users[userID ?? ""] ?? (raw["username"] as? String) ?? "Someone"
            let rawText = raw["text"] as? String ?? ""
            return SlackMessage(
                id: ts,
                authorName: author,
                authorID: userID,
                text: cleanSlackText(rawText, users: users),
                timestamp: timestamp,
                isFromCurrentUser: userID == myID
            )
        }

        var permalink: URL?
        if let result = try? await call("chat.getPermalink", query: [
            URLQueryItem(name: "channel", value: reference.channelID),
            URLQueryItem(name: "message_ts", value: reference.messageTS)
        ]), let link = result["permalink"] as? String {
            permalink = URL(string: link)
        }

        return SlackThreadData(messages: messages, permalink: permalink, currentUserID: myID)
    }

    // MARK: - Helpers

    private func fetchUsers() async throws -> [String: String] {
        var users: [String: String] = [:]
        var cursor: String?
        var pages = 0
        repeat {
            var query = [URLQueryItem(name: "limit", value: "200")]
            if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
            let result = try await call("users.list", query: query)
            let members = result["members"] as? [[String: Any]] ?? []
            for member in members {
                guard let id = member["id"] as? String else { continue }
                let profile = member["profile"] as? [String: Any]
                let name = (profile?["display_name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? (profile?["real_name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? (member["real_name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? (member["name"] as? String)
                    ?? id
                users[id] = name
            }
            cursor = ((result["response_metadata"] as? [String: Any])?["next_cursor"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            pages += 1
        } while cursor != nil && pages < 5
        return users
    }

    private func call(_ method: String, query: [URLQueryItem] = []) async throws -> [String: Any] {
        var components = URLComponents(url: base.appendingPathComponent(method), resolvingAgainstBaseURL: false)
        if !query.isEmpty { components?.queryItems = query }
        guard let url = components?.url else { throw APIError.invalidURL }
        let (data, _) = try await APIClient.request(url, headers: [
            "Authorization": "Bearer \(token.trimmingCharacters(in: .whitespacesAndNewlines))"
        ])
        let object = try APIClient.json(data)
        if let ok = object["ok"] as? Bool, !ok {
            throw APIError.provider("Slack: \(object["error"] as? String ?? "unknown error")")
        }
        return object
    }

    private func parseSlackTimestamp(_ ts: String) -> Date? {
        guard let seconds = Double(ts.split(separator: ".").first ?? "") else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    private func cleanSlackText(_ text: String, users: [String: String]) -> String {
        var cleaned = text
        // <@U123> -> @Name
        if let regex = try? NSRegularExpression(pattern: "<@([A-Z0-9]+)(?:\\|[^>]+)?>") {
            let ns = cleaned as NSString
            let matches = regex.matches(in: cleaned, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() where match.numberOfRanges > 1 {
                let id = ns.substring(with: match.range(at: 1))
                let replacement = "@\(users[id] ?? id)"
                cleaned = (cleaned as NSString).replacingCharacters(in: match.range, with: replacement)
            }
        }
        // <https://url|label> -> label (url), <https://url> -> url
        if let regex = try? NSRegularExpression(pattern: "<(https?://[^>|]+)(?:\\|([^>]+))?>") {
            let ns = cleaned as NSString
            let matches = regex.matches(in: cleaned, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() {
                let url = ns.substring(with: match.range(at: 1))
                let label = match.numberOfRanges > 2 && match.range(at: 2).location != NSNotFound
                    ? ns.substring(with: match.range(at: 2))
                    : url
                cleaned = (cleaned as NSString).replacingCharacters(in: match.range, with: label == url ? url : "\(label) (\(url))")
            }
        }
        cleaned = cleaned
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
        return cleaned
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func truncate(_ string: String, to limit: Int) -> String {
        guard string.count > limit else { return string }
        return String(string.prefix(limit - 1)) + "…"
    }
}
