import UIKit
import ImageIO
import SharedKit

/// Historique du presse-papiers.
///
/// Fonctionne uniquement avec l'Accès complet et si l'utilisateur l'a activé.
/// Le clavier ne lit le contenu que lorsque `changeCount` a changé (nouvelle copie),
/// jamais en continu : vérification à l'apparition puis toutes les 2 s tant qu'il est affiché.
/// Rien ne quitte l'appareil : tout reste dans clipboard.sqlite (App Group).
@MainActor
@Observable
final class ClipboardController: KeyboardSearchField {
    private let state: KeyboardState
    @ObservationIgnored private var store: ClipboardStore?
    @ObservationIgnored private var monitorTask: Task<Void, Never>?

    private(set) var items: [ClipboardItem] = []
    /// iOS a bloqué la lecture (autorisation de collage) : on n'essaie plus pendant cette session.
    private(set) var isBlockedByPastePermission = false

    private static let lastChangeCountKey = "clipboard.lastChangeCount"
    private static let pollInterval: Duration = .seconds(2)

    init(state: KeyboardState, store: ClipboardStore? = nil) {
        self.store = store
        self.state = state
    }

    /// L'historique est-il utilisable dans l'état actuel ?
    var isAvailable: Bool { state.hasFullAccess && state.settings.clipboardHistoryEnabled }

    // MARK: Surveillance

