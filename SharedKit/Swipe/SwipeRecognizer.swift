import CoreGraphics
import Foundation

/// Position des lettres sur le clavier affiché (dépend de la disposition et de la taille).
public struct SwipeKeyboard: Equatable, Sendable {
    public let centers: [Character: CGPoint]
    /// Distance entre deux touches voisines : unité de toutes les mesures du swipe.
    public let keyWidth: CGFloat

    public init(centers: [Character: CGPoint], keyWidth: CGFloat) {
        self.centers = centers
        self.keyWidth = max(keyWidth, 1)
    }

    public init(geometry: KeyboardGeometry) {
        var centers: [Character: CGPoint] = [:]
        for key in geometry.keys {
            if case .character(let text) = key.kind, text.count == 1, let letter = text.first, letter.isLetter {
                centers[letter] = CGPoint(x: key.visualFrame.midX, y: key.visualFrame.midY)
            }
        }
        self.init(centers: centers, keyWidth: geometry.keyPitch)
    }

    private static let expansions: [Character: [Character]] = ["œ": ["o", "e"], "æ": ["a", "e"], "ß": ["s"]]

    /// Touches à parcourir pour écrire `word` : accents ramenés à la lettre de base
    /// (sauf si la touche existe, comme « ü » en QWERTZ), apostrophes et tirets ignorés,
    /// lettres doublées fusionnées (on ne fait pas de boucle sur « ll »).
    /// nil si une lettre n'existe pas sur ce clavier.
    public func keySequence(for word: String) -> [Character]? {
        var result: [Character] = []
        for character in word.lowercased() {
            if character == "'" || character == "’" || character == "-" { continue }
            let letters: [Character]
            if centers[character] != nil {
                letters = [character]
            } else if let expanded = Self.expansions[character] {
                letters = expanded
            } else {
                letters = Array(TextFolding.fold(String(character)))
            }
            for letter in letters {
                guard centers[letter] != nil else { return nil }
                if result.last != letter { result.append(letter) }
            }
        }
        return result
    }

    /// Touches les plus proches d'un point (au plus `limit`, à moins de 0,75 touche de la plus proche).
    func nearestKeys(to point: CGPoint, limit: Int) -> Set<Character> {
        let sorted = centers
            .map { (key: $0.key, distance: SwipeGeometry.distance($0.value, point)) }
            .sorted { $0.distance < $1.distance }
        guard let best = sorted.first?.distance else { return [] }
        return Set(sorted.prefix(limit).filter { $0.distance <= best + keyWidth * 0.75 }.map(\.key))
    }
}

/// Un mot du vocabulaire du swipe.
public struct SwipeWord: Sendable {
    public let text: String
    /// Fréquence relative dans la langue (0…1).
    public let frequency: Double

    public init(text: String, frequency: Double) {
        self.text = text
        self.frequency = frequency
    }
}

public struct SwipeCandidate: Equatable, Sendable {
    public let text: String
    public let score: Double
}

/// Reconnaissance d'un tracé : chaque mot candidat a un « chemin idéal » (la ligne
/// qui relie les centres de ses lettres). On compare le tracé à ce chemin, puis on
/// pondère par la probabilité du mot (fréquence et contexte).
///
/// 1. Filtre rapide : première lettre près du début du tracé, dernière près de la fin,
///    longueur du tracé comparable à celle du chemin idéal.
/// 2. Distance de position : tracé et chemin rééchantillonnés en 32 points, écart moyen.
/// 3. Alignement des lettres (programmation dynamique) : chaque lettre, dans l'ordre,
///    doit être survolée par le tracé.
/// 4. Score = vraisemblance géométrique (Huber) + 0,25 × log(probabilité du mot).
public final class SwipeIndex {
    public let keyboard: SwipeKeyboard

    private struct Entry {
        let text: String
        let lower: String
        let points: [CGPoint]
        let lastKey: Character
        let length: CGFloat
        let frequency: Double
    }

    private var byFirstKey: [Character: [Entry]] = [:]

    static let sampleCount = 32
    static let sigma = 0.35
    static let languageWeight = 0.25
    static let alignmentWeight: CGFloat = 1.2

    public init(words: [SwipeWord], keyboard: SwipeKeyboard) {
        self.keyboard = keyboard
        var seen = Set<String>()
        for word in words {
            let lower = word.text.lowercased()
            guard seen.insert(lower).inserted,
                  let keys = keyboard.keySequence(for: word.text), keys.count >= 2,
                  let first = keys.first, let last = keys.last else { continue }
            let points = keys.compactMap { keyboard.centers[$0] }
            byFirstKey[first, default: []].append(Entry(
                text: word.text, lower: lower, points: points, lastKey: last,
                length: SwipeGeometry.length(points), frequency: word.frequency
            ))
        }
    }

