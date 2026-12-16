import SwiftUI
import SharedKit

/// Clé et modèle pour chaque fournisseur. Les clés sont dans le Keychain partagé avec le clavier
/// (jamais en UserDefaults) ; le fournisseur et le modèle choisis sont dans les réglages.
@MainActor
@Observable
final class AIKeyViewModel {
    private(set) var maskedKeys: [AIProvider: String] = [:]
    var draft = ""
    private(set) var models: [AIProvider: [String]] = [:]
    private(set) var status: [AIProvider: String] = [:]
    private(set) var isChecking = false

    init() { refresh() }

    func refresh() {
        for provider in AIProvider.allCases {
            maskedKeys[provider] = APIKeyStore(provider: provider).read().map(APIKeyStore.masked)
        }
    }

    func save(for provider: AIProvider) async {
        let key = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        do {
            try APIKeyStore(provider: provider).save(key)
            draft = ""
            refresh()
            await check(provider)
        } catch {
            status[provider] = tr("❌ Enregistrement impossible dans le Keychain (\(String(describing: error))).")
        }
    }

    func delete(for provider: AIProvider) {
        APIKeyStore(provider: provider).delete()
        models[provider] = nil
        status[provider] = nil
        refresh()
    }

    /// Vérifie la clé en lisant la liste des modèles (aucun texte envoyé).
    func check(_ provider: AIProvider) async {
        guard let key = APIKeyStore(provider: provider).read() else { return }
        isChecking = true
        defer { isChecking = false }
        do {
            let list = try await AIClient.models(provider: provider, apiKey: key)
            models[provider] = list
            status[provider] = list.isEmpty ? tr("✅ Clé valide.") : tr("✅ Clé valide · \(list.count) modèles.")
        } catch let error as AIError {
            status[provider] = "❌ " + (error.errorDescription ?? tr("Erreur."))
        } catch {
            status[provider] = tr("❌ Pas de connexion : \(error.localizedDescription)")
        }
    }
}

struct AIKeyView: View {
    @Binding var settings: KeyboardSettings
    @State private var model = AIKeyViewModel()
    @State private var confirmsDelete = false
    @State private var imageKey = ""
    @State private var imageKeyError = false
    @State private var deleteImageKey = false
    @State private var savedImageKey: String?

    private func refreshImageKey() {
        imageKey = ""
        imageKeyError = false
        savedImageKey = settings.imageProvider.store.read().map(APIKeyStore.masked)
        model.refresh()
    }

