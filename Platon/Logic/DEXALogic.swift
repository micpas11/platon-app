import Foundation
// Patch 327: PDFKit + Vision for on-device report reading.
import PDFKit
import UIKit
@preconcurrency import Vision

// MARK: - DEXA logic
//
// Countdown to a DEXA scan date, plus (Patch 327) on-device
// parsing of an uploaded DEXA report PDF. No SwiftUI, no
// SwiftData, no persistence, no user data stored here.
//
// Calendar: a Gregorian calendar is used. The difference is the
// Calendar day difference between the two startOfDay dates, never a
// raw time-interval division, so daylight-saving transitions cannot
// shift the count.

private let dexaCalendar = Calendar(identifier: .gregorian)

/// Whole calendar days from `from` to `to`. Negative when `to` is in
/// the past relative to `from`; 0 when both fall on the same day.
public func daysUntil(from: Date, to: Date) -> Int {
    let start = dexaCalendar.startOfDay(for: from)
    let end = dexaCalendar.startOfDay(for: to)
    return dexaCalendar.dateComponents([.day], from: start, to: end).day ?? 0
}

// MARK: - Patch 327: DEXA report PDF parsing (on-device)
//
// Michael, Dec 19, 2026: "for dexa, we should be able to upload
// a file like a pdf. and have the app read the data and pull the
// relevant numbers." Everything here runs on-device: PDFKit
// reads embedded text when the report carries it, and Vision
// OCR reads the rendered pages when it does not — the DexaFit
// reports Michael actually receives are image-only PDFs (no
// text layer; verified against DXAReport_09_26_2026.pdf,
// Dec 19, 2026), so OCR is the primary path, not a fallback.
// Nothing leaves the phone and the PDF itself is never stored.
//
// The parse is deliberately best-effort and label-driven: it
// only fills the existing entry form as a PREVIEW. Nothing is
// saved until Michael checks every number in that form and
// taps Save, so a misread digit is caught before it lands.
// Values are stored exactly as reported (masses converted to
// lbs only when the report itself is in kg); nothing is
// computed, and a marker the parser cannot find stays blank
// ("not entered"), never zero and never invented. Date of
// birth and facility/location are never read or stored.

/// What one DEXA report PDF yielded. `values` is keyed by the
/// `DEXAResult` property names the entry form already uses, so
/// the prefill mapping stays greppable; masses are in lbs.
struct DexaPDFParseResult: Identifiable {
    let id = UUID()
    var date: Date?
    var weightLbs: Double?
    var values: [String: Double] = [:]
    var sourceName: String = ""

    /// How many numbers were read, weight included — the
    /// preview banner's count.
    var foundCount: Int {
        values.count + (weightLbs == nil ? 0 : 1)
    }
}

enum DexaPDFParser {

    /// Reads a picked PDF's bytes and parses the report.
    /// Embedded text first; OCR when the text layer is absent
    /// or too thin to be a report. Runs off the main actor —
    /// rendering + OCR of a multi-page report takes seconds.
    static func parse(data: Data, sourceName: String) async -> DexaPDFParseResult {
        await Task.detached(priority: .userInitiated) {
            var result = DexaPDFParseResult(sourceName: sourceName)
            guard let document = PDFDocument(data: data) else { return result }
            var text = ""
            for index in 0..<document.pageCount {
                if let pageText = document.page(at: index)?.string {
                    text += pageText + "\n"
                }
            }
            if text.trimmingCharacters(in: .whitespacesAndNewlines).count < 200 {
                text = ocrText(of: document)
            }
            result = parse(text: text)
            result.sourceName = sourceName
            return result
        }.value
    }

