import SwiftUI
import SharedKit

/// Bibliothèque de snippets : liste, recherche, ajout, modification, suppression par balayage.
struct SnippetsView: View {
    /// Réglage « Expansion automatique », affiché en tête quand l'écran est ouvert depuis l'accueil.
    var expansion: Binding<Bool>? = nil
    @State private var model = SnippetsViewModel()
    /// Snippet ouvert dans l'éditeur (nouveau ou existant).
    @State private var editing: EditorItem?

    private struct EditorItem: Identifiable {
        let snippet: Snippet
        let isNew: Bool
        var id: String { snippet.id }
    }

    var body: some View {
        List {
            if let expansion {
                Section {
                    Toggle("Expansion automatique", isOn: expansion)
                } footer: {
                    Text("Tapez un raccourci comme « ;adr » : il est remplacé par le snippet ; un retour arrière juste après le remet.")
                }
            }
            if model.snippets.isEmpty {
                emptyState
            } else {
                Section {
                    ForEach(model.filtered) { snippet in
                        Button {
                            editing = EditorItem(snippet: snippet, isNew: false)
                        } label: {
                            SnippetListRow(snippet: snippet)
                        }
                        .foregroundStyle(.primary)
                    }
                    .onDelete { offsets in
                        let targets = offsets.map { model.filtered[$0] }
                        targets.forEach(model.delete)
                    }
                } footer: {
                    Text("Variables : {date}, {heure}, {presse-papiers}, {curseur}. Dans le clavier : tapez le raccourci, ou ouvrez Outils › Snippets. Retour arrière juste après une expansion pour retrouver le raccourci.")
                }
            }
        }
        .navigationTitle("Snippets")
        .searchable(text: $model.query, prompt: "Rechercher")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    editing = EditorItem(snippet: Snippet(title: "", shortcut: ";", content: ""), isNew: true)
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Nouveau snippet")
            }
        }
        .sheet(item: $editing) { item in
            SnippetEditorView(snippet: item.snippet, isNew: item.isNew, existing: model.snippets,
                              onSave: { model.save($0) }) {
                model.delete(item.snippet)
            }
        }
        .onAppear { model.refresh() }
    }

    private var emptyState: some View {
        Section {
            VStack(spacing: 12) {
                Image(systemName: "text.quote").font(.largeTitle).foregroundStyle(.secondary)
                Text("Aucun snippet").font(.headline)
                Text("Un snippet est un texte que vous réutilisez souvent (adresse, signature, réponse type). Tapez son raccourci, par exemple « ;adr », et Swyp le remplace par le texte.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Ajouter des exemples") { model.addExamples() }
                    .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
    }
}

private struct SnippetListRow: View {
    let snippet: Snippet

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(snippet.displayTitle).font(.body.weight(.semibold)).lineLimit(1)
                Spacer()
                if !snippet.shortcut.isEmpty {
                    Text(snippet.shortcut)
                        .font(.caption.monospaced())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color(.tertiarySystemFill)))
                }
            }
            Text(snippet.content)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.vertical, 2)
    }
}

/// Création ou modification d'un snippet : titre, raccourci (vérifié en direct), contenu,
/// boutons pour ajouter les variables et aperçu du résultat.
struct SnippetEditorView: View {
    let isNew: Bool
    let existing: [Snippet]
    let onSave: @MainActor (Snippet) -> String?
    let onDelete: @MainActor () -> Void

    @State private var draft: Snippet
    @State private var saveError: String?
    @State private var confirmsDelete = false
    @Environment(\.dismiss) private var dismiss

    init(snippet: Snippet, isNew: Bool, existing: [Snippet],
         onSave: @escaping @MainActor (Snippet) -> String?, onDelete: @escaping @MainActor () -> Void) {
        self.isNew = isNew
        self.existing = existing
        self.onSave = onSave
        self.onDelete = onDelete
        _draft = State(initialValue: snippet)
    }

    private var trimmedShortcut: String { draft.shortcut.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var shortcutError: String? {
        // « ; » seul (valeur de départ) : pas encore d'erreur affichée, mais pas d'enregistrement non plus.
        SnippetValidation.shortcutError(trimmedShortcut, id: draft.id, existing: existing)
    }

    private var canSave: Bool {
        !draft.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && shortcutError == nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Titre") {
                    TextField("Ex. Adresse", text: $draft.title)
                }

                Section {
                    TextField("Ex. ;adr", text: $draft.shortcut)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                } header: {
                    Text("Raccourci")
                } footer: {
                    if let shortcutError, trimmedShortcut != ";" {
                        Text(shortcutError).foregroundStyle(.red)
                    } else {
                        Text("Commencez par un signe (« ; », « / ») : le snippet remplace le raccourci dès sa dernière lettre. Un raccourci fait de lettres se remplace à l'espace suivant, seulement s'il forme un mot entier. Facultatif : vide, le snippet reste dans le panneau du clavier.")
                    }
                }

                Section {
                    TextEditor(text: $draft.content)
                        .frame(minHeight: 120)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(SnippetRenderer.variables, id: \.token) { variable in
                                Button(variable.token) { draft.content += variable.token }
                                    .font(.caption.monospaced())
                                    .buttonStyle(.bordered)
                                    .accessibilityHint(variable.label)
                            }
                        }
                    }
                } header: {
                    Text("Contenu")
                } footer: {
                    Text("{date} et {heure} : au moment de l'insertion. {presse-papiers} : le texte copié (iOS peut demander l'autorisation de coller). {curseur} : où placer le curseur ensuite.")
                }

                if !draft.content.isEmpty {
                    Section("Aperçu") {
                        Text(preview).font(.callout)
                    }
                }

                if !isNew {
                    Section {
                        Button("Supprimer le snippet", role: .destructive) { confirmsDelete = true }
                    }
                }
            }
            .navigationTitle(isNew ? tr("Nouveau snippet") : tr("Modifier"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        if let error = onSave(draft) {
                            saveError = error
                        } else {
                            dismiss()
                        }
                    }
                    .disabled(!canSave)
                }
            }
            .alert("Impossible d'enregistrer", isPresented: Binding(
                get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(saveError ?? "")
            }
            .confirmationDialog("Supprimer ce snippet ?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                Button("Supprimer", role: .destructive) {
                    onDelete()
                    dismiss()
                }
            }
        }
    }

    /// Rendu avec la date et l'heure actuelles ; le presse-papiers n'est pas lu (pas d'alerte de collage),
    /// le curseur est figuré par « | ».
    private var preview: String {
        let rendered = SnippetRenderer.render(draft.content, clipboard: tr("[presse-papiers]"))
        guard rendered.cursorOffsetFromEnd > 0 else { return rendered.text }
        var text = rendered.text
        text.insert("|", at: text.index(text.endIndex, offsetBy: -rendered.cursorOffsetFromEnd))
        return text
    }
}
