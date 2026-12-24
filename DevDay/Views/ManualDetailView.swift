import SwiftUI

struct ManualDetailView: View {
    @Environment(AppStore.self) private var store
    let item: Item

    @State private var isEditing = false

    private var notesBinding: Binding<String> {
        Binding(
            get: {
                store.activeItems.first(where: { $0.id == item.id })?.notes ?? ""
            },
            set: { newValue in
                store.updateNotes(id: item.id, notes: newValue)
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 10) {
                SourceIconView(item: item)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.title3.weight(.semibold))
                        .textSelection(.enabled)
                    HStack(spacing: 10) {
                        if let sourceLabel = item.sourceLabel, !sourceLabel.isEmpty {
                            Label(sourceLabel, systemImage: SourcePresentation.symbolName(for: item))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let dueDate = item.dueDate {
                            Label(DateUtils.relativeDueLabel(dueDate), systemImage: "calendar")
                                .font(.caption)
                                .foregroundStyle(item.isDueToday ? Color.accentColor : .secondary)
                        }
                    }
                }
                Spacer()
                if item.completedAt == nil {
                    Button("Edit") { isEditing = true }
                        .buttonStyle(.bordered)
                }
            }

            Divider()

            Text("Notes")
                .font(.headline)

            TextEditor(text: notesBinding)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 180, maxHeight: .infinity)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                )
                .overlay(alignment: .topLeading) {
                    if (item.notes ?? "").isEmpty {
                        Text("Add notes…")
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 16)
                            .allowsHitTesting(false)
                    }
                }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(isPresented: $isEditing) {
            AddItemSheet(editingItem: item)
        }
        .onDisappear {
            store.flushPendingSave()
        }
    }
}
