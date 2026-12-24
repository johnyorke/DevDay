import Foundation
import FoundationModels

struct InterpretedItem: Sendable {
    var title: String
    var dueDate: Date?
    var source: String?
    var url: URL?
}

enum InterpreterError: LocalizedError {
    case unavailable(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let reason): return reason
        case .failed(let message): return message
        }
    }
}

@Generable
private struct ParsedInboxItem {
    @Guide(description: "A short, clear imperative title for the task, with date words, source labels, and URLs removed. Keep names and specifics.")
    var title: String

    @Guide(description: "The due date as YYYY-MM-DD. Resolve relative words like today, tomorrow, or Monday using the current date given in the instructions. Use an empty string if no due date was stated.")
    var dueDate: String

    @Guide(description: "A short source label if the text names a tool, product, or workflow such as Jira, Notion, Claude Code, or email. Use an empty string if none is stated.")
    var source: String

    @Guide(description: "A URL if the text contains one, otherwise an empty string. Never invent a URL.")
    var url: String
}

enum TextInterpreter {
    static func interpret(_ text: String) async throws -> InterpretedItem {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw InterpreterError.failed("Nothing to interpret.")
        }

        let model = SystemLanguageModel.default
        switch model.availability {
        case .available:
            break
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible:
                throw InterpreterError.unavailable("On-device interpretation is not available on this Mac.")
            case .appleIntelligenceNotEnabled:
                throw InterpreterError.unavailable("Turn on Apple Intelligence in System Settings to interpret loose text.")
            case .modelNotReady:
                throw InterpreterError.unavailable("The on-device model is still getting ready. Try again in a moment.")
            @unknown default:
                throw InterpreterError.unavailable("On-device interpretation is currently unavailable.")
            }
        }

        let now = Date()
        let formatter = DateFormatter()
        formatter.calendar = Calendar.current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd (EEEE)"
        let today = formatter.string(from: now)

        let instructions = """
        You turn a short note into fields for a to-do list.
        Today is \(today). Use the local calendar and timezone.
        Return the task's title, an optional due date as YYYY-MM-DD, an optional source label, and an optional URL.
        Only extract what is stated or directly implied. Never invent a date, source, or link.
        """

        do {
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(
                to: trimmed,
                generating: ParsedInboxItem.self,
                options: GenerationOptions(temperature: 0.1)
            )
            let content = response.content
            let title = content.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let dueDate = DateParser.parse(content.dueDate)
            let source = content.source.trimmingCharacters(in: .whitespacesAndNewlines)
            let urlString = content.url.trimmingCharacters(in: .whitespacesAndNewlines)
            let url: URL? = {
                guard !urlString.isEmpty else { return nil }
                if let url = URL(string: urlString), url.scheme != nil { return url }
                if let url = URL(string: "https://\(urlString)") { return url }
                return nil
            }()
            return InterpretedItem(
                title: title.isEmpty ? trimmed : title,
                dueDate: dueDate,
                source: source.isEmpty ? nil : source,
                url: url
            )
        } catch {
            throw InterpreterError.failed("Could not interpret the text: \(error.localizedDescription)")
        }
    }
}
