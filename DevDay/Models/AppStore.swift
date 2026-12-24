import Foundation
import Observation
import SwiftUI

@Observable
@MainActor
final class AppStore {
    var activeItems: [Item] = []
    var completedItems: [Item] = []
    var selectedItemID: UUID?
    var showingCompleted = false
    var isAddingItem = false
    var toast: ToastMessage?
    var pendingDueDateUpdate: PendingDueDateUpdate?
    var integrationErrors: [IntegrationKind: String] = [:]
    var refreshingProviders: Set<IntegrationKind> = []
    var configuredProviders: Set<IntegrationKind> = []
    var lastRefreshed: Date?

    @ObservationIgnored private var suppressedExternalIDs: Set<String> = []
    @ObservationIgnored private var undoRecord: UndoRecord?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    struct ToastMessage: Identifiable, Equatable {
        let id = UUID()
        var text: String
        var canUndo: Bool
    }

    struct PendingDueDateUpdate: Identifiable {
        let id = UUID()
        var itemID: UUID
        var title: String
        var newIndex: Int
        var suggestedDate: Date
    }

    private struct UndoRecord {
        var entries: [(item: Item, index: Int)]
        var previousSuppressed: Set<String>
    }

    var isRefreshing: Bool { !refreshingProviders.isEmpty }

    var selectedItem: Item? {
        let source = showingCompleted ? completedItems : activeItems
        guard let selectedItemID else { return source.first }
        return source.first { $0.id == selectedItemID }
    }

    init(loadPersisted: Bool = true) {
        if loadPersisted {
            let state = Persistence.load()
            activeItems = state.active
            completedItems = state.completed
            suppressedExternalIDs = Set(state.suppressedExternalIDs)
        }
        configuredProviders = Set(IntegrationKind.allCases.filter { kind in
            !(KeychainStore.token(for: kind.tokenAccount) ?? "").isEmpty
        })
        selectedItemID = activeItems.first?.id
    }

    // MARK: - Persistence

    private func persistNow() {
        Persistence.save(PersistedState(
            active: activeItems,
            completed: completedItems,
            suppressedExternalIDs: Array(suppressedExternalIDs)
        ))
    }

