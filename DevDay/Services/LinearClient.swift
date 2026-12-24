import Foundation

struct LinearClient {
    let token: String

    private let endpoint = URL(string: "https://api.linear.app/graphql")!

    func fetchSnapshot() async throws -> [RemoteItem] {
        let query = """
        query AssignedIssues {
          issues(
            filter: { assignee: { isMe: { eq: true } }, state: { type: { nin: ["completed", "canceled"] } } }
            first: 50
          ) {
            nodes {
              id
              identifier
              title
              url
              dueDate
              description
              createdAt
              updatedAt
              state { name type }
            }
          }
        }
        """
        let body = try JSONSerialization.data(withJSONObject: ["query": query])
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("DevDay/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue(token.trimmingCharacters(in: .whitespacesAndNewlines), forHTTPHeaderField: "Authorization")
        request.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.provider("No HTTP response from Linear.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let message = String(data: data, encoding: .utf8)?.prefix(300).description ?? "Linear request failed."
            throw APIError.http(status: http.statusCode, message: message)
        }

        let object = try APIClient.json(data)
        if let errors = object["errors"] as? [[String: Any]], let first = errors.first {
            throw APIError.provider(first["message"] as? String ?? "Linear GraphQL error.")
        }
        guard let dataObject = object["data"] as? [String: Any],
              let issuesObject = dataObject["issues"] as? [String: Any],
              let nodes = issuesObject["nodes"] as? [[String: Any]] else {
            throw APIError.decoding("Missing issues in Linear response.")
        }

        return nodes.compactMap { node in
            guard let id = node["id"] as? String else { return nil }
            let identifier = node["identifier"] as? String ?? ""
            let title = node["title"] as? String ?? "Untitled issue"
            let displayTitle = identifier.isEmpty ? title : "\(identifier) · \(title)"
            let dueDate = (node["dueDate"] as? String).flatMap { DateParser.parse($0) }
            let createdAt = DateUtils.parseISO8601(node["createdAt"] as? String) ?? .now
            // Deliberately do not store or open Linear's URL: opening it can
            // trigger the system App Store search prompt. The detail pane renders
            // the issue title and description natively instead.
            return RemoteItem(
                source: .linear,
                kind: .linearIssue,
                externalID: "linear:\(id)",
                title: displayTitle,
                dueDate: dueDate,
                url: nil,
                notes: node["description"] as? String,
                createdAt: createdAt,
                blocksOthers: false,
                needsAction: false,
                ciStatus: nil,
                waitingSince: nil,
                slack: nil
            )
        }
    }
}
