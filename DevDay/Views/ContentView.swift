import SwiftUI
import AppKit

struct ContentView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var editingItem: Item?

    var body: some View {
        @Bindable var store = store
        HSplitView {
            leftPane
                .frame(minWidth: 340, idealWidth: 400, maxWidth: 540)
            rightPane
                .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 920, minHeight: 560)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    store.isAddingItem = true
                } label: {
                    Label("Add Item", systemImage: "plus")
                }
                .help("Add Item (⌘N)")

                Button {
                    Task { await store.refreshConfigured() }
                } label: {
                    if store.isRefreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(store.isRefreshing || store.configuredProviders.isEmpty)
                .help("Refresh Integrations (⌘R)")

                Button {
                    store.completeSelectedItem()
                } label: {
                    Label("Complete", systemImage: "checkmark.circle")
                }
                .disabled(store.showingCompleted || store.selectedItem == nil)
                .help("Mark Complete (⌘↩)")

                if !store.integrationErrors.isEmpty {
                    SettingsLink {
                        Label("Integration Error", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    .help("Review integration errors in Settings")
                } else {
                    SettingsLink {
                        Label("Settings", systemImage: "gearshape")
                    }
                    .help("Settings (⌘,)")
                }
            }
        }
        .sheet(isPresented: $store.isAddingItem) {
            AddItemSheet()
        }
        .sheet(item: $editingItem) { item in
            AddItemSheet(editingItem: item)
        }
        .alert(
            "Update due date?",
            isPresented: Binding(
                get: { store.pendingDueDateUpdate != nil },
                set: { if !$0 { store.dismissPendingDueDateUpdate() } }
            ),
            presenting: store.pendingDueDateUpdate
        ) { pending in
            Button("Set Due Date to \(DateUtils.relativeDueLabel(pending.suggestedDate))") {
                store.acceptPendingDueDateUpdate()
            }
            Button("Keep Current Due Date", role: .cancel) {
                store.dismissPendingDueDateUpdate()
            }
        } message: { pending in
            Text("You moved “\(pending.title)” to position \(pending.newIndex + 1). Update its due date to \(DateUtils.relativeDueLabel(pending.suggestedDate))?")
        }
        .overlay(alignment: .bottom) {
            toastOverlay
        }
        .animation(.snappy(duration: 0.22), value: store.toast)
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase != .active {
                store.flushPendingSave()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await store.refreshConfigured() }
        }
        .task {
            await store.refreshConfigured()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else { break }
                await store.refreshConfigured()
            }
        }
    }

    // MARK: - Left pane

    private var selectionBinding: Binding<UUID?> {
        Binding(get: { store.selectedItemID }, set: { store.selectedItemID = $0 })
    }

    private var leftPane: some View {
        VStack(spacing: 0) {
            HStack {
                Picker(
                    "View",
                    selection: Binding(
                        get: { store.showingCompleted },
                        set: { store.setShowingCompleted($0) }
                    )
                ) {
                    Text("Inbox").tag(false)
                    Text("Completed").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            if store.showingCompleted {
                completedList
            } else {
                activeList
            }
        }
    }

    @ViewBuilder
    private var activeList: some View {
        if store.activeItems.isEmpty {
            ContentUnavailableView {
                Label("Nothing in Your Inbox", systemImage: "tray")
            } description: {
                if store.configuredProviders.isEmpty {
                    Text("Add a manual to-do, or connect GitHub, Linear, and Slack in Settings.")
                } else {
                    Text("You’re all caught up.")
                }
            } actions: {
                Button("Add Item") { store.isAddingItem = true }
                SettingsLink { Text("Open Settings…") }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(selection: selectionBinding) {
                ForEach(store.activeItems) { item in
                    ItemRow(item: item) {
                        store.completeItem(id: item.id)
                    }
                    .tag(item.id)
                    .contextMenu { contextMenu(for: item) }
                }
                .onMove { offsets, destination in
                    store.moveActiveItems(from: offsets, to: destination)
                }
            }
            .listStyle(.inset)
        }
    }

    @ViewBuilder
    private var completedList: some View {
        if store.completedItems.isEmpty {
            ContentUnavailableView {
                Label("No Completed Items", systemImage: "checkmark.circle")
            } description: {
                Text("Items you complete or that resolve themselves will appear here permanently.")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(selection: selectionBinding) {
                ForEach(store.completedItems) { item in
                    CompletedRow(item: item)
                        .tag(item.id)
                        .contextMenu {
                            Button("Restore to Inbox") {
                                store.restoreCompletedItem(id: item.id)
                            }
                        }
                }
            }
            .listStyle(.inset)
        }
    }

    @ViewBuilder
    private func contextMenu(for item: Item) -> some View {
        Button("Mark Complete") {
            store.completeItem(id: item.id)
        }
        if item.source == .manual {
            Button("Edit…") {
                editingItem = item
            }
        }
        if let url = item.url, item.source != .linear, LinkPolicy.canOpenExternally(url) {
            Divider()
            Button("Open in Browser") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    // MARK: - Right pane

    @ViewBuilder
    private var rightPane: some View {
        if let item = store.selectedItem {
            ItemDetailView(item: item)
        } else {
            ContentUnavailableView {
                Label("Select an Item", systemImage: "sidebar.right")
            } description: {
                Text("Choose something from the list to see its details.")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Toast

    @ViewBuilder
    private var toastOverlay: some View {
        if let toast = store.toast {
            HStack(spacing: 12) {
                Text(toast.text)
                    .lineLimit(1)
                if toast.canUndo {
                    Button("Undo") {
                        store.undoLastCompletion()
                    }
                    .buttonStyle(.borderless)
                    .fontWeight(.semibold)
                }
                Button {
                    store.dismissToast()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.quaternary))
            .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
            .padding(.bottom, 16)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

struct ItemDetailView: View {
    @Environment(AppStore.self) private var store
    let item: Item

    var body: some View {
        Group {
            if item.isCompleted {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Label("Completed \(DateUtils.completedLabel(item.completedAt ?? .now))", systemImage: "checkmark.circle.fill")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        if let reason = item.completedReason, !reason.isEmpty, item.completedReason != "Completed" {
                            Text("· \(reason)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button("Restore to Inbox") {
                            store.restoreCompletedItem(id: item.id)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    Divider()
                    detailContent
                }
            } else {
                detailContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var detailContent: some View {
        if item.source == .slack, let reference = item.slack {
            SlackDetailView(item: item, reference: reference)
        } else if item.source == .linear {
            LinearDetailView(item: item)
        } else if item.source == .manual {
            if let url = item.url {
                WebPane(url: url, title: item.title)
            } else if item.isCompleted {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 8) {
                            SourceIconView(item: item)
                            Text(item.title)
                                .font(.title3.weight(.semibold))
                                .textSelection(.enabled)
                        }
                        if let notes = item.notes, !notes.isEmpty {
                            Text(notes)
                                .textSelection(.enabled)
                        } else {
                            Text("No notes.")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ManualDetailView(item: item)
            }
        } else if let url = item.url {
            WebPane(url: url, title: item.title)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    SourceIconView(item: item)
                    Text(item.title)
                        .font(.title3.weight(.semibold))
                        .textSelection(.enabled)
                }
                if let notes = item.notes, !notes.isEmpty {
                    Text(notes)
                        .textSelection(.enabled)
                } else {
                    Text("No link is available for this item.")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

#Preview {
    ContentView()
        .environment(AppStore.preview)
}

struct LinearDetailView: View {
    let item: Item

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 10) {
                    SourceIconView(item: item)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title)
                            .font(.title3.weight(.semibold))
                            .textSelection(.enabled)
                        HStack(spacing: 10) {
                            Text("Linear")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if let dueDate = item.dueDate {
                                Label(DateUtils.relativeDueLabel(dueDate), systemImage: "calendar")
                                    .font(.caption)
                                    .foregroundStyle(item.isDueToday ? Color.accentColor : .secondary)
                            }
                        }
                    }
                }

                Divider()

                if let notes = item.notes, !notes.isEmpty {
                    Text(notes)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("No description.")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
