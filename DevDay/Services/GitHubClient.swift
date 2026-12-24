import Foundation

struct GitHubClient {
    let token: String

    private var headers: [String: String] {
        [
            "Authorization": "Bearer \(token)",
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28"
        ]
    }

    private let base = "https://api.github.com"

    func fetchSnapshot() async throws -> [RemoteItem] {
        let login = try await currentUserLogin()
        let reviewIssues = try await searchIssues(query: "is:pr is:open review-requested:@me archived:false")
        let ownIssues = try await searchIssues(query: "is:pr is:open author:@me archived:false")

        var items: [RemoteItem] = reviewIssues.compactMap { issue in
            reviewRequestItem(from: issue)
        }

        for issue in ownIssues {
            if let own = try await ownPullRequestItem(from: issue, me: login) {
                items.append(own)
            }
        }
        return items
    }

    private func currentUserLogin() async throws -> String {
        let data = try await get("/user")
        let object = try APIClient.json(data)
        guard let login = object["login"] as? String else {
            throw APIError.decoding("Missing login from /user.")
        }
        return login
    }

    private func searchIssues(query: String) async throws -> [[String: Any]] {
        let data = try await get("/search/issues", queryItems: [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "per_page", value: "50"),
            URLQueryItem(name: "sort", value: "created"),
            URLQueryItem(name: "order", value: "asc")
        ])
        let object = try APIClient.json(data)
        return object["items"] as? [[String: Any]] ?? []
    }

    private func reviewRequestItem(from issue: [String: Any]) -> RemoteItem? {
        guard let number = issue["number"] as? Int,
              let title = issue["title"] as? String,
              let repo = repositorySlug(from: issue),
              let htmlURLString = issue["html_url"] as? String,
              let htmlURL = URL(string: htmlURLString) else { return nil }

        let createdAt = DateUtils.parseISO8601(issue["updated_at"] as? String)
            ?? DateUtils.parseISO8601(issue["created_at"] as? String)
            ?? .now

        return RemoteItem(
            source: .github,
            kind: .reviewRequest,
            externalID: "github:review:\(repo)#\(number)",
            title: title,
            dueDate: nil,
            url: htmlURL,
            notes: nil,
            createdAt: createdAt,
            blocksOthers: true,
            needsAction: false,
            ciStatus: nil,
            waitingSince: nil,
            slack: nil
        )
    }

    private func ownPullRequestItem(from issue: [String: Any], me: String) async throws -> RemoteItem? {
        guard let number = issue["number"] as? Int,
              let repo = repositorySlug(from: issue) else { return nil }

        let (owner, name) = splitRepo(repo)
        let detailData = try await get("/repos/\(owner)/\(name)/pulls/\(number)")
        let detail = try APIClient.json(detailData)

        let title = detail["title"] as? String ?? issue["title"] as? String ?? "Pull request"
        let htmlURL = (detail["html_url"] as? String).flatMap(URL.init(string:))
            ?? (issue["html_url"] as? String).flatMap(URL.init(string:))
        let createdString = detail["created_at"] as? String ?? issue["created_at"] as? String
        let createdAt = DateUtils.parseISO8601(createdString) ?? .now
        let head = detail["head"] as? [String: Any]
        let sha = head?["sha"] as? String

        let ciStatus: CIStatus?
        if let sha {
            ciStatus = try await checkStatus(owner: owner, repo: name, sha: sha)
        } else {
            ciStatus = nil
        }

        var latestOwnActivity = Date.distantPast
        var latestIncomingActivity: Date?

        // Issue comments (general PR conversation)
        let issueComments = try await getArray("/repos/\(owner)/\(name)/issues/\(number)/comments", queryItems: [
            URLQueryItem(name: "per_page", value: "100")
        ])
        for comment in issueComments {
            let login = (comment["user"] as? [String: Any])?["login"] as? String
            guard let date = DateUtils.parseISO8601(comment["created_at"] as? String) else { continue }
            if login == me {
                latestOwnActivity = max(latestOwnActivity, date)
            } else if login != nil {
                if let current = latestIncomingActivity {
                    latestIncomingActivity = max(current, date)
                } else {
                    latestIncomingActivity = date
                }
            }
        }

        // Review comments (inline)
        let reviewComments = try await getArray("/repos/\(owner)/\(name)/pulls/\(number)/comments", queryItems: [
            URLQueryItem(name: "per_page", value: "100")
        ])
        for comment in reviewComments {
            let login = (comment["user"] as? [String: Any])?["login"] as? String
            guard let date = DateUtils.parseISO8601(comment["created_at"] as? String) else { continue }
            if login == me {
                latestOwnActivity = max(latestOwnActivity, date)
            } else if login != nil {
                if let current = latestIncomingActivity {
                    latestIncomingActivity = max(current, date)
                } else {
                    latestIncomingActivity = date
                }
            }
        }

        // Reviews: changes requested / commented reviews are incoming; own review counts as response.
        let reviews = try await getArray("/repos/\(owner)/\(name)/pulls/\(number)/reviews", queryItems: [
            URLQueryItem(name: "per_page", value: "100")
        ])
        for review in reviews {
            let login = (review["user"] as? [String: Any])?["login"] as? String
            guard let date = DateUtils.parseISO8601(review["submitted_at"] as? String) else { continue }
            if login == me {
                latestOwnActivity = max(latestOwnActivity, date)
            } else if login != nil {
                let state = (review["state"] as? String)?.uppercased() ?? ""
                if state == "CHANGES_REQUESTED" || state == "COMMENTED" {
                    if let current = latestIncomingActivity {
                        latestIncomingActivity = max(current, date)
                    } else {
                        latestIncomingActivity = date
                    }
                }
            }
        }

        // Any pushed commit addresses outstanding comments.
        let commits = try await getArray("/repos/\(owner)/\(name)/pulls/\(number)/commits", queryItems: [
            URLQueryItem(name: "per_page", value: "100")
        ])
        if let lastCommit = commits.last,
           let commit = lastCommit["commit"] as? [String: Any],
           let committer = commit["committer"] as? [String: Any],
           let date = DateUtils.parseISO8601(committer["date"] as? String) {
            latestOwnActivity = max(latestOwnActivity, date)
        }

        let hasUnaddressedComment: Bool = {
            guard let incoming = latestIncomingActivity else { return false }
            return incoming > latestOwnActivity
        }()

        let needsAction = (ciStatus == .failing) || hasUnaddressedComment

        return RemoteItem(
            source: .github,
            kind: .ownPullRequest,
            externalID: "github:pr:\(repo)#\(number)",
            title: title,
            dueDate: nil,
            url: htmlURL,
            notes: nil,
            createdAt: createdAt,
            blocksOthers: false,
            needsAction: needsAction,
            ciStatus: ciStatus,
            waitingSince: createdAt,
            slack: nil
        )
    }

    private func checkStatus(owner: String, repo: String, sha: String) async throws -> CIStatus? {
        let checksData = try await get("/repos/\(owner)/\(repo)/commits/\(sha)/check-runs", queryItems: [
            URLQueryItem(name: "per_page", value: "100")
        ])
        let checksObject = try APIClient.json(checksData)
        let runs = checksObject["check_runs"] as? [[String: Any]] ?? []

        if !runs.isEmpty {
            var hasPending = false
            for run in runs {
                let status = run["status"] as? String
                let conclusion = (run["conclusion"] as? String)?.lowercased()
                if status != "completed" {
                    hasPending = true
                    continue
                }
                switch conclusion {
                case "failure", "timed_out", "cancelled", "action_required", "startup_failure", "stale":
                    return .failing
                case "pending":
                    hasPending = true
                default:
                    break
                }
            }
            return hasPending ? .pending : .passing
        }

        // Fall back to commit statuses when no check runs exist.
        let statusData = try await get("/repos/\(owner)/\(repo)/commits/\(sha)/status")
        let statusObject = try APIClient.json(statusData)
        let total = statusObject["total_count"] as? Int ?? 0
        guard total > 0 else { return nil }
        switch (statusObject["state"] as? String)?.lowercased() {
        case "failure", "error": return .failing
        case "pending": return .pending
        case "success": return .passing
        default: return nil
        }
    }

    private func get(_ path: String, queryItems: [URLQueryItem] = []) async throws -> Data {
        guard var components = URLComponents(string: base + path) else { throw APIError.invalidURL }
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url else { throw APIError.invalidURL }
        let (data, _) = try await APIClient.request(url, headers: headers)
        return data
    }

    private func getArray(_ path: String, queryItems: [URLQueryItem]) async throws -> [[String: Any]] {
        let data = try await get(path, queryItems: queryItems)
        return try APIClient.jsonArray(data)
    }

    private func repositorySlug(from issue: [String: Any]) -> String? {
        if let repoURL = issue["repository_url"] as? String,
           let url = URL(string: repoURL) {
            let parts = url.pathComponents.filter { $0 != "/" }
            if parts.count >= 2 {
                return "\(parts[parts.count - 2])/\(parts[parts.count - 1])"
            }
        }
        if let html = issue["html_url"] as? String,
           let url = URL(string: html) {
            let parts = url.pathComponents.filter { $0 != "/" }
            if parts.count >= 2 {
                return "\(parts[0])/\(parts[1])"
            }
        }
        return nil
    }

    private func splitRepo(_ slug: String) -> (String, String) {
        let parts = slug.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return (slug, "") }
        return (parts[0], parts[1])
    }
}