    /// Vision OCR over the rendered pages, capped at 12 pages
    /// (DexaFit reports run 7). Accurate recognition with
    /// language correction OFF — correction "fixes" numbers
    /// and units into words. Page order is preserved; within a
    /// page Vision's reading order is used as returned, and
    /// the label-window parsing below tolerates column
    /// interleaving.
    private static func ocrText(of document: PDFDocument) -> String {
        var pages: [String] = []
        for index in 0..<min(document.pageCount, 12) {
            guard let page = document.page(at: index) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            guard bounds.width > 0, bounds.height > 0 else { continue }
            let scale: CGFloat = 2.5
            let size = CGSize(width: bounds.width * scale,
                              height: bounds.height * scale)
            let image = UIGraphicsImageRenderer(size: size).image { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                context.cgContext.translateBy(x: 0, y: size.height)
                context.cgContext.scaleBy(x: scale, y: -scale)
                page.draw(with: .mediaBox, to: context.cgContext)
            }
            guard let cgImage = image.cgImage else { continue }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try? handler.perform([request])
            let lines = (request.results as? [VNRecognizedTextObservation] ?? [])
                .compactMap { $0.topCandidates(1).first?.string }
            pages.append(lines.joined(separator: "\n"))
        }
        return pages.joined(separator: "\n")
    }

    // MARK: Label-driven value extraction

