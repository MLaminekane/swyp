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

    /// Variantes de `base`, en majuscules si besoin. Tableau vide si aucune.
    public static func variants(for base: String, uppercase: Bool) -> [String] {
        guard let list = table[base.lowercased()] else { return [] }
        return uppercase ? list.map { $0.uppercased() } : list
    }
}
