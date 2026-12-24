import Foundation

enum SourceKind: String, Codable, Hashable, Sendable {
    case github
    case linear
    case slack
    case manual
}

enum ItemKind: String, Codable, Hashable, Sendable {
    case reviewRequest
    case ownPullRequest
    case linearIssue
    case slackDM
    case slackMention
    case manual

    var isRemote: Bool { self != .manual }
}

enum CIStatus: String, Codable, Hashable, Sendable {
    case passing
    case failing
    case pending
}

struct SlackReference: Codable, Hashable, Sendable {
    var channelID: String
    var channelName: String?
    var messageTS: String
    var threadTS: String?
    var authorName: String
    var authorID: String?
    var text: String
}

struct Item: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var source: SourceKind
    var kind: ItemKind
    var title: String
    var dueDate: Date?
    var notes: String?
    var url: URL?
    var sourceLabel: String?
    var externalID: String?
    var createdAt: Date = .now
    var blocksOthers: Bool = false
    var needsAction: Bool = false
    var ciStatus: CIStatus?
    var waitingSince: Date?
    var slack: SlackReference?
    var completedAt: Date?
    var completedReason: String?

    var isCompleted: Bool { completedAt != nil }

    /// The ranking tier for an active item. Lower is more important.
    /// 0: due today (or overdue)
    /// 1: blocking another person, or an own PR that needs the user's action
    /// 2: ordinary items (arrival order)
    /// 3: own PRs with nothing needed from the user
    func priorityTier(now: Date = .now, calendar: Calendar = .current) -> Int {
        if let dueDate {
            let dueDay = calendar.startOfDay(for: dueDate)
            let today = calendar.startOfDay(for: now)
            if dueDay <= today { return 0 }
        }
        switch kind {
        case .reviewRequest:
            return 1
        case .ownPullRequest:
            return needsAction ? 1 : 3
        case .slackDM:
            return blocksOthers ? 1 : 2
        case .slackMention, .linearIssue:
            return 2
        case .manual:
            return blocksOthers ? 1 : 2
        }
    }

    func waitingDays(now: Date = .now, calendar: Calendar = .current) -> Int? {
        guard kind == .ownPullRequest else { return nil }
        let start = waitingSince ?? createdAt
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: now)).day ?? 0
        return max(0, days)
    }

    var isDueToday: Bool {
        guard let dueDate else { return false }
        return Calendar.current.isDateInToday(dueDate)
    }
}

extension Item {
    static func defaultOrder(_ items: [Item], now: Date = .now) -> [Item] {
        items.sorted { lhs, rhs in
            let lt = lhs.priorityTier(now: now)
            let rt = rhs.priorityTier(now: now)
            if lt != rt { return lt < rt }
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    static func insertionIndex(for item: Item, in active: [Item], now: Date = .now) -> Int {
        let itemTier = item.priorityTier(now: now)
        for (index, existing) in active.enumerated() {
            let existingTier = existing.priorityTier(now: now)
            if itemTier < existingTier { return index }
            if itemTier == existingTier {
                if item.createdAt < existing.createdAt { return index }
                if item.createdAt == existing.createdAt && item.id.uuidString < existing.id.uuidString { return index }
            }
        }
        return active.count
    }
}
