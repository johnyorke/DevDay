import SwiftUI

struct AddItemSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let editingItem: Item?

    @State private var looseText = ""
    @State private var title: String
    @State private var hasDueDate: Bool
    @State private var dueDate: Date
    @State private var notes: String
    @State private var urlString: String
    @State private var sourceLabel: String
    @State private var isInterpreting = false
    @State private var interpreterError: String?
    @State private var formError: String?

    init(editingItem: Item? = nil) {
        self.editingItem = editingItem
        _title = State(initialValue: editingItem?.title ?? "")
        _hasDueDate = State(initialValue: editingItem?.dueDate != nil)
        _dueDate = State(initialValue: editingItem?.dueDate ?? DateUtils.date(byAddingDays: 1))
        _notes = State(initialValue: editingItem?.notes ?? "")
        _urlString = State(initialValue: editingItem?.url?.absoluteString ?? "")
        _sourceLabel = State(initialValue: editingItem?.sourceLabel ?? "")
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(editingItem == nil ? "New Item" : "Edit Item")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Divider()

            Form {
                if editingItem == nil {
                    Section {
                        HStack(spacing: 8) {
                            TextField("e.g. review Sam’s design doc tomorrow", text: $looseText)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit { interpret() }
                            Button {
                                interpret()
                            } label: {
                                if isInterpreting {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Label("Interpret", systemImage: "sparkles")
                                }
                            }
                            .disabled(looseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isInterpreting)
                        }
                        if let interpreterError {
                            Label(interpreterError, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        Text("Uses Apple’s on-device model. Every field stays editable below.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } header: {
                        Text("Describe It")
                    }
                }

                Section {
                    TextField("Title", text: $title)
                    Toggle("Due date", isOn: $hasDueDate.animation())
                    if hasDueDate {
                        DatePicker("Due", selection: $dueDate, displayedComponents: .date)
                    }
                    TextField("Source label (optional)", text: $sourceLabel)
                    TextField("URL (optional)", text: $urlString)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Notes")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextEditor(text: $notes)
                            .font(.body)
                            .frame(height: 90)
                            .padding(4)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                            )
                    }
                } header: {
                    Text("Item")
                }

                if let formError {
                    Section {
                        Label(formError, systemImage: "exclamationmark.circle.fill")
                            .foregroundStyle(.red)
                            .font(.callout)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                if editingItem == nil && !looseText.isEmpty {
                    Text("Tip: press Interpret to fill fields from loose text.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
            .padding(16)
        }
        .frame(width: 540, height: editingItem == nil ? 590 : 460)
    }

    private func interpret() {
        let text = looseText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isInterpreting = true
        interpreterError = nil
        formError = nil
        Task {
            do {
                let parsed = try await store.interpret(text)
                title = parsed.title
                if let parsedDue = parsed.dueDate {
                    dueDate = parsedDue
                    hasDueDate = true
                }
                if let source = parsed.source, !source.isEmpty {
                    sourceLabel = source
                }
                if let url = parsed.url {
                    urlString = url.absoluteString
                }
            } catch {
                interpreterError = error.localizedDescription
            }
            isInterpreting = false
        }
    }

    private func save() {
        formError = nil
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else {
            formError = "Add a title first."
            return
        }
        let parsedURL: URL?
        if urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parsedURL = nil
        } else {
            parsedURL = parseURL(urlString)
            if parsedURL == nil {
                formError = "That URL doesn’t look valid."
                return
            }
        }
        let due = hasDueDate ? DateUtils.startOfDay(dueDate) : nil
        if let editingItem {
            store.updateManualItem(
                id: editingItem.id,
                title: cleanTitle,
                dueDate: due,
                notes: notes,
                url: parsedURL,
                sourceLabel: sourceLabel
            )
        } else {
            let item = store.addManualItem(
                title: cleanTitle,
                dueDate: due,
                notes: notes,
                url: parsedURL,
                sourceLabel: sourceLabel
            )
            store.showToast(text: "Added “\(item.title)”", canUndo: false)
        }
        dismiss()
    }

    private func parseURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), url.scheme != nil {
            return url
        }
        return URL(string: "https://\(trimmed)")
    }
}
