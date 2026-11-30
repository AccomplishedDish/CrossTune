// SPDX-License-Identifier: GPL-3.0-or-later
// CrossTune, portage iOS d'InterTune. Copyright (C) 2026 accomplished.

import Shared
import SwiftUI

/// « À propos » : version, licence GPL-3.0, lien vers le dépôt et crédits.
struct AboutView: View {
    @Environment(\.dismiss) private var dismiss
    #if DEBUG
    /// Le réglage Debug « Forcer le client web » (étape 10, voir StreamLog.swift).
    @State private var forceWebClient = StreamLog.forceWebClient
    #endif

    /// Les projets dont vient CrossTune (résumé de CREDITS.md).
    private let credits: [(name: String, role: String, license: String)] = [
        ("InterTune", "Le projet dont CrossTune est un fork", "GPL-3.0"),
        ("OuterTune", "Le projet sur lequel InterTune est construit", "GPL-3.0"),
        ("InnerTune", "Le client com.zionhuang.innertube d'origine", "GPL-3.0"),
        ("InnerTubeX (Metrolist)", "Client InnerTube multiplateforme", "GPL-3.0"),
        ("yt-dlp/ejs", "Solveur de défis JavaScript", "Unlicense"),
        ("QuickJS", "Moteur JavaScript", "MIT"),
        ("quickjs-kt", "QuickJS pour Kotlin Multiplatform", "Apache-2.0"),
        ("SKIE (Touchlab)", "Pont Kotlin vers Swift", "Apache-2.0"),
        ("Ktor, kotlinx.coroutines (JetBrains)", "Réseau et coroutines", "Apache-2.0"),
    ]

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Version", value: version)
                    // ping() : la fonction Kotlin de l'étape 4, toujours utile pour vérifier le pont.
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Code Kotlin").font(.subheadline)
                        Text(ping()).font(.footnote).foregroundStyle(.secondary)
                    }
                }

                #if DEBUG
                Section {
                    Toggle("Forcer le client web", isOn: $forceWebClient)
                        .onChange(of: forceWebClient) { _, on in StreamLog.forceWebClient = on }
                } header: {
                    Text("Debug")
                } footer: {
                    Text("Lit chaque titre par le client web de YouTube Music (plan B : PoToken et déchiffrement), comme si VISIONOS était refusé. Les adresses déjà obtenues sont oubliées.")
                }
                #endif

                Section {
                    Text("CrossTune est un logiciel libre : vous pouvez le redistribuer et le modifier selon les termes de la licence publique générale GNU (GPL), version 3. Il est fourni sans aucune garantie.")
                        .font(.footnote)
                    NavigationLink("Texte complet de la GPL-3.0") { LicenseView() }
                    Link(destination: URL(string: "https://github.com/AccomplishedDish/CrossTune")!) {
                        Label("Code source sur GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                } header: {
                    Text("Licence")
                }

                Section {
                    ForEach(credits, id: \.name) { credit in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(credit.name)
                                Spacer()
                                Text(credit.license).font(.caption).foregroundStyle(.secondary)
                            }
                            Text(credit.role).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Crédits")
                } footer: {
                    Text("CrossTune n'est pas InterTune et n'est affilié ni à YouTube, ni à Google, ni à Apple.")
                }
            }
            .navigationTitle("À propos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
        }
    }
}

/// Le texte complet de la licence : le fichier LICENSE du dépôt, copié dans l'app (project.yml).
struct LicenseView: View {
    private let text: String = {
        guard let url = Bundle.main.url(forResource: "LICENSE", withExtension: nil),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return "Licence introuvable. Voir https://www.gnu.org/licenses/gpl-3.0.html" }
        return text
    }()

    var body: some View {
        ScrollView {
            Text(text)
                .font(.system(.caption, design: .monospaced))
                .padding()
                .textSelection(.enabled)
        }
        .navigationTitle("GPL-3.0")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    AboutView()
}