    private func persistSoon() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.persistNow()
        }
    }

    // MARK: - Selection

    func setShowingCompleted(_ value: Bool) {
        showingCompleted = value
        let list = value ? completedItems : activeItems
        if let selectedItemID, list.contains(where: { $0.id == selectedItemID }) {
            return
        }
        selectedItemID = list.first?.id
    }

    // MARK: - Manual items

    @discardableResult
    func addManualItem(title: String, dueDate: Date?, notes: String?, url: URL?, sourceLabel: String?) -> Item {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanNotes = notes?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSource = sourceLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = Item(
            source: .manual,
            kind: .manual,
            title: cleanTitle.isEmpty ? "Untitled" : cleanTitle,
            dueDate: dueDate.map { DateUtils.startOfDay($0) },
            notes: (cleanNotes?.isEmpty ?? true) ? nil : cleanNotes,
            url: url,
            sourceLabel: (cleanSource?.isEmpty ?? true) ? nil : cleanSource,
            createdAt: .now
        )
        insertActive(item)
        showingCompleted = false
        selectedItemID = item.id
        persistNow()
        return item
    }

    func updateManualItem(id: UUID, title: String, dueDate: Date?, notes: String?, url: URL?, sourceLabel: String?) {
        guard let index = activeItems.firstIndex(where: { $0.id == id }) else { return }
        let wasDueToday = activeItems[index].isDueToday
        let cleanNotes = notes?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSource = sourceLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
        activeItems[index].title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        activeItems[index].dueDate = dueDate.map { DateUtils.startOfDay($0) }
        activeItems[index].notes = (cleanNotes?.isEmpty ?? true) ? nil : cleanNotes
        activeItems[index].url = url
        activeItems[index].sourceLabel = (cleanSource?.isEmpty ?? true) ? nil : cleanSource
        if activeItems[index].isDueToday && !wasDueToday {
            moveToTop(id: id)
        }
        persistNow()
    }

    func updateNotes(id: UUID, notes: String) {
        guard let index = activeItems.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        activeItems[index].notes = trimmed.isEmpty ? nil : notes
        persistSoon()
    }

    func applyDueDateFromDrag(itemID: UUID, date: Date) {
        guard let index = activeItems.firstIndex(where: { $0.id == itemID }) else { return }
        activeItems[index].dueDate = DateUtils.startOfDay(date)
        persistNow()
    }

    // MARK: - Ordering

    private func insertActive(_ item: Item) {
        let index = Item.insertionIndex(for: item, in: activeItems)
        activeItems.insert(item, at: index)
    }

    private func moveToTop(id: UUID) {
        guard let index = activeItems.firstIndex(where: { $0.id == id }), index > 0 else { return }
        let item = activeItems.remove(at: index)
        activeItems.insert(item, at: 0)
    }

    private func moveToStartOfTierOne(id: UUID) {
        guard let index = activeItems.firstIndex(where: { $0.id == id }) else { return }
        let item = activeItems.remove(at: index)
        let target = activeItems.firstIndex { $0.priorityTier() > 0 } ?? activeItems.count
        activeItems.insert(item, at: target)
    }

    private func moveToTier(id: UUID, toEnd: Bool) {
        guard let index = activeItems.firstIndex(where: { $0.id == id }) else { return }
        let item = activeItems.remove(at: index)
        let tier = item.priorityTier()
        if toEnd {
            if let last = activeItems.lastIndex(where: { $0.priorityTier() <= tier }) {
                activeItems.insert(item, at: last + 1)
            } else {
                activeItems.insert(item, at: 0)
            }
        } else {
            let target = activeItems.firstIndex { $0.priorityTier() > tier } ?? activeItems.count
            activeItems.insert(item, at: target)
        }
    }

    func moveActiveItems(from offsets: IndexSet, to destination: Int) {
        guard showingCompleted == false else { return }
        let movingIDs = offsets.compactMap { index in
            activeItems.indices.contains(index) ? activeItems[index].id : nil
        }
        activeItems.move(fromOffsets: offsets, toOffset: destination)
        persistNow()

        guard movingIDs.count == 1, let movedID = movingIDs.first,
              let newIndex = activeItems.firstIndex(where: { $0.id == movedID }) else { return }
        let item = activeItems[newIndex]
        let suggested = suggestedDueDate(forDropAt: newIndex)
        pendingDueDateUpdate = PendingDueDateUpdate(
            itemID: item.id,
            title: item.title,
            newIndex: newIndex,
            suggestedDate: suggested
        )
    }

    private func suggestedDueDate(forDropAt index: Int) -> Date {
        let today = DateUtils.startOfDay(.now)
        if index == 0 { return today }
        let above = activeItems.prefix(index)
        if above.contains(where: { $0.priorityTier() == 0 }) {
            return DateUtils.date(byAddingDays: 1)
        }
        if let nearestDue = above.reversed().compactMap({ $0.dueDate }).first {
            return DateUtils.startOfDay(nearestDue)
        }
        return DateUtils.date(byAddingDays: 1)
    }

    func acceptPendingDueDateUpdate() {
        guard let pending = pendingDueDateUpdate else { return }
        if let index = activeItems.firstIndex(where: { $0.id == pending.itemID }) {
            activeItems[index].dueDate = pending.suggestedDate
            persistNow()
            let label = DateUtils.relativeDueLabel(pending.suggestedDate)
            showToast(text: "Due date set to \(label)", canUndo: false)
        }
        pendingDueDateUpdate = nil
    }

    func dismissPendingDueDateUpdate() {
        pendingDueDateUpdate = nil
    }

    // MARK: - Completion + undo

    func completeItem(id: UUID, reason: String = "Completed", userInitiated: Bool = true) {
        guard activeItems.contains(where: { $0.id == id }) else { return }
        completeItems(ids: [id], reason: reason, userInitiated: userInitiated)
    }

    func completeSelectedItem() {
        guard !showingCompleted, let id = selectedItemID else { return }
        completeItem(id: id)
    }

    private func completeItems(ids: Set<UUID>, reason: String, reasons: [UUID: String] = [:], userInitiated: Bool) {
        let now = Date()
        let entries = activeItems.enumerated()
            .filter { ids.contains($0.element.id) }
            .map { (item: $0.element, index: $0.offset) }
        guard !entries.isEmpty else { return }

        let previousSuppressed = suppressedExternalIDs
        let completed = entries.map { entry -> Item in
            var item = entry.item
            if userInitiated, let externalID = item.externalID {
                suppressedExternalIDs.insert(externalID)
            }
            item.completedAt = now
            item.completedReason = reasons[item.id] ?? reason
            return item
        }
        completedItems.insert(contentsOf: completed.reversed(), at: 0)
        activeItems.removeAll { ids.contains($0.id) }

        let selectedIndex = entries.first?.index ?? 0
        if showingCompleted == false {
            if let selected = selectedItemID, ids.contains(selected) {
                if activeItems.isEmpty {
                    selectedItemID = nil
                } else {
                    selectedItemID = activeItems[min(selectedIndex, activeItems.count - 1)].id
                }
            } else if selectedItemID == nil {
                selectedItemID = activeItems.first?.id
            }
        }

        undoRecord = UndoRecord(entries: entries, previousSuppressed: previousSuppressed)
        let text: String
        if entries.count == 1 {
            let prefix = userInitiated ? "Completed" : "Resolved"
            text = "\(prefix) “\(entries[0].item.title)”"
        } else {
            text = userInitiated ? "\(entries.count) items completed" : "\(entries.count) items resolved"
        }
        showToast(text: text, canUndo: true)
        persistNow()
    }

    func undoLastCompletion() {
        guard let record = undoRecord else { return }
        for entry in record.entries {
            completedItems.removeAll { $0.id == entry.item.id }
            var restored = entry.item
            restored.completedAt = nil
            restored.completedReason = nil
            let index = min(entry.index, activeItems.count)
            activeItems.insert(restored, at: index)
        }
        suppressedExternalIDs = record.previousSuppressed
        selectedItemID = record.entries.first?.item.id
        undoRecord = nil
        toastTask?.cancel()
        toast = nil
        persistNow()
    }

    func restoreCompletedItem(id: UUID) {
        guard let index = completedItems.firstIndex(where: { $0.id == id }) else { return }
        var item = completedItems.remove(at: index)
        item.completedAt = nil
        item.completedReason = nil
        if let externalID = item.externalID {
            suppressedExternalIDs.remove(externalID)
        }
        if let existingIndex = activeItems.firstIndex(where: { $0.id == item.id }) {
            activeItems[existingIndex] = item
        } else {
            let insertion = Item.insertionIndex(for: item, in: activeItems)
            activeItems.insert(item, at: insertion)
        }
        showingCompleted = false
        selectedItemID = item.id
        persistNow()
    }

    // MARK: - Toast

    func showToast(text: String, canUndo: Bool) {
        toastTask?.cancel()
        let message = ToastMessage(text: text, canUndo: canUndo)
        toast = message
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            if self?.toast?.id == message.id {
                self?.toast = nil
                self?.undoRecord = nil
            }
        }
    }

    func flushPendingSave() {
        saveTask?.cancel()
        persistNow()
    }

    func dismissToast() {
        toastTask?.cancel()
        toast = nil
        undoRecord = nil
    }

    // MARK: - URL scheme

    func handleIncomingURL(_ url: URL) {
        guard url.scheme?.lowercased() == "inbox" else { return }
        let host = url.host?.lowercased() ?? ""
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        guard host == "add" || path == "add" else { return }

        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var params: [String: String] = [:]
        for item in components?.queryItems ?? [] {
            if let value = item.value {
                params[item.name.lowercased()] = value.replacingOccurrences(of: "+", with: " ")
            }
        }

        let rawTitle = (params["title"] ?? params["text"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawTitle.isEmpty else {
            showToast(text: "Link is missing a title", canUndo: false)
            return
        }

        let explicitDue = params["due"].flatMap { DateParser.parse($0) }
        let explicitSource = params["source"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let explicitURL = params["url"].flatMap { parseURL($0) }
        let notes = params["notes"]
        let hasExplicitFields = params["due"] != nil || params["notes"] != nil || params["url"] != nil || params["source"] != nil
        let shouldInterpret = params["text"] != nil || !hasExplicitFields

        Task { [weak self] in
            let interpreted = shouldInterpret ? (try? await TextInterpreter.interpret(rawTitle)) : nil
            guard let self else { return }
            let title = interpreted?.title ?? rawTitle
            let due = explicitDue ?? interpreted?.dueDate
            let source = (explicitSource?.isEmpty == false) ? explicitSource : interpreted?.source
            let url = explicitURL ?? interpreted?.url
            let item = self.addManualItem(title: title, dueDate: due, notes: notes, url: url, sourceLabel: source)
            self.showToast(text: "Added “\(item.title)”", canUndo: false)
        }
    }

    private func parseURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed), url.scheme != nil { return url }
        return URL(string: "https://\(trimmed)")
    }

    // MARK: - Text interpretation

    func interpret(_ text: String) async throws -> InterpretedItem {
        try await TextInterpreter.interpret(text)
    }

    // MARK: - Integrations

    func refreshConfigured() async {
        for kind in IntegrationKind.allCases where configuredProviders.contains(kind) {
            await refresh(kind)
        }
    }

    func refresh(_ kind: IntegrationKind) async {
        guard let token = KeychainStore.token(for: kind.tokenAccount), !token.isEmpty else {
            configuredProviders.remove(kind)
            integrationErrors[kind] = nil
            return
        }
        configuredProviders.insert(kind)
        guard !refreshingProviders.contains(kind) else { return }
        refreshingProviders.insert(kind)
        defer { refreshingProviders.remove(kind) }

        do {
            let snapshot: [RemoteItem]
            switch kind {
            case .github:
                snapshot = try await GitHubClient(token: token).fetchSnapshot()
            case .linear:
                snapshot = try await LinearClient(token: token).fetchSnapshot()
            case .slack:
                snapshot = try await SlackClient(token: token).fetchSnapshot()
            }
            integrationErrors[kind] = nil
            applySnapshot(snapshot, for: kind)
            lastRefreshed = Date()
        } catch {
            integrationErrors[kind] = error.localizedDescription
        }
    }

    func tokenChanged(for kind: IntegrationKind) {
        configuredProviders.insert(kind)
        integrationErrors[kind] = nil
        Task { [weak self] in
            await self?.refresh(kind)
        }
    }

    func tokenRemoved(for kind: IntegrationKind) {
        KeychainStore.deleteToken(for: kind.tokenAccount)
        configuredProviders.remove(kind)
        integrationErrors[kind] = nil
    }

    private func applySnapshot(_ snapshot: [RemoteItem], for kind: IntegrationKind) {
        let source: SourceKind
        switch kind {
        case .github: source = .github
        case .linear: source = .linear
        case .slack: source = .slack
        }

        let snapshotByID = Dictionary(snapshot.map { ($0.externalID, $0) }, uniquingKeysWith: { first, _ in first })
        let snapshotIDs = Set(snapshotByID.keys)
        let providerPrefix = "\(source.rawValue):"
        // Keep suppressing an item while it is still present remotely, and clear
        // suppression once it has disappeared so a future re-request can show again.
        // Leave other providers' suppressions untouched.
        suppressedExternalIDs = suppressedExternalIDs.filter { id in
            guard id.hasPrefix(providerPrefix) else { return true }
            return snapshotIDs.contains(id)
        }

        let now = Date()
        var toComplete = Set<UUID>()
        var completionReasons: [UUID: String] = [:]

        let reasonForKind: (ItemKind) -> String = { kind in
            switch kind {
            case .reviewRequest: return "Review submitted or no longer requested"
            case .ownPullRequest: return "Published PR merged or closed"
            case .linearIssue: return "Issue completed or unassigned"
            case .slackDM: return "No longer waiting for a reply"
            case .slackMention, .manual: return "No longer needs action"
            }
        }

        // Update existing items for this provider. Work from a copy because
        // reordering mutates activeItems.
        let existingRemote = activeItems.filter { $0.source == source && $0.externalID != nil }
        for existing in existingRemote {
            guard let externalID = existing.externalID else { continue }
            guard let index = activeItems.firstIndex(where: { $0.id == existing.id }) else { continue }

            if let remote = snapshotByID[externalID] {
                var updated = existing
                let oldTier = existing.priorityTier(now: now)
                let wasDueToday = existing.isDueToday

                updated.title = remote.title
                if let url = remote.url { updated.url = url }
                if let notes = remote.notes { updated.notes = notes }
                updated.blocksOthers = remote.blocksOthers
                updated.needsAction = remote.needsAction
                updated.ciStatus = remote.ciStatus
                updated.waitingSince = remote.waitingSince
                updated.slack = remote.slack
                updated.externalID = remote.externalID
                if updated.dueDate == nil, let due = remote.dueDate {
                    updated.dueDate = due
                }
                activeItems[index] = updated

                let newTier = updated.priorityTier(now: now)
                if updated.isDueToday && !wasDueToday {
                    moveToTop(id: updated.id)
                } else if existing.kind == .ownPullRequest {
                    if updated.needsAction && !existing.needsAction {
                        moveToStartOfTierOne(id: updated.id)
                    } else if !updated.needsAction && existing.needsAction {
                        moveToTier(id: updated.id, toEnd: true)
                    }
                } else if newTier != oldTier {
                    if newTier < oldTier {
                        moveToTier(id: updated.id, toEnd: false)
                    } else {
                        moveToTier(id: updated.id, toEnd: true)
                    }
                }
            } else if existing.kind != .slackMention {
                toComplete.insert(existing.id)
                completionReasons[existing.id] = reasonForKind(existing.kind)
            }
        }

        // Add newly seen remote items.
        for remote in snapshot {
            if activeItems.contains(where: { $0.externalID == remote.externalID }) { continue }
            if suppressedExternalIDs.contains(remote.externalID) { continue }
            let item = remote.makeItem()
            insertActive(item)
        }

        if !toComplete.isEmpty {
            completeItems(ids: toComplete, reason: "No longer needs action", reasons: completionReasons, userInitiated: false)
        }
        persistNow()
    }
}

extension AppStore {
    static var preview: AppStore {
        let store = AppStore(loadPersisted: false)
        let now = Date()
        store.activeItems = [
            Item(source: .github, kind: .reviewRequest, title: "Add retry backoff to webhook delivery", createdAt: now.addingTimeInterval(-3600), blocksOthers: true),
            Item(source: .manual, kind: .manual, title: "Review Sam’s design doc", dueDate: DateUtils.startOfDay(now), sourceLabel: "Claude Code", createdAt: now.addingTimeInterval(-7200)),
            Item(source: .slack, kind: .slackDM, title: "Priya: Can you take a look at the staging deploy?", createdAt: now.addingTimeInterval(-1800), blocksOthers: true, waitingSince: now.addingTimeInterval(-1800)),
            Item(source: .github, kind: .ownPullRequest, title: "Refactor billing client retries", createdAt: now.addingTimeInterval(-86400 * 3), needsAction: true, ciStatus: .failing, waitingSince: now.addingTimeInterval(-86400 * 3))
        ]
        store.selectedItemID = store.activeItems.first?.id
        return store
    }
}
