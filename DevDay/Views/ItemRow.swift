import SwiftUI

enum SourcePresentation {
    static func symbolName(for item: Item) -> String {
        switch item.source {
        case .github:
            return "chevron.left.forwardslash.chevron.right"
        case .linear:
            return "square.stack.3d.up"
        case .slack:
            return "number"
        case .manual:
            let label = (item.sourceLabel ?? "").lowercased()
            if label.contains("claude") || label.contains("ai") { return "sparkles" }
            if label.contains("jira") { return "square.stack.3d.up.fill" }
            if label.contains("notion") { return "doc.text" }
            if label.contains("mail") || label.contains("email") { return "envelope" }
            if label.contains("terminal") || label.contains("shell") || label.contains("script") { return "terminal" }
            if label.contains("calendar") { return "calendar" }
            if label.contains("figma") { return "paintpalette" }
            if label.contains("slack") { return "number" }
            if label.contains("github") || label.contains("pr") { return "chevron.left.forwardslash.chevron.right" }
            return "tray"
        }
    }

    static func tint(for item: Item) -> Color {
        switch item.source {
        case .github: return .primary
        case .linear: return .purple
        case .slack: return .accentColor
        case .manual: return .secondary
        }
    }

    static func label(for item: Item) -> String {
        switch item.source {
        case .github: return "GitHub"
        case .linear: return "Linear"
        case .slack: return "Slack"
        case .manual:
            let trimmed = item.sourceLabel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? "Manual" : trimmed
        }
    }
}

struct SourceIconView: View {
    let item: Item

    var body: some View {
        Image(systemName: SourcePresentation.symbolName(for: item))
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(SourcePresentation.tint(for: item))
            .frame(width: 22, height: 22)
            .background(SourcePresentation.tint(for: item).opacity(0.12), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .help(SourcePresentation.label(for: item))
            .accessibilityLabel(SourcePresentation.label(for: item))
    }
}

struct WaitingBadge: View {
    var body: some View {
        Label("Waiting on you", systemImage: "person.fill")
            .labelStyle(.titleAndIcon)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(Color.accentColor)
            .background(Color.accentColor.opacity(0.14), in: Capsule())
            .fixedSize()
            .help("Someone’s waiting on you")
    }
}

struct ItemRow: View {
    let item: Item
    var onComplete: (() -> Void)? = nil

    @State private var isHoveringTick = false

    var body: some View {
        HStack(spacing: 8) {
            if let onComplete {
                Button(action: onComplete) {
                    Image(systemName: isHoveringTick ? "checkmark.circle.fill" : "checkmark.circle")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isHoveringTick ? Color.accentColor : Color.secondary.opacity(0.75))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    isHoveringTick = hovering
                }
                .help("Mark Complete")
                .accessibilityLabel("Mark Complete")
            }

            SourceIconView(item: item)

            Text(item.title)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
                .help(item.title)

            Spacer(minLength: 6)

            if let dueDate = item.dueDate {
                Text(DateUtils.relativeDueLabel(dueDate))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(dueDate < DateUtils.startOfDay(.now) ? Color.red : (item.isDueToday ? Color.accentColor : Color.secondary))
                    .lineLimit(1)
                    .fixedSize()
            }

            if item.blocksOthers {
                WaitingBadge()
            }

            if let days = item.waitingDays() {
                Text(days == 1 ? "waiting 1 day" : "waiting \(days) days")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }

            if item.kind == .ownPullRequest && item.ciStatus == .failing {
                Image(systemName: "flag.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .help("CI is failing")
                    .accessibilityLabel("CI is failing")
            }
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }
}

struct CompletedRow: View {
    let item: Item

    var body: some View {
        HStack(spacing: 8) {
            SourceIconView(item: item)
            Text(item.title)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if let completedAt = item.completedAt {
                Text(DateUtils.completedLabel(completedAt))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }
}
