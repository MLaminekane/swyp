import SwiftUI
import SharedKit

/// Clé KLIPY pour les GIF : enregistrée dans le Keychain partagé, lue par le clavier.
struct GIFKeyView: View {
    @State private var draft = ""
    @State private var masked: String?
    @State private var status: String?
    @State private var isChecking = false

    private let store = GIFClient.keyStore

    var body: some View {
        Form {
            Section {
                if let masked {
                    LabeledContent("Clé enregistrée", value: masked)
                }
                SecureField("Clé API KLIPY", text: $draft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Enregistrer") { save() }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if masked != nil {
                    Button {
                        Task { await check() }
                    } label: {
                        HStack {
                            Text("Vérifier la clé")
                            if isChecking { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(isChecking)
                    Button("Supprimer la clé", role: .destructive) {
                        store.delete()
                        refresh()
                        status = nil
                    }
                }
            } header: {
                Text("Clé KLIPY")
            } footer: {
                Text("KLIPY fournit les GIF (Tenor n'est plus disponible depuis juin 2026). Clé gratuite : créez un compte sur partner.klipy.com › API Keys. En mode test : 100 requêtes par heure.")
            }

            if let status {
                Section { Text(status) }
            }

            Section {
                Link("Créer une clé sur partner.klipy.com", destination: GIFClient.keyPage)
            }
        }
        .navigationTitle("GIF")
        .onAppear { refresh() }
    }

    private func refresh() {
        masked = store.read().map { key in
            key.count > 8 ? String(key.prefix(4)) + "…" + String(key.suffix(4)) : "••••"
        }
    }

    private func save() {
        do {
            try store.save(draft.trimmingCharacters(in: .whitespacesAndNewlines))
            draft = ""
            status = tr("Clé enregistrée.")
            refresh()
        } catch {
            status = tr("Enregistrement impossible dans le Keychain.")
        }
    }

    private func check() async {
        guard let key = store.read() else { return }
        isChecking = true
        defer { isChecking = false }
        do {
            let page = try await GIFClient.page(query: nil, key: key)
            status = tr("Clé valide : \(page.items.count) GIF en tendance.")
        } catch {
            status = (error as? LocalizedError)?.errorDescription ?? tr("Vérification impossible (connexion ?).")
        }
    }
}