    func startMonitoring() {
        stopMonitoring()
        isBlockedByPastePermission = false
        guard isAvailable else { items = []; store = nil; return }
        openStoreIfNeeded()
        store?.purge(olderThan: state.settings.clipboardRetentionDays)
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                guard self?.isAvailable == true, self?.store != nil else { return }
                let last = AppGroup.userDefaults.object(forKey: Self.lastChangeCountKey) as? Int
                let excludeSensitive = self?.state.settings.clipboardExcludesSensitive ?? true
                let result = await PasteboardReader.change(since: last, images: self?.state.settings.clipboardImages == true,
                                                            excludeSensitive: excludeSensitive)
                guard !Task.isCancelled, self?.isAvailable == true else { return }
                if self?.state.settings.clipboardExcludesSensitive == excludeSensitive {
                    self?.finishReading(result)
                }
                if self?.isBlockedByPastePermission == true { return }
                try? await Task.sleep(for: Self.pollInterval)
            }
        }
    }

    func stopMonitoring() {
        monitorTask?.cancel()
        monitorTask = nil
        resetPanel()
        items = []
    }

    private func finishReading(_ result: PasteboardReader.Change) {
        // Une autorisation refusée ou tardive ne doit pas faire perdre la copie à la réouverture.
        switch result {
        case .unchanged:
            return
        case .blocked:
            isBlockedByPastePermission = true
        case .ignored(let count):
            AppGroup.userDefaults.set(count, forKey: Self.lastChangeCountKey)
        case .image(let count, let data, let thumbnail):
            guard state.settings.clipboardImages else { return }
            AppGroup.userDefaults.set(count, forKey: Self.lastChangeCountKey)
            store?.addImage(data, thumbnail: thumbnail)
            if state.panel == .clipboard { reload() }
        case .text(let count, let text, let kind):
            AppGroup.userDefaults.set(count, forKey: Self.lastChangeCountKey)
            store?.add(text, classifiedAs: kind)
            if state.panel == .clipboard { reload() }
        }
    }

    // MARK: Panneau

    func reload() {
        guard isAvailable else { items = []; return }
        openStoreIfNeeded()
        items = store?.items() ?? []
        let valid = Set(items.map(\.id))
        selection.removeAll { !valid.contains($0) }
        if let folder, !folders.contains(folder) { self.folder = nil }
    }

    func togglePin(_ item: ClipboardItem) {
        guard isAvailable else { return }
        store?.setPinned(!item.pinned, id: item.id)
        reload()
    }

    func delete(_ item: ClipboardItem) {
        guard isAvailable else { return }
        store?.delete(id: item.id)
        reload()
    }

    func clearUnpinned() {
        guard isAvailable else { return }
        store?.clearUnpinned()
        reload()
    }

    private func openStoreIfNeeded() {
        guard store == nil, let url = ClipboardStore.sharedURL else { return }
        store = try? ClipboardStore(url: url)
    }

    // MARK: Recherche et classement

    var category: ClipKind?
    var favorites = false
    var folder: String?
    var query = ""
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    var notice: String?
    var selecting = false
    private(set) var selection: [Int] = []
    private(set) var prompt: EditableLine?
    private(set) var filingID: Int?
    var isSearching: Bool { prompt != nil }
    var folders: [String] { Set(items.map(\.folder).filter { !$0.isEmpty }).sorted() }
    var visible: [ClipboardItem] {
        items.filter { item in
            (category == nil || item.kind == category) && (!favorites || item.pinned)
                && (folder == nil || item.folder == folder) && item.matches(query)
        }
    }

    func startSearch(filing item: ClipboardItem? = nil) {
        guard isAvailable else { return }
        notice = nil
        filingID = item?.id
        prompt = EditableLine(item == nil ? query : "")
        state.panel = .keys
        state.mode = .letters
        state.shift = .off
    }

    func edit(_ change: (inout EditableLine) -> Void) {
        guard var line = prompt else { return }
        change(&line)
        if line.text.count <= (filingID == nil ? 150 : 40) { prompt = line }
    }
    func appendToSearch(_ text: String) { edit { $0.insert(text) } }
    func deleteInSearch() { edit { $0.deleteBackward() } }
    func moveInSearch(characters: Int, words: Int) {
        edit { line in
            if words != 0 { line.moveCaret(words: words) }
            else { line.moveCaret(by: characters) }
        }
    }

    func endSearch(returnToPanel: Bool) {
        guard let prompt else { return }
        if returnToPanel && isAvailable {
            let value = prompt.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let filingID {
                if !value.isEmpty { move(filingID, to: value) }
            } else { query = value }
        }
        self.prompt = nil
        filingID = nil
        state.panel = .clipboard
    }

    func move(_ id: Int, to name: String) {
        guard isAvailable else { return }
        store?.move(id: id, to: name)
        reload()
    }

    func resetPanel() {
        prompt = nil
        filingID = nil
        query = ""
        category = nil
        favorites = false
        folder = nil
        noticeTask?.cancel()
        endSelection()
    }

    func endSelection() {
        notice = nil
        selecting = false
        selection = []
    }

    func toggleSelection(_ id: Int) {
        notice = nil
        guard isAvailable, selecting, items.contains(where: { $0.id == id }) else { return }
        if let index = selection.firstIndex(of: id) { selection.remove(at: index) }
        else { selection.append(id) }
    }

    func paste(_ item: ClipboardItem, using actions: KeyboardActionHandler) {
        guard isAvailable else { return }
        notice = nil
        if item.kind == .image {
            guard let data = store?.image(id: item.id),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let type = CGImageSourceGetType(source) else { return }
            let board = UIPasteboard.general
            board.setItems([[type as String: data]], options: [.localOnly: true])
            AppGroup.userDefaults.set(board.changeCount, forKey: Self.lastChangeCountKey)
            notice = tr("Image copiée · Maintiens le champ puis touche Coller")
            noticeTask?.cancel()
            noticeTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                if !Task.isCancelled { self?.notice = nil }
            }
        } else {
            actions.paste(item.pasteText(clean: state.settings.clipboardClean))
        }
    }

    var canJoin: Bool {
        !selection.isEmpty && !items.contains { $0.kind == .image && selection.contains($0.id) }
    }

    func pasteSelection(using actions: KeyboardActionHandler, all: Bool) {
        guard isAvailable, let first = selection.first else { return }
        if all {
            guard canJoin else { return }
            let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
            let parts = selection.compactMap { byID[$0]?.pasteText(clean: state.settings.clipboardClean) }
            actions.paste(parts.joined(separator: "\n"))
            endSelection()
        } else if let item = items.first(where: { $0.id == first }) {
            paste(item, using: actions)
            selection.removeFirst()
            if selection.isEmpty { selecting = false }
        }
    }
}
