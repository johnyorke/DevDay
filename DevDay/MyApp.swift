import SwiftUI

@main
struct DevDayApp: App {
    @State private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
                .onOpenURL { url in
                    store.handleIncomingURL(url)
                }
        }
        .defaultSize(width: 1120, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Item") {
                    store.isAddingItem = true
                }
                .keyboardShortcut("n", modifiers: .command)
            }
            CommandMenu("Item") {
                Button("Mark Complete") {
                    store.completeSelectedItem()
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(store.showingCompleted || store.selectedItem == nil)

                Button("Refresh Integrations") {
                    Task { await store.refreshConfigured() }
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(store.isRefreshing)

                Divider()

                Button("Undo Complete") {
                    store.undoLastCompletion()
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(store.toast?.canUndo != true)
            }
        }

        Settings {
            SettingsView()
                .environment(store)
        }
    }
}