    /// Meilleurs mots pour un tracé. `contextScore` : probabilité du mot (minuscules) dans le contexte.
    public func candidates(for path: [CGPoint], limit: Int, contextScore: (String) -> Double) -> [SwipeCandidate] {
        guard path.count >= 2, let start = path.first, let end = path.last else { return [] }
        let unit = keyboard.keyWidth
        let startKeys = keyboard.nearestKeys(to: start, limit: 3)
        let endKeys = keyboard.nearestKeys(to: end, limit: 3)
        let pathLength = SwipeGeometry.length(path)
        let sampled = SwipeGeometry.resample(path, count: Self.sampleCount, knownLength: pathLength)
        // Une dérive régulière peut décaler tout le tracé. On corrige partiellement
        // le biais des extrémités quand les deux pointent dans la même direction.
        var aligned: [Character: [Character: [CGPoint]]] = [:]
        for first in startKeys {
            for last in endKeys {
                guard let a = keyboard.centers[first], let b = keyboard.centers[last] else { continue }
                let dx = ((a.x - start.x) + (b.x - end.x)) / 2
                let dy = ((a.y - start.y) + (b.y - end.y)) / 2
                let discrepancy = hypot(a.x - start.x - dx, a.y - start.y - dy)
                let gain = 0.6 * max(0, 1 - discrepancy / (0.5 * unit))
                let scale = min(gain, 0.22 * unit / max(1, hypot(dx, dy)))
                aligned[first, default: [:]][last] = sampled.map { CGPoint(x: $0.x + dx * scale, y: $0.y + dy * scale) }
            }
        }

        guard limit > 0 else { return [] }
        var matches: [(entry: Entry, geometric: Double)] = []
        for key in startKeys {
            for entry in byFirstKey[key] ?? [] where endKeys.contains(entry.lastKey) {
                let ratio = pathLength / max(entry.length, unit)
                guard ratio > 0.5, ratio < 2.2 else { continue }
                let template = SwipeGeometry.resample(entry.points, count: Self.sampleCount, knownLength: entry.length)
                let trace = aligned[key]?[entry.lastKey] ?? sampled
                let location = SwipeGeometry.meanDistance(trace, template) / unit
                let alignment = SwipeGeometry.alignmentCost(letters: entry.points, path: trace) / unit
                let cost = Double(location + Self.alignmentWeight * alignment)
                // Perte de Huber : sur un tracé bruité, ne pas laisser quelques
                // écarts géométriques écraser la fréquence et le contexte.
                let residual = cost / Self.sigma
                let geometric = residual < 1.5 ? -0.5 * residual * residual : -1.5 * (residual - 0.75)
                matches.append((entry, geometric))
            }
        }
        // Les probabilités du moteur sont dans [0, 1]. Le score géométrique est donc
        // une borne supérieure qui évite des requêtes SQLite pour les formes éloignées.
        matches.sort { $0.geometric > $1.geometric }
        var results: [SwipeCandidate] = []
        for (entry, geometric) in matches {
            if results.count == limit, let worst = results.last, geometric < worst.score { break }
            let probability = min(1, max(1e-9, entry.frequency * 0.16, contextScore(entry.lower)))
            let score = geometric + Self.languageWeight * log(probability)
            results.append(SwipeCandidate(text: entry.text, score: score))
            results.sort { $0.score == $1.score ? $0.text < $1.text : $0.score > $1.score }
            if results.count > limit { results.removeLast() }
        }
        return results
    }
}

/// Outils géométriques du swipe.
enum SwipeGeometry {
    /// Lisse les petites oscillations, sans arrondir les virages entre deux touches.
    static func denoise(_ points: [CGPoint], unit: CGFloat) -> [CGPoint] {
        guard points.count >= 5 else { return points }
        var filtered = points
        for i in 1..<(points.count - 1) {
            let a = points[i - 1], b = points[i], c = points[i + 1]
            guard max(distance(a, b), distance(b, c)) < unit,
                  distance(b, CGPoint(x: (a.x + c.x) / 2, y: (a.y + c.y) / 2)) < unit * 0.35 else { continue }
            filtered[i] = CGPoint(x: (a.x + 2 * b.x + c.x) / 4, y: (a.y + 2 * b.y + c.y) / 4)
        }
        return filtered
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    static func length(_ points: [CGPoint]) -> CGFloat {
        var total: CGFloat = 0
        for i in points.indices.dropFirst() { total += distance(points[i - 1], points[i]) }
        return total
    }

    /// `count` points régulièrement espacés le long de la ligne brisée.
    static func resample(_ points: [CGPoint], count: Int, knownLength: CGFloat? = nil) -> [CGPoint] {
        guard let first = points.first, count > 1 else { return Array(repeating: points.first ?? .zero, count: max(count, 1)) }
        let total = knownLength ?? length(points)
        guard total > 0, points.count > 1 else { return Array(repeating: first, count: count) }
        let step = total / CGFloat(count - 1)
        var result = [first]
        var accumulated: CGFloat = 0
        var previous = first
        var index = 1
        while index < points.count, result.count < count {
            let current = points[index]
            let segment = distance(previous, current)
            if segment > 0, accumulated + segment >= step {
                let t = (step - accumulated) / segment
                let point = CGPoint(x: previous.x + t * (current.x - previous.x), y: previous.y + t * (current.y - previous.y))
                result.append(point)
                previous = point
                accumulated = 0
            } else {
                accumulated += segment
                previous = current
                index += 1
            }
        }
        while result.count < count { result.append(points[points.count - 1]) }
        return result
    }

    static func meanDistance(_ a: [CGPoint], _ b: [CGPoint]) -> CGFloat {
        guard !a.isEmpty, a.count == b.count else { return .infinity }
        var total: CGFloat = 0
        for i in a.indices { total += distance(a[i], b[i]) }
        return total / CGFloat(a.count)
    }

    /// Coût moyen d'alignement des lettres sur le tracé : la 1re lettre au début,
    /// la dernière à la fin, les autres dans l'ordre (indices croissants).
    static func alignmentCost(letters: [CGPoint], path: [CGPoint]) -> CGFloat {
        guard let firstLetter = letters.first, !path.isEmpty else { return .infinity }
        var previous = [CGFloat](repeating: .infinity, count: path.count)
        previous[0] = distance(firstLetter, path[0])
        for letter in letters.dropFirst() {
            var best = CGFloat.infinity
            for index in path.indices {
                best = min(best, previous[index])
                previous[index] = best + distance(letter, path[index])
            }
        }
        return previous[path.count - 1] / CGFloat(letters.count)
    }
}
