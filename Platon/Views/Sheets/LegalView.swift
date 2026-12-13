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

    /// Patch 206 (W5-16): the draft split into markdown blocks.
    /// `AttributedString(markdown:)` parses inline markup only,
    /// so `#`/`##` heading and `>` quote markers used to show
    /// raw. Block markers are stripped here and each block is
    /// styled by kind; inline markup inside a block still goes
    /// through AttributedString. No legal wording is altered —
    /// only the markdown syntax characters are removed.
    private enum LegalBlock {
        case heading(String, level: Int)
        case quote(String)
        case bullet(String)
        case paragraph(String)
    }

    private var blocks: [LegalBlock] {
        guard let text else { return [] }
        var result: [LegalBlock] = []
        var paragraph: [String] = []
        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            result.append(.paragraph(paragraph.joined(separator: " ")))
            paragraph = []
        }
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flushParagraph()
            } else if line.hasPrefix("### ") {
                flushParagraph(); result.append(.heading(String(line.dropFirst(4)), level: 3))
            } else if line.hasPrefix("## ") {
                flushParagraph(); result.append(.heading(String(line.dropFirst(3)), level: 2))
            } else if line.hasPrefix("# ") {
                flushParagraph(); result.append(.heading(String(line.dropFirst(2)), level: 1))
            } else if line.hasPrefix("> ") {
                flushParagraph(); result.append(.quote(String(line.dropFirst(2))))
            } else if line == ">" {
                flushParagraph()
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                flushParagraph(); result.append(.bullet(String(line.dropFirst(2))))
            } else {
                paragraph.append(line)
            }
        }
        flushParagraph()
        return result
    }

    private func inlineText(_ raw: String) -> AttributedString {
        (try? AttributedString(markdown: raw)) ?? AttributedString(raw)
    }

    @ViewBuilder
    private func blockView(_ block: LegalBlock) -> some View {
        switch block {
        case .heading(let raw, let level):
            Text(inlineText(raw))
                .font(.system(size: level == 1 ? PlatonType.title2 : PlatonType.title3, weight: .bold))
                .tracking(PlatonType.trackingCardTitle)
                .foregroundStyle(PlatonColor.text)
                .padding(.top, level == 1 ? 4 : PlatonLayout.gap)
                .textSelection(.enabled)
        case .quote(let raw):
            Text(inlineText(raw))
                .font(.system(size: PlatonType.body, weight: .medium))
                .foregroundStyle(PlatonColor.muted)
                .lineSpacing(5)
                .textSelection(.enabled)
        case .bullet(let raw):
            HStack(alignment: .top, spacing: PlatonLayout.gapRow) {
                Text("•").foregroundStyle(PlatonColor.muted)
                Text(inlineText(raw))
                    .font(.system(size: PlatonType.body, weight: .medium))
                    .lineSpacing(5)
                    .textSelection(.enabled)
            }
        case .paragraph(let raw):
            Text(inlineText(raw))
                .font(.system(size: PlatonType.body, weight: .medium))
                .lineSpacing(5)
                .textSelection(.enabled)
        }
    }

    var body: some View {
        ScrollView {
            // Patch 59 (L-02): badge margins 14pt above / 4pt
            // below — the VStack's 4pt spacing is the below
            // margin, and the badge's own 14pt top padding is
            // the above margin (over the 20pt page padding).
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                // Patch 206 (F228/W7-35): the shared chip, not a
                // bespoke sub-bold capsule.
                PlatonChip(text: "Draft", color: PlatonColor.accent, background: PlatonColor.linkSoft)
                    .padding(.top, 14)
                if text != nil {
                    ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                        blockView(block)
                    }
                } else {
                    PlatonEmptyState(
                        icon: "philosopher",
                        title: "Not Bundled Yet",
                        message: "This draft has not been bundled yet."
                    )
                }
            }
            .padding(PlatonLayout.margin)
            // Patch 206 (F170): pushed pages hide the tab bar,
            // so bottom padding is the page margin, not the
            // 96pt tab clearance (which double-counted).
            .padding(.bottom, PlatonLayout.margin)
        }
        // Patch 31 (UH-1/UH-9): the shared `.sheet-top` chrome
        // (Patch 73, SH-02) — the field background is painted by
        // the chrome wrapper; the Done toolbar item is removed
        // (UM-22) — this is a pushed page, so the chrome bar's
        // back circle is the exit.
        .platonSheetTopChrome(title: document.title)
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