    /// Parses report text (embedded or OCR) into preview
    /// values. Patterns are anchored on the labels DexaFit
    /// prints — verified against Michael's Sep 26, 2026
    /// report pages — with generic "Label: value" forms first
    /// so other providers' summaries also read. Every pattern
    /// takes the FIRST value after its label: DexaFit cards
    /// print the current value, then Change, then Target, so
    /// first-after-label is the scan's own number.
    static func parse(text: String) -> DexaPDFParseResult {
        var result = DexaPDFParseResult()
        // OCR sometimes splits the unit ("149.2 Ibs") or drops
        // the space; normalise the common misreads once.
        let t = text
            .replacingOccurrences(of: "Ibs", with: "lbs")
            .replacingOccurrences(of: "1bs", with: "lbs")

        result.date = scanDate(in: t)

        // Core. The scan-history summary prints colon forms
        // ("Total Mass: 149.2 lbs"), latest scan first.
        result.weightLbs = mass(in: t, label: "total mass")
            ?? mass(in: t, label: "total weight")
            ?? mass(in: t, label: "weight")
        if let bodyFat = percent(in: t, label: "body fat") {
            result.values["bodyFatPct"] = bodyFat
        }
        if let lean = mass(in: t, label: "lean mass") {
            result.values["leanMassLbs"] = lean
        }
        if let visceral = mass(in: t, label: "visceral fat") {
            result.values["visceralFatLbs"] = visceral
        }
        // Fat mass: the history table's first data row carries
        // the exact figure (16.2); the Body Fat - Total card
        // rounds it (16 lbs). Prefer the table row when its
        // total matches the parsed weight, else the card.
        if let fat = historyTableFatMass(in: t, weightLbs: result.weightLbs)
            ?? regionalCard(in: t, label: "body fat - total", isLean: false).mass {
            result.values["fatMassLbs"] = fat
        }

        // Regional cards: "Body Fat - Arms 9% 1.90 lbs … 0.9 lbs
        // 0.9 lbs" (left, then right) and the Lean Mass twins.
        for region in ["arms", "trunk", "legs"] {
            let fatCard = regionalCard(in: t, label: "body fat - \(region)", isLean: false)
            if let value = fatCard.percent { result.values["\(region)FatPct"] = value }
            if let value = fatCard.mass { result.values["\(region)FatLbs"] = value }
            if let value = fatCard.left { result.values["\(region)FatLeftLbs"] = value }
            if let value = fatCard.right { result.values["\(region)FatRightLbs"] = value }
            let leanCard = regionalCard(in: t, label: "lean mass - \(region)",
                                        isLean: true, fatMassHint: fatCard.mass)
            if let value = leanCard.percent { result.values["\(region)LeanPct"] = value }
            if let value = leanCard.mass { result.values["\(region)LeanLbs"] = value }
            if let value = leanCard.left { result.values["\(region)LeanLeftLbs"] = value }
            if let value = leanCard.right { result.values["\(region)LeanRightLbs"] = value }
        }

        // Indices: the first kg/m² figure after each heading is
        // the current value (Change/Target follow it).
        // Range-checked: OCR can interleave the two index
        // cards, and ALMI (~4–12) vs FFMI (~12–30) ranges do
        // not overlap in practice.
        if let almi = indexValue(in: t, heading: "appendicular lean mass index",
                                 range: 3...12) {
            result.values["almi"] = almi
        }
        if let ffmi = indexValue(in: t, heading: "fat-free mass index",
                                 range: 12...32) {
            result.values["ffmi"] = ffmi
        }

        // Android/Gynoid: ratio is the standalone decimal after
        // the heading; the two percents under it are android
        // then gynoid.
        if let anchor = t.range(of: "android/gynoid", options: .caseInsensitive) {
            let window = String(t[anchor.lowerBound...].prefix(300))
            if let ratio = firstNumber(in: window,
                                       pattern: #"(?<![\d.\-])(\d+\.\d+)(?!\s*%)(?![\d\-])"#),
               ratio > 0, ratio < 3 {
                result.values["agRatio"] = ratio
            }
            let percents = allNumbers(in: window, pattern: #"(\d+(?:\.\d+)?)\s*%"#)
                .filter { $0 < 40 }
            if percents.count >= 2 {
                result.values["androidFatPct"] = percents[0]
                result.values["gynoidFatPct"] = percents[1]
            }
        }

        // Bone: BMC is the first mass after its heading; the
        // BMD table rows are "Region 1.424 70%" after the
        // BONE MINERAL DENSITY heading (region names repeat
        // earlier in the report, so the anchor matters).
        if let bmc = massAfterHeading(in: t, heading: "bone mineral content") {
            result.values["boneMineralLbs"] = bmc
        }
        if let tScore = score(in: t, label: "t-score") {
            result.values["tScore"] = tScore
        }
        if let zScore = score(in: t, label: "z-score") {
            result.values["zScore"] = zScore
        }
        if let anchor = t.range(of: "bone mineral density", options: .caseInsensitive) {
            let table = String(t[anchor.lowerBound...].prefix(1200))
            let rows: [(label: String, key: String)] = [
                ("total body", "totalBMD"), ("trunk", "trunkBMD"),
                ("head", "headBMD"), ("arms", "armsBMD"),
                ("legs", "legsBMD"), ("ribs", "ribsBMD"),
                ("spine", "spineBMD"), ("pelvis", "pelvisBMD"),
            ]
            for row in rows {
                let pattern = #"(?i)\b"# + row.label
                    + #"\b[^\d]{0,24}?(\d+\.\d+)\s+(\d+(?:\.\d+)?)\s*%"#
                if let groups = firstMatchGroups(pattern, in: table),
                   let bmd = number(groups[1]), let pct = number(groups[2]) {
                    result.values[row.key] = bmd
                    result.values[row.key + "Percentile"] = pct
                }
            }
        }

        return result
    }

    /// Scan date: "Updated on Sep 26, 2026" first, then the
    /// history summary's first "Date: 09/26/2026" (latest scan
    /// listed first), then the most recent plausible date that
    /// is not labelled as a birth date. Future dates and
    /// anything before 2000 are rejected.
    private static func scanDate(in text: String) -> Date? {
        let now = Date()
        func plausible(_ date: Date?) -> Date? {
            guard let date else { return nil }
            let year = dexaCalendar.component(.year, from: date)
            return (year >= 2000 && date <= now) ? date : nil
        }
        if let groups = firstMatchGroups(
            #"(?i)updated on\s+([A-Za-z]{3,9}\s+\d{1,2},?\s+\d{4})"#, in: text),
           let raw = groups[1] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "MMM d, yyyy"
            if let date = plausible(formatter.date(from: raw)) { return date }
            formatter.dateFormat = "MMMM d, yyyy"
            if let date = plausible(formatter.date(from: raw)) { return date }
        }
        if let groups = firstMatchGroups(
            #"(?i)\bdate:\s*(\d{1,2})/(\d{1,2})/(\d{4})"#, in: text),
           let month = groups[1].flatMap({ Int($0) }),
           let day = groups[2].flatMap({ Int($0) }),
           let year = groups[3].flatMap({ Int($0) }) {
            return plausible(dexaCalendar.date(
                from: DateComponents(year: year, month: month, day: day)))
        }
        // Last resort: the newest MM/DD/YYYY that is not on a
        // birth-date line.
        var newest: Date?
        for line in text.components(separatedBy: .newlines) {
            let lower = line.lowercased()
            if lower.contains("birth") || lower.contains("dob") { continue }
            for groups in allMatchGroups(#"(\d{1,2})/(\d{1,2})/(\d{4})"#, in: line) {
                guard let month = groups[1].flatMap({ Int($0) }),
                      let day = groups[2].flatMap({ Int($0) }),
                      let year = groups[3].flatMap({ Int($0) }),
                      let date = plausible(dexaCalendar.date(
                        from: DateComponents(year: year, month: month, day: day)))
                else { continue }
                if newest == nil || date > newest! { newest = date }
            }
        }
        return newest
    }

    /// First mass after a label, colon form preferred
    /// ("Lean Mass: 125.5 lbs"), then label-adjacent on the
    /// score-factor cards ("Lean Mass … 125.5 lbs Change …").
    /// The window is short so a neighbouring card's value is
    /// never borrowed. kg reports convert to lbs.
    private static func mass(in text: String, label: String) -> Double? {
        let escaped = NSRegularExpression.escapedPattern(for: label)
        let patterns = [
            #"(?i)\b"# + escaped + #"\s*:\s*(\d+(?:\.\d+)?)\s*(lbs?|kg)\b"#,
            #"(?i)\b"# + escaped + #"\b[^\d\-]{0,40}?(\d+(?:\.\d+)?)\s*(lbs?|kg)\b"#,
        ]
        for pattern in patterns {
            if let groups = firstMatchGroups(pattern, in: text),
               let value = number(groups[1]) {
                return groups[2]?.lowercased() == "kg" ? kgToLbs(value) : value
            }
        }
        return nil
    }

    /// First percent after a label ("Body Fat: 10.8 %", then
    /// the card form). The card's scale ticks (5% 10% 15%…)
    /// sit between the heading and the value on the score
    /// page, so the colon form is tried first and the window
    /// fallback requires the percent to follow within a short
    /// span with no other percent in between.
    private static func percent(in text: String, label: String) -> Double? {
        let escaped = NSRegularExpression.escapedPattern(for: label)
        if let groups = firstMatchGroups(
            #"(?i)\b"# + escaped + #"\s*:\s*(\d+(?:\.\d+)?)\s*%"#, in: text) {
            return number(groups[1])
        }
        // "Body Fat - Total" card: percent then mass.
        return regionalCard(in: text, label: "\(label) - total", isLean: false).percent
    }

    /// One regional card's figures: percent, total mass, and
    /// the left/right split. Only unit-tagged numbers count,
    /// so trend-chart axes and peer-average prose inside the
    /// window are skipped. OCR can interleave the fat and
    /// lean columns (they sit side by side), so the picks are
    /// sanity-filtered: a lean percent is at least 50 and a
    /// fat percent at most 60; a lean total exceeds the same
    /// region's fat total; left and right are each smaller
    /// than the total and sum to roughly it. Anything that
    /// fails its check stays blank for the preview instead of
    /// landing as a wrong number.
    private static func regionalCard(
        in text: String, label: String, isLean: Bool,
        fatMassHint: Double? = nil
    ) -> (percent: Double?, mass: Double?, left: Double?, right: Double?) {
        guard let anchor = text.range(of: label, options: .caseInsensitive)
        else { return (nil, nil, nil, nil) }
        let window = String(text[anchor.upperBound...].prefix(320))
        let percents = allNumbers(in: window, pattern: #"(\d+(?:\.\d+)?)\s*%"#)
        let percent = percents.first { isLean ? $0 >= 50 : $0 <= 60 }
        var masses: [Double] = []
        for groups in allMatchGroups(#"(\d+(?:\.\d+)?)\s*(lbs?|kg)\b"#, in: window) {
            guard let value = number(groups[1]) else { continue }
            masses.append(groups[2]?.lowercased() == "kg" ? kgToLbs(value) : value)
        }
        // Total: for lean, the first mass bigger than the
        // region's fat total (the fat card's figures can
        // interleave ahead of it); otherwise the first mass.
        var total: Double?
        var rest: [Double] = []
        for (index, mass) in masses.enumerated() {
            if isLean, let fatMassHint, mass <= fatMassHint { continue }
            total = mass
            rest = Array(masses.dropFirst(index + 1))
            break
        }
        guard let total else { return (percent, nil, nil, nil) }
        // Left/right: the first pair that plausibly splits
        // the total.
        var left: Double?
        var right: Double?
        outer: for i in rest.indices {
            for j in rest.indices where j > i {
                let a = rest[i]
                let b = rest[j]
                if a < total, b < total,
                   abs(a + b - total) <= max(0.35, total * 0.12) {
                    left = a
                    right = b
                    break outer
                }
            }
        }
        return (percent, total, left, right)
    }

    /// Fat mass from the scan-history table's first data row:
    /// "09/26/2026 149.2 -11.3 -11.3 16.2 -17.1 -17.1 125.5
    /// 5.9 5.9" — total, two changes, fat, two changes, lean,
    /// two changes. Accepted only when the row's total matches
    /// the parsed weight, so a misread row is never trusted.
    private static func historyTableFatMass(
        in text: String, weightLbs: Double?
    ) -> Double? {
        guard let weightLbs,
              let anchor = text.range(of: "scan history", options: .caseInsensitive)
        else { return nil }
        let window = String(text[anchor.upperBound...].prefix(600))
        guard let groups = firstMatchGroups(
            #"(\d{1,2}/\d{1,2}/\d{4})\s+(\d+(?:\.\d+)?)\s+-?\d+(?:\.\d+)?\s+-?\d+(?:\.\d+)?\s+(\d+(?:\.\d+)?)"#,
            in: window),
              let total = number(groups[2]),
              abs(total - weightLbs) < 0.05
        else { return nil }
        return number(groups[3])
    }

    /// First kg/m² figure after an index heading that falls
    /// in the index's plausible range.
    private static func indexValue(
        in text: String, heading: String, range: ClosedRange<Double>
    ) -> Double? {
        guard let anchor = text.range(of: heading, options: .caseInsensitive)
        else { return nil }
        let window = String(text[anchor.upperBound...].prefix(400))
        return allNumbers(in: window, pattern: #"(\d+(?:\.\d+)?)\s*kg\s*/\s*m"#)
            .first { range.contains($0) }
    }

    /// First mass after a heading (BMC card).
    private static func massAfterHeading(in text: String, heading: String) -> Double? {
        guard let anchor = text.range(of: heading, options: .caseInsensitive)
        else { return nil }
        let window = String(text[anchor.upperBound...].prefix(300))
        guard let groups = firstMatchGroups(
            #"(\d+(?:\.\d+)?)\s*(lbs?|kg)\b"#, in: window),
              let value = number(groups[1]) else { return nil }
        return groups[2]?.lowercased() == "kg" ? kgToLbs(value) : value
    }

    /// T/Z score: colon form first, then the first signed
    /// decimal after the label (scale ticks are integers or
    /// .5 steps without two decimals; the score prints two).
    private static func score(in text: String, label: String) -> Double? {
        let escaped = NSRegularExpression.escapedPattern(for: label)
        if let groups = firstMatchGroups(
            #"(?i)\b"# + escaped + #"\s*:\s*(-?\d+(?:\.\d+)?)"#, in: text) {
            return number(groups[1])
        }
        guard let anchor = text.range(of: label, options: .caseInsensitive)
        else { return nil }
        let window = String(text[anchor.upperBound...].prefix(200))
        return firstNumber(in: window, pattern: #"(-?\d+\.\d{2})\b"#)
    }

    // MARK: Regex plumbing

    private static func number(_ raw: String?) -> Double? {
        guard let raw else { return nil }
        let value = Double(raw.replacingOccurrences(of: ",", with: ""))
        return (value?.isFinite == true) ? value : nil
    }

    private static func firstNumber(in text: String, pattern: String) -> Double? {
        guard let groups = firstMatchGroups(pattern, in: text) else { return nil }
        return number(groups[1])
    }

    private static func allNumbers(in text: String, pattern: String) -> [Double] {
        allMatchGroups(pattern, in: text).compactMap { number($0[1]) }
    }

    /// Capture groups of the first match; index 0 is the whole
    /// match, nil where a group did not participate.
    private static func firstMatchGroups(
        _ pattern: String, in text: String
    ) -> [String?]? {
        allMatchGroups(pattern, in: text).first
    }

    private static func allMatchGroups(
        _ pattern: String, in text: String
    ) -> [[String?]] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return []
        }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).map { match in
            (0..<match.numberOfRanges).map { index in
                let groupRange = match.range(at: index)
                guard groupRange.location != NSNotFound,
                      let swiftRange = Range(groupRange, in: text)
                else { return nil }
                return String(text[swiftRange])
            }
        }
    }
}
