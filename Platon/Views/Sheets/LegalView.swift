import SwiftUI

/// Legal drafts, read from the bundled Markdown files in `Legal/`.
/// Each document is marked Draft. If a file is not bundled yet, the
/// view says so honestly instead of showing invented text.
///
/// Pushed page (PATCH24-MENU): no own NavigationStack — the caller
/// presents this inside its flow's single NavigationStack; the
/// content scrolls as a page.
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

    @State private var text: String?
    /// Patch 31 (UN-3g): the bundle file is read once, not on
    /// every appear. Files do not change at runtime, so caching
    /// after the first load is the whole refresh policy.
    @State private var didLoad = false

    /// The document rendered as formatted text (Patch 31, P-40):
    /// markdown parsed into an `AttributedString`; nil when
    /// parsing fails, in which case the plain-text fallback below
    /// renders the raw file verbatim instead of showing nothing.
    private var renderedText: AttributedString? {
        guard let text else { return nil }
        return try? AttributedString(markdown: text)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                PlatonChip(text: "Draft", color: PlatonColor.amber)
                if let rendered = renderedText {
                    Text(rendered)
                        .font(.system(size: PlatonType.body))
                        .textSelection(.enabled)
                } else if let text {
                    // Plain-text fallback: parsing failed, so the
                    // raw markdown shows verbatim rather than a
                    // blank page. The bundled drafts carry their
                    // "> DRAFT" caveat, and no legal wording is
                    // altered by this view.
                    Text(text)
                        .font(.system(size: PlatonType.body))
                        .textSelection(.enabled)
                } else {
                    PlatonEmptyState(
                        message: "This draft has not been bundled yet.",
                        systemImage: "doc.text"
                    )
                }
            }
            .padding(PlatonLayout.margin)
            // Bottom clearance for the floating tab bar: pushed
            // pages sit under it too, and a long draft must be
            // readable to its last line. Same token ExportView uses.
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
        // Patch 31 (UH-1/UH-9): the field background (the ScrollView
        // already carried margin + clearance) and the shared page
        // title; the Done toolbar item is removed (UM-22) — this is
        // a pushed page, so the back chevron is the exit.
        .background(PlatonField())
        .platonPageTitle(document.title)
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            load()
        }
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
