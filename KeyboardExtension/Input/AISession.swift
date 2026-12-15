import Foundation
import SharedKit

/// Seules les demandes et réponses explicites restent en RAM. Le document brut n'est pas archivé.
struct AISession {
    private var exchanges: [String] = []
    private var document: UUID?
    private(set) var provider: AIProvider?
    var isEmpty: Bool { exchanges.isEmpty }

    mutating func bind(document: UUID?, provider: AIProvider) {
        guard self.document != document || self.provider != provider else { return }
        exchanges.removeAll()
        self.document = document
        self.provider = provider
    }

    private func request(_ action: AIAction) -> String? {
        switch action {
        case .custom(let text): text
        case .development(let tool): tool.instruction
        default: nil
        }
    }

    mutating func remember(_ action: AIAction, answer: String, startingNewThread: Bool = false) {
        guard let question = request(action), !answer.isEmpty else { return }
        if startingNewThread { exchanges.removeAll() }
        exchanges.append("Question: \(question.prefix(320))\nAnswer: \(answer.prefix(1100))")
        exchanges = Array(exchanges.suffix(4))
    }

    func contextualize(_ action: AIAction) -> AIAction {
        guard let question = request(action), !isEmpty else { return action }
        let history = exchanges.joined(separator: "\n").suffix(2400)
        return .custom("Previous exchanges (context only):\n\(history)\nCurrent request: \(question)")
    }
}
