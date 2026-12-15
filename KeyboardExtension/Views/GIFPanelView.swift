import SwiftUI
import UIKit
import ImageIO
import SharedKit

/// Panneau GIF : grille horizontale (2 rangées), toucher = copier puis retour au clavier.
struct GIFPanelView: View {
    let state: KeyboardState
    let gif: GIFController
    let actions: KeyboardActionHandler
    let feedback: KeyFeedback
    let theme: KeyboardTheme
    let size: CGSize

    private static let bottomBarHeight: CGFloat = 40

    var body: some View {
        VStack(spacing: 0) {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            bottomBar
        }
        .foregroundStyle(theme.foreground)
    }

    @ViewBuilder
    private var content: some View {
        if !state.hasFullAccess {
            message("lock.fill", tr("Les GIF nécessitent l'Accès complet.\nRéglages › Général › Clavier › Claviers › Swyp."))
        } else if !gif.hasKey {
            message("key", tr("Ajoutez votre clé KLIPY (gratuite) dans l'app Swyp › GIF."))
        } else if case .failed(let error) = gif.status, gif.items.isEmpty {
            VStack(spacing: 10) {
                message("exclamationmark.triangle", error)
                Button("Réessayer") { gif.retry() }
                    .font(.system(size: 15, weight: .medium))
            }
        } else if gif.items.isEmpty, gif.status == .loaded {
            message("magnifyingglass", tr("Aucun GIF pour « \(gif.query) »."))
        } else if gif.items.isEmpty {
            ProgressView().tint(theme.foreground)
        } else {
            grid
        }
    }

    private var grid: some View {
        let gridHeight = size.height - Self.bottomBarHeight
        let rowHeight = (gridHeight - 6) / 2
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHGrid(rows: [GridItem(.fixed(rowHeight), spacing: 6), GridItem(.fixed(rowHeight))], spacing: 6) {
                ForEach(gif.items) { item in
                    cell(item, height: rowHeight)
                        .onAppear { gif.loadMoreIfNeeded(after: item) }
                }
            }
            .padding(.horizontal, 6)
        }
    }

    private func cell(_ item: GIFItem, height: CGFloat) -> some View {
        Button {
            feedback.selectionChanged()
            gif.copy(item)
        } label: {
            AnimatedGIF(url: item.preview)
                .frame(width: height * item.aspectRatio, height: height)
                .background(theme.key.opacity(0.6))
                .overlay {
                    if gif.copyingID == item.id {
                        ZStack {
                            Color.black.opacity(0.35)
                            ProgressView().tint(.white)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title.isEmpty ? "GIF" : item.title)
        .accessibilityHint("Copie le GIF")
    }

    private var bottomBar: some View {
        HStack(spacing: 0) {
            // Retour aux lettres : bouton « ABC » en haut à droite, comme dans ✨.
            Color.clear.frame(width: 56, height: Self.bottomBarHeight)
            Spacer()
            Text(gif.query.isEmpty ? tr("Tendances") : tr("« \(gif.query) »"))
                .font(.system(size: 13))
                .foregroundStyle(theme.secondaryText)
                .lineLimit(1)
            Spacer()
            Text("KLIPY")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(theme.secondaryText)
                .frame(width: 56)
                .accessibilityLabel("Fourni par KLIPY")
        }
    }

    private func message(_ symbol: String, _ text: String) -> some View {
        PanelMessage(symbol: symbol, text: text, theme: theme)
    }
}

/// GIF animé image par image (ImageIO) : une seule image décodée en mémoire par cellule,
/// important dans un clavier dont la mémoire est très limitée.
private struct AnimatedGIF: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> AnimatedGIFView {
        AnimatedGIFView()
    }

    func updateUIView(_ view: AnimatedGIFView, context: Context) {
        view.load(url)
    }

    static func dismantleUIView(_ view: AnimatedGIFView, coordinator: ()) {
        view.stop()
    }
}

final class AnimatedGIFView: UIImageView {
    /// Aperçus déjà téléchargés (quelques Mo au plus) : revenir en arrière ne retélécharge pas.
    private static let cache: NSCache<NSURL, NSData> = {
        let cache = NSCache<NSURL, NSData>()
        cache.totalCostLimit = 12 * 1024 * 1024
        return cache
    }()

    private var url: URL?
    private var task: Task<Void, Never>?
    /// Change à chaque nouveau GIF : l'animation précédente s'arrête d'elle-même.
    private var generation = 0

    init() {
        super.init(frame: .zero)
        contentMode = .scaleAspectFill
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) non utilisé") }

    func load(_ url: URL) {
        guard url != self.url else { return }
        stop()
        self.url = url
        image = nil
        if let data = Self.cache.object(forKey: url as NSURL) {
            animate(data as Data)
            return
        }
        task = Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url), !Task.isCancelled,
                  let self, self.url == url else { return }
            Self.cache.setObject(data as NSData, forKey: url as NSURL, cost: data.count)
            self.animate(data)
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        generation += 1
        url = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Cellule sortie de l'écran : plus d'animation ; elle reprend si la cellule revient.
        if window == nil, let url {
            stop()
            self.url = nil
            pendingURL = url
        } else if window != nil, let pending = pendingURL {
            pendingURL = nil
            load(pending)
        }
    }

    private var pendingURL: URL?

    private func animate(_ data: Data) {
        generation += 1
        let current = generation
        CGAnimateImageDataWithBlock(data as CFData, nil) { [weak self] _, frame, stop in
            MainActor.assumeIsolated {
                guard let self, self.generation == current else {
                    stop.pointee = true
                    return
                }
                self.image = UIImage(cgImage: frame)
            }
        }
    }
}
