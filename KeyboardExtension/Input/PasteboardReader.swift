import UIKit
import ImageIO
import UniformTypeIdentifiers
import os
import SharedKit

/// Lecture du contenu du presse-papiers, hors du fil principal et avec un délai maximal.
///
/// `UIPasteboard.string` peut bloquer : iOS peut attendre une autorisation de collage
/// que le clavier ne sait pas afficher. Sur le fil principal, tout le clavier se figerait.
/// `UIPasteboard` est Sendable : on le lit en arrière-plan et on abandonne après `timeout`.
enum PasteboardReader {
    /// `.some(texte)` si la lecture a abouti (texte éventuellement nil), nil si elle a dépassé le délai.
    static func readString(timeout: Duration = .milliseconds(1500)) async -> String?? {
        await read(timeout: timeout) { UIPasteboard.general.string }
    }

    enum Change: Sendable {
        case unchanged
        case ignored(Int)
        case text(Int, String, ClipKind)
        case image(Int, Data, Data)
        case blocked
    }

    /// Même les métadonnées nécessitent un échange avec iOS. Tout se fait hors du fil UI.
    static func change(since last: Int?, images: Bool, excludeSensitive: Bool) async -> Change {
        await read(timeout: .milliseconds(1500)) {
            let board = UIPasteboard.general
            let count = board.changeCount
            guard last != count else { return .unchanged }
            let types = board.types
            guard !types.contains(where: ClipboardFilter.concealedTypes.contains) else { return .ignored(count) }
            if images, board.hasImages, let type = types.first(where: { UTType($0)?.conforms(to: .image) == true }) {
                guard let data = board.data(forPasteboardType: type) else { return .blocked }
                guard board.changeCount == count else { return .unchanged }
                if let thumb = thumbnail(data) { return .image(count, data, thumb) }
            }
            guard board.hasStrings || board.hasURLs else { return .ignored(count) }
            guard let text = board.string ?? board.url?.absoluteString else { return .blocked }
            guard board.changeCount == count else { return .unchanged }
            // Filtrage et détection du code hors du fil qui traite les frappes.
            guard ClipboardFilter.shouldStore(text, pasteboardTypes: types, excludeSensitive: excludeSensitive)
            else { return .ignored(count) }
            let stored = String(text.prefix(ClipboardStore.maxLength))
            return .text(count, stored, ClipKind.classify(stored))
        } ?? .blocked
    }

    static func thumbnail(_ data: Data) -> Data? {
        guard data.count <= ClipboardStore.maxImageBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0, CGImageSourceGetType(source) != nil,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 128,
                kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image).pngData()
    }

    static func read<Value: Sendable>(timeout: Duration, operation: @escaping @Sendable () -> Value) async -> Value? {
        let resumed = OSAllocatedUnfairLock(initialState: false)
        return await withCheckedContinuation { continuation in
            let resumeOnce: @Sendable (Value?) -> Void = { value in
                let first = resumed.withLock { done -> Bool in
                    defer { done = true }
                    return !done
                }
                if first { continuation.resume(returning: value) }
            }
            DispatchQueue.global(qos: .userInitiated).async { resumeOnce(.some(operation())) }
            Task.detached {
                try? await Task.sleep(for: timeout)
                resumeOnce(nil)
            }
        }
    }
}

/// Recherche alimentée par les touches du clavier (emojis, snippets) :
/// tant qu'elle est active, les lettres vont dans la requête, pas dans le champ.
@MainActor
protocol KeyboardSearchField: AnyObject {
    var isSearching: Bool { get }
    func appendToSearch(_ text: String)
    func deleteInSearch()
    func endSearch(returnToPanel: Bool)
    /// Trackpad pendant la saisie : seuls les champs avec un curseur s'en servent.
    func moveInSearch(characters: Int, words: Int)
}

extension KeyboardSearchField {
    func moveInSearch(characters: Int, words: Int) {}
}

extension EmojiController: KeyboardSearchField {}