    private var imageSection: some View {
        let engine = settings.imageProvider
        return Section {
            Picker("Fournisseur d’images", selection: $settings.imageProvider) {
                ForEach(ImageProvider.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            if let savedImageKey {
                LabeledContent("Clé \(engine.rawValue)", value: savedImageKey)
                Button("Supprimer la clé", role: .destructive) { deleteImageKey = true }
                    .confirmationDialog("Supprimer la clé \(engine.rawValue) ?", isPresented: $deleteImageKey, titleVisibility: .visible) {
                        Button("Supprimer", role: .destructive) {
                            engine.store.delete()
                            refreshImageKey()
                        }
                    }
            } else {
                SecureField("Clé API \(engine.rawValue)", text: $imageKey)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Enregistrer la clé") {
                    do {
                        try engine.store.save(imageKey.trimmingCharacters(in: .whitespacesAndNewlines))
                        refreshImageKey()
                    } catch { imageKeyError = true }
                }
                .disabled(imageKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if imageKeyError { Text("Enregistrement impossible dans le trousseau.").foregroundStyle(.red) }
            }
        } header: {
            Text("Images")
        } footer: {
            Text((engine == .openAI ? tr("La clé OpenAI est commune au texte et aux images. ") : tr("Utilise une clé Google AI Studio. ")) + tr("Le fournisseur reçoit la description et, pour une retouche, l’image. Chaque génération peut être facturée."))
        }
        .onAppear { refreshImageKey() }
        .onChange(of: settings.imageProvider) { refreshImageKey() }
        .onChange(of: model.maskedKeys[.openai]) {
            if settings.imageProvider == .openAI { savedImageKey = model.maskedKeys[.openai] }
        }
    }

    @State private var provider: AIProvider = .claude

    private var modelBinding: Binding<String> {
        Binding(
            get: { settings.aiModel(for: provider) },
            set: { settings.aiModels[provider.rawValue] = $0 }
        )
    }

    /// Apple Intelligence : pas de clé, gratuit. Private Cloud Compute n'apparaît qu'avec son entitlement.
    private var appleSection: some View {
        Section {
            LabeledContent("Modèle", value: AppleModel.onDevice.displayName)
            ForEach(AppleModel.usable, id: \.rawValue) { apple in
                if let reason = AppleIntelligenceClient.unavailabilityReason(apple) {
                    Label("\(apple.displayName) : \(reason)", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
        } header: {
            Text("Apple Intelligence · gratuit, sans clé")
        } footer: {
            Text("Répondre, résumer, améliorer, traduire et travailler sur du code se font sur cet iPhone. Active Apple Intelligence dans les réglages iOS.")
        }
    }

    private var externalSettings: some View {
        Form {
            Picker("Service", selection: $provider) {
                ForEach(AIProvider.allCases.filter { $0.requiresKey }) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented)
            if provider.requiresKey {
                Section {
                    if let masked = model.maskedKeys[provider] {
                        LabeledContent("Clé", value: masked)
                        Button {
                            Task { await model.check(provider) }
                        } label: {
                            HStack {
                                Text("Vérifier la clé")
                                if model.isChecking { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(model.isChecking)
                        Button("Supprimer la clé", role: .destructive) { confirmsDelete = true }
                    } else {
                        SecureField(provider.keyPlaceholder, text: $model.draft)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("Enregistrer") { Task { await model.save(for: provider) } }
                            .disabled(model.draft.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if let status = model.status[provider] {
                        Text(status).font(.footnote)
                    }
                } header: {
                    Text("Clé API \(provider.displayName)")
                } footer: {
                    Text("À créer sur \(provider.keyPage). C'est un compte API, facturé à l'usage, distinct de l'abonnement ChatGPT ou Claude.")
                }

                Section {
                    if let list = model.models[provider], !list.isEmpty {
                        Picker("Modèle", selection: modelBinding) {
                            // Le modèle choisi reste visible même s'il n'est plus dans la liste.
                            ForEach(list.contains(modelBinding.wrappedValue) ? list : [modelBinding.wrappedValue] + list,
                                    id: \.self) { Text($0).tag($0) }
                        }
                        .pickerStyle(.navigationLink)
                    } else {
                        TextField("Identifiant du modèle", text: modelBinding)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.body.monospaced())
                    }
                    if settings.aiModels[provider.rawValue] != nil {
                        Button("Revenir au modèle par défaut (\(provider.defaultModel))") {
                            settings.aiModels[provider.rawValue] = nil
                        }
                        .font(.footnote)
                    }
                } header: {
                    Text("Modèle")
                } footer: {
                    Text("« Vérifier la clé » charge la liste des modèles disponibles avec votre compte.")
                }
            }
        }
        .navigationTitle("Services externes")
        .onChange(of: provider) { model.draft = "" }
        .task(id: provider) {
            if provider.requiresKey, model.maskedKeys[provider] != nil, model.models[provider] == nil { await model.check(provider) }
        }
        .confirmationDialog("Supprimer la clé \(provider.displayName) ?", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("Supprimer", role: .destructive) { model.delete(for: provider) }
        }
    }

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    SavedActionsView(actions: $settings.savedActions)
                } label: {
                    Label("Mes actions", systemImage: "star.fill")
                    Spacer()
                    Text(settings.savedActions.count, format: .number).foregroundStyle(.secondary)
                }
            } footer: {
                Text("Crée tes propres boutons pour le menu ✨ du clavier.")
            }
            if settings.aiProvider == .apple { appleSection }
            if !model.maskedKeys.isEmpty {
                Section {
                    Picker("Texte et code", selection: $settings.aiProvider) {
                        Text("Apple Intelligence").tag(AIProvider.apple)
                        ForEach(AIProvider.allCases.filter { model.maskedKeys[$0] != nil && $0.requiresKey }) {
                            Text($0.displayName).tag($0)
                        }
                    }
                } footer: {
                    Text("Un service externe reçoit le texte et peut facturer la demande. La traduction en direct reste sur l’iPhone.")
                }
            }
            Section {
                TextField("Ex. Tutoie-moi et écris en français canadien", text: Binding(
                    get: { settings.aiInstructions[settings.aiProvider.rawValue] ?? "" },
                    set: { value in
                        settings.aiInstructions[settings.aiProvider.rawValue] = value.isEmpty ? nil : String(value.prefix(500))
                    }
                ), axis: .vertical)
                .lineLimit(2...5)
                .id(settings.aiProvider)
            } header: {
                Text("Consignes pour \(settings.aiProvider.displayName)")
            } footer: {
                Text("Facultatif · 500 caractères. Ces préférences accompagnent les demandes à ce fournisseur. Évite les informations privées.")
            }

            Section("Facultatif") {
                NavigationLink("Services externes") { externalSettings }
                NavigationLink("Images") { Form { imageSection }.navigationTitle("Images") }
            }


            Section("Outils et mémoire") {
                Label("Dans ✨ › Outils, sélectionne du code ou décris ton problème pour générer, déboguer, expliquer, refactoriser ou tester du code.", systemImage: "chevron.left.forwardslash.chevron.right")
                Label("Texte et Outils ont chacun leur fil. Demander démarre un nouveau fil. Continuer reprend celui de l’onglet actif. Maintiens Continuer pour l’effacer. Fermer le clavier efface les deux fils.", systemImage: "bubble.left.and.bubble.right")
                Label("Dans ✨ › Outils › Créer une image, saisis une description et touche Générer. Siri peut aussi ouvrir le studio dans Swyp.", systemImage: "photo.badge.plus")
            }
            .font(.footnote)

            Section("Dans le clavier") {
                Label("Dans ✨ › Texte, choisis Répondre, Améliorer ou Résumer. Pour un message reçu, copie-le puis touche le compteur de texte et Coller.", systemImage: "sparkles")
                Label("Traduction en direct utilise Apple Intelligence sur cet iPhone. Tape ton brouillon, choisis la langue, puis valide avant de l’insérer. Les traductions ponctuelles se trouvent dans Style et langues.", systemImage: "globe")
                Label("Agit sur la sélection, sinon sur le texte autour du curseur. Aperçu d'abord, puis « Remplacer » ou « Ajouter ». « Annuler la modification » ou ⌫ juste après remet l'original.", systemImage: "hand.tap")
            }
            .font(.footnote)
        }
        .navigationTitle("Actions IA")
        .onChange(of: model.maskedKeys) {
            if settings.aiProvider.requiresKey && model.maskedKeys[settings.aiProvider] == nil {
                settings.aiProvider = .apple
            }
        }
    }
}

private struct SavedActionsView: View {
    @Binding var actions: [SavedAIAction]
    @State private var draft: Draft?

    private struct Draft: Identifiable {
        let id: UUID
        var title: String
        var instruction: String
        init(_ item: SavedAIAction? = nil) {
            id = item?.id ?? UUID()
            title = item?.title ?? ""
            instruction = item?.instruction ?? ""
        }
    }

    var body: some View {
        List {
            Section {
                Button { draft = Draft() } label: {
                    Label("Créer une action", systemImage: "plus.circle.fill")
                }
                ForEach(actions) { item in
                    Button { draft = Draft(item) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title).foregroundStyle(.primary)
                            Text(item.instruction).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                }
                .onMove { actions.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { actions.remove(atOffsets: $0) }
            } footer: {
                Text("Dans ✨ › Mes actions, touche un bouton pour lancer sa consigne sur la sélection, le texte collé ou le passage autour du curseur. Dans un champ vide, seule la consigne est utilisée. Les actions sont incluses dans la sauvegarde Swyp.")
            }
        }
        .navigationTitle("Mes actions")
        .toolbar { if !actions.isEmpty { EditButton() } }
        .sheet(item: $draft) { item in
            NavigationStack {
                SavedActionEditor(actions: $actions, id: item.id, title: item.title, instruction: item.instruction)
            }
        }
    }
}

private struct SavedActionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var actions: [SavedAIAction]
    let id: UUID
    @State var title: String
    @State var instruction: String

    var body: some View {
        let item = SavedAIAction(id: id, title: title, instruction: instruction)
        let duplicate = actions.contains { $0.id != id && $0.title.localizedCaseInsensitiveCompare(item?.title ?? "") == .orderedSame }
        Form {
            Section {
                TextField("Ex. Note de réunion", text: $title)
            } header: {
                Text("Nom du bouton")
            } footer: {
                if duplicate { Text("Ce nom est déjà utilisé.").foregroundStyle(.red) }
                Text("\(title.count) / 28")
            }
            Section {
                TextField("Ex. Extrais les décisions et les tâches en gardant les noms et les dates.", text: $instruction, axis: .vertical)
                    .lineLimit(5...12)
            } header: {
                Text("Consigne")
            } footer: {
                Text("\(instruction.count) / 1 000")
            }
            Section("Exemples à adapter") {
                example(tr("En trois points"), tr("Résume le passage en trois points courts dans sa langue d’origine."))
                example(tr("Réponse polie"), tr("Rédige une réponse chaleureuse et professionnelle sans inventer de faits."))
                example(tr("Liste de tâches"), tr("Transforme ce texte en liste de tâches avec une case à cocher par ligne."))
            }
        }
        .navigationTitle(actions.contains { $0.id == id } ? tr("Modifier l’action") : tr("Nouvelle action"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Enregistrer") {
                    guard let item, !duplicate else { return }
                    if let index = actions.firstIndex(where: { $0.id == id }) { actions[index] = item }
                    else { actions.append(item) }
                    dismiss()
                }
                .disabled(item == nil || duplicate)
            }
        }
    }

    private func example(_ name: String, _ prompt: String) -> some View {
        Button(name) { title = name; instruction = prompt }
    }
}
