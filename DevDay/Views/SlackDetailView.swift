import SwiftUI

struct SlackMessageRow: View {
    let message: SlackMessage

    private var initials: String {
        let parts = message.authorName.split(separator: " ")
        let letters = parts.prefix(2).compactMap { $0.first }.map(String.init).joined()
        return letters.isEmpty ? "?" : letters.uppercased()
    }

    private var timestampLabel: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(message.timestamp) {
            return message.timestamp.formatted(.dateTime.hour().minute())
        }
        return message.timestamp.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(initials)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(message.isFromCurrentUser ? Color.accentColor : Color.gray.opacity(0.7), in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(message.authorName)
                        .font(.headline)
                    if message.isFromCurrentUser {
                        Text("you")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(timestampLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(message.text)
                    .font(.body)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }
}

struct SlackDetailView: View {
    @Environment(AppStore.self) private var store
    let item: Item
    let reference: SlackReference

    @State private var thread: SlackThreadData?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var permalink: URL?

    private var openURL: URL {
        if let permalink { return permalink }
        if let url = item.url { return url }
        var components = URLComponents(string: "https://slack.com/app_redirect")
        components?.queryItems = [URLQueryItem(name: "channel", value: reference.channelID)]
        return components?.url ?? URL(string: "https://slack.com")!
    }

    private var fallbackMessages: [SlackMessage] {
        [SlackMessage(
            id: reference.messageTS,
            authorName: reference.authorName,
            authorID: reference.authorID,
            text: reference.text,
            timestamp: parseTimestamp(reference.messageTS) ?? item.createdAt,
            isFromCurrentUser: false
        )]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(reference.channelName.map { "#\($0)" } ?? "Direct Message")
                        .font(.headline)
                    Text("Slack")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if isLoading {
                    ProgressView().controlSize(.small)
                }
                Button {
                    NSWorkspace.shared.open(openURL)
                } label: {
                    Label("Open in Slack", systemImage: "arrow.up.right.square")
                }
                .buttonStyle(.bordered)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .foregroundStyle(.orange)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                    }

                    let messages = thread?.messages ?? fallbackMessages
                    ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                        if index > 0 && index < messages.count {
                            Divider()
                                .padding(.vertical, 2)
                        }
                        SlackMessageRow(message: message)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task(id: item.id) {
            await loadThread()
        }
    }

    private func loadThread() async {
        permalink = item.url
        guard let token = KeychainStore.token(for: TokenAccount.slack), !token.isEmpty else {
            errorMessage = "Configure a Slack token in Settings to load this thread."
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let data = try await SlackClient(token: token).fetchThread(for: reference)
            thread = data
            if let link = data.permalink {
                permalink = link
            }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func parseTimestamp(_ ts: String) -> Date? {
        guard let seconds = Double(ts.split(separator: ".").first ?? "") else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
}
