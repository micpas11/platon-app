import SwiftUI

/// Legal documents, read from the bundled Markdown files in
/// `Legal/`. If a file is not bundled yet, the view says so
/// honestly instead of showing invented text.
///
/// Patch 302: Apple-clean presentation instead of a text wall —
/// a summary card with the three points that matter most, then
/// one card per document section. The Markdown files remain the
/// legal source of truth; this view only groups and styles them.
///
/// Pushed page: no own NavigationStack — the caller presents
/// this inside its flow's single NavigationStack.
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

        var systemImage: String {
            switch self {
            case .privacy: return "lock.shield.fill"
            case .terms: return "doc.text.fill"
            case .health: return "heart.text.square.fill"
            }
        }

        var summary: String {
            switch self {
            case .privacy:
                return "Your data stays on your device. No account, no Platón server, no ads or tracking."
            case .terms:
                return "The plain rules for using Platón, including estimates, third-party services, and liability."
            case .health:
                return "Platón is a tracking tool, not medical advice. Your judgment and your clinician come first."
            }
        }

        var keyPoints: [String] {
            switch self {
            case .privacy:
                return [
                    "Logs, photos, and settings stay on this device",
                    "Food lookup sends only the search text or barcode",
                    "Peloton sync is optional — nothing syncs until you sign in and tap Sync",
                ]
            case .terms:
                return [
                    "No Platón account is required",
                    "Targets and food data are estimates — check them",
                    "Open Food Facts and Peloton have their own terms",
                ]
            case .health:
                return [
                    "Not a medical device or medical advice",
                    "Talk to a qualified professional when in doubt",
                    "Stop and get help if something feels wrong",
                ]
            }
        }
    }

    let document: Document

    @State private var text: String?
    /// The bundle file is read once, not on every appear. Files
    /// do not change at runtime, so caching after the first
    /// load is the whole refresh policy.
    @State private var didLoad = false

    /// The document split into Markdown blocks.
    /// `AttributedString(markdown:)` parses inline markup only,
    /// so heading and quote markers are stripped here and each
    /// block is styled by kind; inline markup inside a block
    /// still goes through AttributedString. No legal wording
    /// is altered — only Markdown syntax characters are removed.
    private enum LegalBlock {
        case heading(String, level: Int)
        case quote(String)
        case bullet(String)
        case paragraph(String)
    }

    private struct LegalSection: Identifiable {
        let id: Int
        let title: String
        let blocks: [LegalBlock]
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

    /// Level-2 headings become section cards. The document
    /// title and effective-date line are already carried by
    /// the summary card, so they are not repeated as a card.
    private var sections: [LegalSection] {
        var result: [LegalSection] = []
        var currentTitle: String?
        var currentBlocks: [LegalBlock] = []

        func flushSection() {
            guard let currentTitle else { return }
            result.append(LegalSection(
                id: result.count,
                title: currentTitle,
                blocks: currentBlocks
            ))
        }

        for block in blocks {
            switch block {
            case .heading(_, let level) where level == 1:
                continue
            case .paragraph(let raw) where raw.hasPrefix("Effective "):
                continue
            case .heading(let raw, let level) where level == 2:
                flushSection()
                currentTitle = raw
                currentBlocks = []
            default:
                if currentTitle == nil {
                    currentTitle = document.title
                }
                currentBlocks.append(block)
            }
        }
        flushSection()
        return result
    }

    private func inlineText(_ raw: String) -> AttributedString {
        (try? AttributedString(markdown: raw)) ?? AttributedString(raw)
    }

    private var summaryCard: some View {
        PlatonCard {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                HStack(alignment: .center, spacing: PlatonLayout.gap) {
                    ZStack {
                        RoundedRectangle(
                            cornerRadius: PlatonLayout.radiusS,
                            style: .continuous
                        )
                        .fill(PlatonColor.linkSoft)
                        .frame(
                            width: PlatonLayout.tileLarge,
                            height: PlatonLayout.tileLarge
                        )
                        Image(systemName: document.systemImage)
                            .platonFont(PlatonLayout.tileLargeGlyph, maxScale: 1.3)
                            .foregroundStyle(PlatonColor.accent)
                    }
                    VStack(alignment: .leading, spacing: PlatonLayout.space2) {
                        Text(document.title)
                            .platonFont(PlatonType.title3, weight: .bold)
                            .tracking(PlatonType.trackingCardTitle)
                            .foregroundStyle(PlatonColor.text)
                        Text("Effective December 18, 2026")
                            .platonFont(PlatonType.sub, weight: .medium)
                            .foregroundStyle(PlatonColor.muted)
                    }
                    Spacer(minLength: 0)
                }

                Text(document.summary)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .foregroundStyle(PlatonColor.text)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: PlatonLayout.gapRow) {
                    ForEach(document.keyPoints, id: \.self) { point in
                        HStack(alignment: .top, spacing: PlatonLayout.gapRow) {
                            Image(systemName: "checkmark.circle.fill")
                                .platonFont(PlatonType.body)
                                .foregroundStyle(PlatonColor.volt)
                            Text(point)
                                .platonFont(PlatonType.body, weight: .medium)
                                .foregroundStyle(PlatonColor.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func blockView(_ block: LegalBlock) -> some View {
        switch block {
        case .heading(let raw, _):
            Text(inlineText(raw))
                .platonFont(PlatonType.body, weight: .bold)
                .tracking(PlatonType.trackingSection)
                .foregroundStyle(PlatonColor.text)
                .padding(.top, PlatonLayout.gapRow)
                .textSelection(.enabled)
        case .quote(let raw):
            Text(inlineText(raw))
                .platonFont(PlatonType.body, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
                .lineSpacing(5)
                .textSelection(.enabled)
        case .bullet(let raw):
            HStack(alignment: .top, spacing: PlatonLayout.gapRow) {
                Circle()
                    .fill(PlatonColor.accent)
                    .frame(width: 5, height: 5)
                    .padding(.top, PlatonLayout.space7)
                Text(inlineText(raw))
                    .platonFont(PlatonType.body, weight: .medium)
                    .foregroundStyle(PlatonColor.text)
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        case .paragraph(let raw):
            Text(inlineText(raw))
                .platonFont(PlatonType.body, weight: .medium)
                .foregroundStyle(PlatonColor.text)
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    private func sectionCard(_ section: LegalSection) -> some View {
        PlatonCard {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                Text(inlineText(section.title))
                    .platonFont(PlatonType.title3, weight: .bold)
                    .tracking(PlatonType.trackingCardTitle)
                    .foregroundStyle(PlatonColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                Rectangle()
                    .fill(PlatonColor.glassLine)
                    .frame(height: 1)

                ForEach(Array(section.blocks.enumerated()), id: \.offset) { _, block in
                    blockView(block)
                }
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                if text != nil {
                    summaryCard
                    ForEach(sections) { section in
                        sectionCard(section)
                    }
                } else {
                    PlatonEmptyState(
                        icon: "philosopher",
                        title: "Not bundled yet",
                        message: "This document has not been bundled yet."
                    )
                }
            }
            .padding(PlatonLayout.margin)
            // Patch 678: shared 118pt clearance (Patch 673
            // sweep). The tab pill persists on pushed pages
            // (Patch 570); margin-only left the last card
            // behind it.
            .padding(.bottom, PlatonLayout.bottomClearance)
        }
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
