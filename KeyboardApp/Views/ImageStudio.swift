import SwiftUI
import SharedKit
import ImagePlayground
import AppIntents

@MainActor @Observable
final class ImageStudioRoute {
    static let shared = ImageStudioRoute()
    var presented = false
}

struct OpenImageStudio: AppIntent {
    static let title: LocalizedStringResource = "Créer une image"
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        ImageStudioRoute.shared.presented = true
        return .result()
    }
}

struct SwypShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenImageStudio(), phrases: [
            "Créer une image avec \(.applicationName)",
            "Crée une image avec \(.applicationName)",
            "Create an image with \(.applicationName)",
            "Crear una imagen con \(.applicationName)",
            "Crea una imagen con \(.applicationName)"
        ], shortTitle: "Créer une image", systemImageName: "photo.badge.plus")
    }
}

@available(iOS 18.1, *)
struct ImageStudio: View {
    @Environment(\.supportsImagePlayground) private var supported
    @Environment(\.dismiss) private var dismiss
    @State private var prompt = ""
    @State private var showing = false
    @State private var result: UIImage?
    @State private var copied = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Ex. Un phare en aquarelle au coucher du soleil", text: $prompt, axis: .vertical)
                        .lineLimit(3...8)
                    PasteButton(payloadType: String.self) { values in
                        if let text = values.first { prompt = text }
                    }
                    Button {
                        failed = false
                        showing = true
                    } label: {
                        Label("Ouvrir Image Playground", systemImage: "photo.badge.plus")
                    }
                    .disabled(!supported)
                } header: { Text("Description") } footer: {
                    Text(supported ? tr("Valide la création dans Image Playground. Tu pourras ensuite copier l’image pour la coller dans ton app.") : tr("Image Playground est indisponible. Vérifie la compatibilité de cet appareil et l’activation d’Apple Intelligence."))
                }
                if failed { Text("Impossible de lire l’image. Réessaie.").foregroundStyle(.red) }
                if let result {
                    Section {
                        Image(uiImage: result).resizable().scaledToFit()
                        Button(copied ? tr("Image copiée") : tr("Copier l’image")) {
                            UIPasteboard.general.image = result
                            copied = true
                        }
                        ShareLink(item: Image(uiImage: result), preview: SharePreview("Swyp", image: Image(uiImage: result)))
                    }
                }
                Section {
                    Button("Effacer la description", role: .destructive) {
                        prompt = ""
                    }
                } footer: {
                    Text("Avec Siri, dis « Crée une image avec Swyp ».")
                }
            }
            .navigationTitle("Créer une image")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Fermer") { dismiss() } }
            .imagePlaygroundSheet(isPresented: $showing, concepts: prompt.isEmpty ? [] : [.text(prompt)]) { url in
                guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else {
                    failed = true
                    return
                }
                result = image
                copied = false
            }
        }
    }
}

struct DirectImageStudio: View {
    @Environment(\.dismiss) private var dismiss
    @State var studio: PictureStudio
    @State private var appleSheet = false

    var body: some View {
        NavigationStack {
            Form {
                if !studio.configured {
                    Section {
                        Label("Ajoute ta clé \(studio.provider.rawValue) dans Swyp › Actions IA › Images.", systemImage: "key")
                    }
                } else if studio.running {
                    Section {
                        ProgressView("Création en cours…")
                        Button("Arrêter") { studio.cancel() }
                    }
                } else if let result = studio.fullImage, !studio.editing {
                    Section {
                        Image(uiImage: result).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 12))
                        Button(studio.copied ? tr("Image copiée") : tr("Copier l’image")) { studio.copy() }
                        ShareLink(item: Image(uiImage: result), preview: SharePreview("Swyp", image: Image(uiImage: result)))
                        Button("Modifier") { studio.edit() }
                        Button("Régénérer") { studio.regenerate() }
                        Button("Nouvelle image") { studio.back() }
                    } footer: { Text("Chaque génération peut être facturée.") }
                } else {
                    Section {
                        if let preview = studio.preview {
                            Image(uiImage: preview).resizable().scaledToFit().frame(maxHeight: 150)
                        }
                        TextField(studio.editing ? tr("Décris la modification") : tr("Un phare au coucher du soleil"), text: $studio.prompt, axis: .vertical)
                            .lineLimit(3...8)
                        Picker("Style", selection: $studio.style) {
                            ForEach(PictureStyle.allCases, id: \.self) { Text($0.title) }
                        }
                        Picker("Format", selection: $studio.shape) {
                            ForEach(PictureShape.allCases, id: \.self) { Text($0.title) }
                        }
                        if studio.prompt.count > 4000 { Text("4 000 caractères maximum.").foregroundStyle(.red) }
                        Button(studio.editing ? tr("Appliquer la modification") : tr("Générer")) { studio.submit() }
                            .disabled(!studio.ready)
                        if studio.editing { Button("Annuler") { studio.back() } }
                    } header: { Text(studio.provider.rawValue) } footer: {
                        Text("La description et, pour une retouche, l’image seront envoyées à \(studio.provider.rawValue). Chaque génération peut être facturée.")
                    }
                }
                if let error = studio.error { Text(error).foregroundStyle(.red) }
                if #available(iOS 18.1, *), !studio.running && studio.preview == nil {
                    Section {
                        Button("Utiliser Image Playground") { appleSheet = true }
                    } header: { Text("Autre option sans clé") }
                    .sheet(isPresented: $appleSheet) { ImageStudio() }
                }
            }
            .navigationTitle("Créer une image")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Fermer") { dismiss() } }
            .onDisappear { studio.cancel() }
        }
    }
}
