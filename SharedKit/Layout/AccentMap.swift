import Foundation

/// Variantes proposées par un appui long sur une touche.
public enum AccentMap {
    private static let table: [String: [String]] = [
        "a": ["à", "â", "æ", "á", "ä", "ã", "å", "ā"],
        "c": ["ç", "ć", "č"],
        "e": ["é", "è", "ê", "ë", "ē", "ė", "ę"],
        "i": ["î", "ï", "í", "ì", "į", "ī"],
        "l": ["ł"],
        "n": ["ñ", "ń"],
        "o": ["ô", "œ", "ö", "ò", "ó", "õ", "ø", "ō"],
        "s": ["ś", "š"],
        "u": ["ù", "û", "ü", "ú", "ū"],
        "y": ["ÿ"],
        "z": ["ž", "ź", "ż"],
        "'": ["’", "‘", "`"],
        "\"": ["«", "»", "“", "”", "„"],
        "-": ["–", "—", "•"],
        ".": [",", "?", "!", "…", "'", ":", ";"],
        "?": ["¿"],
        "!": ["¡"],
        "€": ["$", "£", "¥", "¢", "₩"],
        "0": ["°"],
        "&": ["§"],
    ]

    /// En espagnol, l'accent de la langue passe en tête : c'est celui que l'appui long présélectionne.
    private static let spanish: [String: [String]] = [
        "a": ["á"], "e": ["é"], "i": ["í"], "o": ["ó"], "u": ["ú", "ü"], "n": ["ñ"],
        ".": [",", "?", "¿", "!", "¡"],
    ]

    /// Variantes de `base`, en majuscules si besoin. Tableau vide si aucune.
    public static func variants(for base: String, uppercase: Bool, language: Language = .french) -> [String] {
        guard var list = table[base.lowercased()] else { return [] }
        if language == .spanish, let first = spanish[base.lowercased()] {
            list = Array((first + list.filter { !first.contains($0) }).prefix(max(list.count, first.count)))
        }
        return uppercase ? list.map { $0.uppercased() } : list
    }
}
