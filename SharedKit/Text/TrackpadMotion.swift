import Foundation

/// Un geste lent ajuste le curseur à la lettre, un geste rapide parcourt les mots.
public struct TrackpadMotion {
    private static let wordSpeed: CGFloat = 300
    private static let letterSpeed: CGFloat = 175
    private static let wordStep: CGFloat = 18
    private static let characterStep: CGFloat = 5
    private static let lineStep: CGFloat = 19

    private var lastPoint: CGPoint
    private var lastTime: TimeInterval
    private var speed: CGFloat?
    private var byWord = false
    private var horizontal: CGFloat = 0
    private var vertical: CGFloat = 0
    private var latest: (point: CGPoint, time: TimeInterval)?

    public init(origin: CGPoint, time: TimeInterval) {
        lastPoint = origin
        lastTime = time
    }

    public mutating func move(to point: CGPoint, time: TimeInterval) {
        latest = (point, time)
    }

    /// Échantillonner une seule fois par image, même si plusieurs touchers arrivent ensemble.
    public mutating func takeSteps() -> (characters: Int, words: Int, lines: Int) {
        guard let sample = latest else { return (0, 0, 0) }
        latest = nil
        let dx = sample.point.x - lastPoint.x
        let dy = sample.point.y - lastPoint.y
        let elapsed = sample.time - lastTime
        lastPoint = sample.point
        lastTime = sample.time

        // Un glissement vertical conserve la colonne, même en cas de légère dérive.
        if dx != 0, abs(dx) * 2 >= abs(dy) {
            let dt = min(max(elapsed, 1.0 / 240), 1.0 / 30)
            let instant = abs(dx) / dt
            // Après une pause ou un demi-tour, ne pas conserver une fraction de mot.
            if byWord && (horizontal * dx < 0 || elapsed > 0.08) {
                horizontal = 0
                byWord = false
                speed = nil
            }
            // Un geste très lent reprend immédiatement la précision, même après un saut.
            let previous = elapsed > 0.08 || instant < 90 ? instant : (speed ?? instant)
            let velocity = instant + (previous - instant) * exp(-dt / 0.022)
            speed = velocity
            // Deux seuils pour ne pas alterner entre mots et lettres à vitesse intermédiaire.
            let fast = velocity >= (byWord ? Self.letterSpeed : Self.wordSpeed)
            if fast != byWord {
                byWord = fast
                horizontal = 0
            }
            if byWord {
                horizontal += dx
            } else {
                // Courbe de précision d'origine, de 35 % à 100 % entre 40 et 220 pt/s.
                let progress = min(1, max(0, (velocity - 40) / 180))
                horizontal += dx * (0.35 + 0.65 * progress)
            }
        } else if dy != 0 {
            speed = nil
            horizontal = 0
            byWord = false
        }
        if abs(dy) > abs(dx) * 0.25 { vertical += dy }
        let distance = byWord ? Self.wordStep : Self.characterStep
        let steps = Int(horizontal / distance)
        let lines = Int(vertical / Self.lineStep)
        horizontal -= CGFloat(steps) * distance
        vertical -= CGFloat(lines) * Self.lineStep
        return (byWord ? 0 : steps, byWord ? steps : 0, lines)
    }
}

/// Débuts de mots dans l'instantané du geste, en indices de caractères Swift.
public struct TrackpadWords {
    private let starts: [Int]
    public let count: Int

    public init(text: String) {
        let chars = Array(text)
        count = chars.count
        var positions = [Int]()
        var inside = false
        for (i, char) in chars.enumerated() {
            if TextRules.isWordCharacter(char) {
                if !inside { positions.append(i) }
                inside = true
            } else if inside, char == "'" || char == "’" || char == "-",
                      i + 1 < chars.count, TextRules.isWordCharacter(chars[i + 1]) {
                continue
            } else {
                inside = false
            }
        }
        starts = positions
    }

    /// Dans les deux sens, viser le début de mot strictement suivant ou précédent.
    public func position(from cursor: Int, by words: Int) -> Int {
        guard words != 0 else { return cursor }
        guard !starts.isEmpty else { return min(count, max(0, cursor + words)) }
        if words > 0 {
            let next = starts.firstIndex { $0 > cursor } ?? starts.endIndex
            let target = next + words - 1
            return target < starts.endIndex ? starts[target] : count
        }
        let previous = starts.lastIndex { $0 < cursor } ?? -1
        let target = previous + words + 1
        return target >= 0 ? starts[target] : 0
    }
}
