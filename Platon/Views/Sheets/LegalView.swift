import SwiftUI

/// Legal drafts, read from the bundled Markdown files in `Legal/`.
/// Each document is marked Draft. If a file is not bundled yet, the
/// view says so honestly instead of showing invented text.
struct LegalView: View {
    enum Document: String, CaseIterable {
        case privacy = "privacy-policy"
        case terms = "terms-of-service"
        case health = "health-disclaimer"

        var title: String {
            switch self {
            case .privacy: return "Privacy Policy"
            case .terms: return "Terms of Service"
            case .health: return "Health Disclaimer"
            }
        }
    }

    let document: Document

    @Environment(\.dismiss) private var dismiss
    @State private var text: String?

    var body: some View {
        PlatonSheet {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                        PlatonChip(text: "Draft", color: PlatonColor.amber)
                        if let text {
                            // Rendered as plain text, verbatim: no
                            // AttributedString(markdown:) rendering is
                            // used anywhere in this tree, and the API
                            // cannot be compile-verified here (no Swift
                            // toolchain; CI is the gate). Raw markdown
                            // markers may therefore show on device —
                            // device-only to confirm. The text is NOT
                            // stripped or converted: the bundled
                            // drafts carry their "> DRAFT — not
                            // reviewed by a lawyer" caveat, and no
                            // legal wording is altered by this view.
                            Text(text)
                                .font(.system(size: PlatonType.body))
                        } else {
                            PlatonEmptyState(
                                message: "This draft has not been bundled yet.",
                                systemImage: "doc.text"
                            )
                        }
                        Spacer()
                    }
                    .padding(PlatonLayout.margin)
                }
                .navigationTitle(document.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(PlatonColor.sheetBg, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
        }
        .onAppear { load() }
    }

    private func load() {
        let url = Bundle.main.url(
            forResource: document.rawValue,
            withExtension: "md",
            subdirectory: "Legal"
        ) ?? Bundle.main.url(forResource: document.rawValue, withExtension: "md")
        if let url, let contents = try? String(contentsOf: url, encoding: .utf8) {
            text = contents
        } else {
            text = nil
        }
    }
}
