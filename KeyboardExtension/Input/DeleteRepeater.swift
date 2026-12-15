import Foundation

/// Suppression continue quand on maintient ⌫ :
/// d'abord caractère par caractère, puis mot par mot de plus en plus vite.
@MainActor
final class DeleteRepeater {
    private var task: Task<Void, Never>?

    private enum Timing {
        static let initialDelay = 0.45
        static let characterInterval = 0.085
        static let charactersBeforeWords = 12
        static let firstWordInterval = 0.28
        static let fastestWordInterval = 0.12
        static let acceleration = 0.02
    }

    /// `isHeld` est vérifié avant chaque suppression : si la touche n'est plus maintenue
    /// (relâchement manqué, doigt abandonné), la répétition s'arrête d'elle-même.
    func start(isHeld: @escaping @MainActor () -> Bool,
               deleteCharacter: @escaping @MainActor () -> Void,
               deleteWord: @escaping @MainActor () -> Void) {
        stop()
        task = Task {
            guard await Self.pause(Timing.initialDelay) else { return }
            var count = 0
            while !Task.isCancelled {
                guard isHeld() else { return }
                let interval: Double
                if count < Timing.charactersBeforeWords {
                    deleteCharacter()
                    interval = Timing.characterInterval
                } else {
                    deleteWord()
                    let steps = Double(count - Timing.charactersBeforeWords)
                    interval = max(Timing.fastestWordInterval, Timing.firstWordInterval - steps * Timing.acceleration)
                }
                count += 1
                guard await Self.pause(interval) else { return }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    /// Faux si la tâche a été annulée pendant l'attente.
    private static func pause(_ seconds: Double) async -> Bool {
        do {
            try await Task.sleep(for: .seconds(seconds))
            return true
        } catch {
            return false
        }
    }
}
