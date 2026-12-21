import Foundation

// MARK: - Weight logic
//
// Rolling medians, weekly medians (the Weight Change table), and the
// Weight Confidence score. Foundation only: no SwiftUI, no SwiftData,
// no persistence, no user data.
//
// Shared contract type defined in this file: WeekStart, plus Band (the
// confidence band returned by weightConfidence).
//
// Calendar: a Gregorian calendar is used for all day math. Dates are
// normalised with startOfDay and moved with date(byAdding: .day), so
// no raw time-interval division is used anywhere in this file.
//
// ASSUMPTION (flagged): the confidence point tables below are an
// assumption. The prototype only published the endpoints (score, band,
// segments, coverage, longest gap, recency); the internal tables for
// gapPoints, recencyPoints, and fluctuationPoints, and the edge rules
// for degenerate inputs, were not recoverable from the spec files and
// are defined and documented here.

public enum WeekStart: String, Codable {
    case sunday
    case monday
}

/// Confidence band for the Weight Confidence score.
public enum Band: String, Codable, Equatable {
    case high
    case medium
    case low
}

private let weightCalendar = Calendar(identifier: .gregorian)

private func weightDaysBetween(_ from: Date, _ to: Date) -> Int {
    let start = weightCalendar.startOfDay(for: from)
    let end = weightCalendar.startOfDay(for: to)
    return weightCalendar.dateComponents([.day], from: start, to: end).day ?? 0
}

/// Median of a set of values, or nil when empty. Even counts take the
/// mean of the two middle sorted values; a single value is itself.
/// Shared by the rolling trend and the weekly values so the rule
/// lives in exactly one place.
private func medianOfValues(_ values: [Double]) -> Double? {
    guard !values.isEmpty else { return nil }
    let sorted = values.sorted()
    let middle = sorted.count / 2
    if sorted.count % 2 == 1 {
        return sorted[middle]
    }
    return (sorted[middle - 1] + sorted[middle]) / 2
}

/// Median of the logged readings whose day falls in the last `days`
/// calendar days ending on `endDate` (inclusive of both ends), or nil
/// when there are no readings in the window. Readings after `endDate`
/// are excluded.
///
/// Patch 343: readings are averaged within each day first, then
/// the median is taken over daily values — the same rule as the
/// check-in windows, so the TDEE weight and the check-in trend
/// can never disagree because one day was weighed three times.
public func rollingMedian(
    weighIns: [(date: Date, weightLbs: Double)],
    endDate: Date,
    days: Int = 7
) -> Double? {
    guard days >= 1 else { return nil }
    let endStart = weightCalendar.startOfDay(for: endDate)
    guard let windowStart = weightCalendar.date(byAdding: .day, value: -(days - 1), to: endStart) else { return nil }
    // Patch 399: range-compare on the raw date first, so
    // only in-window readings (≤ `days`) pay a Calendar
    // `startOfDay` — history-length scans per render paid
    // one per weigh-in ever logged. Same window: a reading
    // is in iff its day start is in [windowStart, endStart],
    // i.e. its date is in [windowStart, endStart + 1 day).
    guard let windowEnd = weightCalendar.date(byAdding: .day, value: 1, to: endStart) else { return nil }
    var readingsByDay: [Date: [Double]] = [:]
    for weighIn in weighIns where weighIn.weightLbs.isFinite
        && weighIn.date >= windowStart && weighIn.date < windowEnd {
        let day = weightCalendar.startOfDay(for: weighIn.date)
        readingsByDay[day, default: []].append(weighIn.weightLbs)
    }
    return medianOfValues(readingsByDay.values.map { $0.reduce(0, +) / Double($0.count) })
}

/// The current weight for DISPLAY (Patch 359, user Dec 20, 2026:
/// "Current weight should pull from the rolling average. We can't
/// update it, but it should update from there."): the rolling
/// 7-day trend ending today. When no weigh-in falls in that
/// window, the window re-anchors on the most recent past
/// weigh-in instead of blanking the row — the last logged week's
/// trend stays the current weight until a new weigh-in moves it.
/// Future-dated readings never count. Nil only when no past
/// weigh-in exists at all. Display only: TDEE/macro math keeps
/// using `tdeeWeight`, whose today-anchored 3-day gate a stale
/// trend must never satisfy.
public func currentTrendWeight(
    weighIns: [(date: Date, weightLbs: Double)],
    endDate: Date,
    days: Int = 7
) -> Double? {
    if let trend = rollingMedian(weighIns: weighIns, endDate: endDate, days: days) {
        return trend
    }
    let endStart = weightCalendar.startOfDay(for: endDate)
    // Patch 399: latest past day from the max raw date —
    // one Calendar call instead of one per reading.
    guard let windowEnd = weightCalendar.date(byAdding: .day, value: 1, to: endStart) else { return nil }
    let latestPastDay = weighIns
        .filter { $0.weightLbs.isFinite && $0.date < windowEnd }
        .map(\.date)
        .max()
        .map { weightCalendar.startOfDay(for: $0) }
    guard let latestPastDay else { return nil }
    return rollingMedian(weighIns: weighIns, endDate: latestPastDay, days: days)
}

/// The weight the TDEE and macro math may use: the rolling median,
/// but only once at least `minimumDays` distinct days in the last
/// `days` calendar days carry a reading. With fewer days of data the
/// result is nil, and callers show the "log a few days" message
/// instead of computing from a single reading or from the weight
/// entered once at profile setup (Dec 6, 2026 decision: weight is
/// asked only at initial setup; afterwards the rolling median is
/// the source, and TDEE is calculated from a few days of logged
/// weigh-ins).
///
/// `minimumDays` defaults to 3: the standing reading of "a few
/// days". Change the default here — one place — to change the rule
/// everywhere.
public func tdeeWeight(
    weighIns: [(date: Date, weightLbs: Double)],
    endDate: Date,
    days: Int = 7,
    minimumDays: Int = 3
) -> Double? {
    guard days >= 1, minimumDays >= 1 else { return nil }
    let endStart = weightCalendar.startOfDay(for: endDate)
    guard let windowStart = weightCalendar.date(byAdding: .day, value: -(days - 1), to: endStart) else { return nil }
    // Patch 399: same range-compare as `rollingMedian`.
    // Non-finite readings still count toward distinct days
    // here (pre-existing quirk, preserved deliberately).
    guard let windowEnd = weightCalendar.date(byAdding: .day, value: 1, to: endStart) else { return nil }
    var distinctDays: Set<Date> = []
    for weighIn in weighIns where weighIn.date >= windowStart && weighIn.date < windowEnd {
        distinctDays.insert(weightCalendar.startOfDay(for: weighIn.date))
    }
    guard distinctDays.count >= minimumDays else { return nil }
    return rollingMedian(weighIns: weighIns, endDate: endDate, days: days)
}

private func weightWeekStart(for date: Date, weekStart: WeekStart) -> Date {
    let start = weightCalendar.startOfDay(for: date)
    let weekday = weightCalendar.component(.weekday, from: start) // 1 = Sunday ... 7 = Saturday
    let firstWeekday = weekStart == .sunday ? 1 : 2
    let daysBack = (weekday - firstWeekday + 7) % 7
    return weightCalendar.date(byAdding: .day, value: -daysBack, to: start) ?? start
}

/// One weekly median with its evidence: how many distinct days
/// carried weigh-ins (`loggedDays`) and the mean day of those
/// weigh-ins (`centreDate`, start-of-day based). The centre is
/// what a partial current week must be compared by (Patch 206,
/// F155): two medians whose centres are 5 days apart are not a
/// 7-day rate.
public typealias WeeklyMedian = (
    weekStart: Date,
    weekLabel: String,
    medianLbs: Double,
    changeVsPrior: Double?,
    loggedDays: Int,
    centreDate: Date
)

/// Weekly medians for the Weight Change table, oldest week first.
///
/// Weigh-ins are grouped by the week containing their day, per
/// `weekStart`. Only weeks with at least one weigh-in appear. Within a
/// week, days WITH weigh-ins only contribute: multiple readings on one
/// day are averaged first (one value per day), then the median of the
/// daily values is taken. `changeVsPrior` is the current week's median
/// minus the previous listed week's median, and is nil for the earliest
/// week. `weekLabel` is "MMM d" (for example "Nov 2") of the week
/// start, formatted with an en_US_POSIX locale for stable English
/// month abbreviations.
///
/// WARNING: because weeks with no weigh-ins are omitted, the
/// `changeVsPrior` of a listed week can span a gap week. Callers
/// comparing two weeks as consecutive must check adjacency with
/// the dated variant (`datedWeeklyMedians`) and
/// `areAdjacentWeeks` first — see the check-in sheet.
public func weeklyMedians(
    weighIns: [(date: Date, weightLbs: Double)],
    weekStart: WeekStart
) -> [(weekLabel: String, medianLbs: Double, changeVsPrior: Double?)] {
    weeklyMediansDated(weighIns: weighIns, weekStart: weekStart)
        .map { (weekLabel: $0.weekLabel, medianLbs: $0.medianLbs, changeVsPrior: $0.changeVsPrior) }
}

/// The same weekly medians as `weeklyMedians`, carrying each
/// week's start date so callers can tell whether two listed weeks
/// are actually adjacent (7 days apart) or separated by a week
/// with no weigh-ins. Oldest week first; only weeks with weigh-ins
/// appear; `changeVsPrior` is nil for the earliest week.
public func datedWeeklyMedians(
    weighIns: [(date: Date, weightLbs: Double)],
    weekStart: WeekStart
) -> [WeeklyMedian] {
    weeklyMediansDated(weighIns: weighIns, weekStart: weekStart)
}

private func weeklyMediansDated(
    weighIns: [(date: Date, weightLbs: Double)],
    weekStart: WeekStart
) -> [WeeklyMedian] {
    // Patch 206 (F156): future-dated rows (legacy/import) never
    // enter a weekly median — a week that has not happened yet
    // cannot be the check-in's "latest week" or a table row.
    let todayStart = weightCalendar.startOfDay(for: Date())
    // One value per day: average multiple readings on the same day.
    var readingsByDay: [Date: [Double]] = [:]
    for weighIn in weighIns {
        let day = weightCalendar.startOfDay(for: weighIn.date)
        guard day <= todayStart else { continue }
        readingsByDay[day, default: []].append(weighIn.weightLbs)
    }
    var dailyValues: [Date: Double] = [:]
    for (day, readings) in readingsByDay {
        dailyValues[day] = readings.reduce(0, +) / Double(readings.count)
    }

    // Group daily values by week start, keeping the days so the
    // week's centre (mean logged day) can be reported.
    var valuesByWeek: [Date: [(day: Date, value: Double)]] = [:]
    for (day, value) in dailyValues {
        let start = weightWeekStart(for: day, weekStart: weekStart)
        valuesByWeek[start, default: []].append((day: day, value: value))
    }

    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = weightCalendar.timeZone
    formatter.dateFormat = "MMM d"

    var result: [WeeklyMedian] = []
    var priorMedian: Double?
    for start in valuesByWeek.keys.sorted() {
        let entries = valuesByWeek[start] ?? []
        guard let median = medianOfValues(entries.map(\.value)) else { continue }
        let change: Double?
        if let priorMedian = priorMedian {
            change = median - priorMedian
        } else {
            change = nil
        }
        // Centre = mean of the logged days (day offsets from the
        // week start, averaged, back to a date). A full week
        // logged daily centres mid-week; Mon–Wed centres Tuesday.
        let meanOffset = entries.reduce(0.0) {
            $0 + Double(weightDaysBetween(start, $1.day))
        } / Double(max(entries.count, 1))
        let centre = start.addingTimeInterval(meanOffset * 86_400)
        result.append((
            weekStart: start,
            weekLabel: formatter.string(from: start),
            medianLbs: median,
            changeVsPrior: change,
            loggedDays: entries.count,
            centreDate: centre
        ))
        priorMedian = median
    }
    return result
}

/// Weight Confidence: how much the recent weigh-in record can be trusted.
///
/// score = coverage * 40 + gapPoints + recencyPoints + fluctuationPoints
/// (maximum 100). Bands: score >= 75 High, 45-74 Medium, below 45 Low.
/// segments = round(score / 100 * 7), clamped to 0...7.
/// coverage = days with weigh-ins / windowDays, over the trailing
/// `windowDays` calendar days ending on `endDate` (inclusive).
///
/// Point tables (ASSUMPTION, see the file-header note):
/// - gapPoints, from longestGapDays, the longest calendar-day gap
///   between consecutive distinct weigh-in days inside the window:
///   gap <= 1 -> 20; gap == 2 -> 15; gap 3-4 -> 10; gap 5-6 -> 5;
///   gap >= 7 -> 0. When fewer than two distinct days fall inside the
///   window there is no interior gap; longestGapDays is then -1
///   (Patch 206, W4-20: a sentinel the card labels honestly instead
///   of printing the window length as a measured gap; gapPoints
///   stays 0).
/// - recencyPoints, from recencyDays, the calendar days from the most
///   recent weigh-in on or before `endDate` to `endDate` (any history,
///   not only the window; -1 when there is no such weigh-in — the
///   same honest-absence sentinel as longestGapDays):
///   0 -> 20; 1 -> 15; 2-3 -> 10; 4-6 -> 5; >= 7 -> 0.
/// - fluctuationPoints, from the MAD (median absolute deviation) of
///   daily weights against their trailing 7-day rolling trend. Each
///   daily weight (one value per day, multiple readings averaged) is
///   compared with the mean of the daily values in the trailing 7
///   calendar days ending on that day (available days only); MAD is the
///   median of those absolute deviations. MAD <= 0.4 -> 20;
///   <= 0.8 -> 15; <= 1.2 -> 10; <= 1.6 -> 5; above 1.6 -> 0. With
///   fewer than 2 daily values there is no meaningful fluctuation, so
///   fluctuationPoints is 0.
/// A degenerate window (windowDays < 1) returns a zero score.
public func weightConfidence(
    weighIns: [(date: Date, weightLbs: Double)],
    endDate: Date,
    windowDays: Int = 30
) -> (score: Double, band: Band, segments: Int, coverage: Double, longestGapDays: Int, recencyDays: Int) {
    guard windowDays >= 1 else {
        return (score: 0, band: .low, segments: 0, coverage: 0, longestGapDays: 0, recencyDays: 0)
    }
    let endStart = weightCalendar.startOfDay(for: endDate)
    let windowStart = weightCalendar.date(byAdding: .day, value: -(windowDays - 1), to: endStart) ?? endStart

    // Distinct days with weigh-ins inside the window, and daily values.
    var readingsByDay: [Date: [Double]] = [:]
    for weighIn in weighIns {
        let day = weightCalendar.startOfDay(for: weighIn.date)
        if day >= windowStart, day <= endStart {
            readingsByDay[day, default: []].append(weighIn.weightLbs)
        }
    }
    let windowDaysSorted = readingsByDay.keys.sorted()
    let coverage = Double(windowDaysSorted.count) / Double(windowDays)

    // Longest interior gap between consecutive weigh-in days in the window.
    let longestGapDays: Int
    if windowDaysSorted.count < 2 {
        longestGapDays = -1
    } else {
        var longest = 0
        for index in 1..<windowDaysSorted.count {
            let gap = weightDaysBetween(windowDaysSorted[index - 1], windowDaysSorted[index])
            longest = max(longest, gap)
        }
        longestGapDays = longest
    }
    let gapPoints: Int
    switch longestGapDays {
    case 0...1:
        gapPoints = 20
    case 2:
        gapPoints = 15
    case 3...4:
        gapPoints = 10
    case 5...6:
        gapPoints = 5
    default:
        gapPoints = 0
    }

    // Recency: days from the latest weigh-in on or before endDate.
    let latestDay = weighIns
        .map { weightCalendar.startOfDay(for: $0.date) }
        .filter { $0 <= endStart }
        .max()
    let recencyDays: Int
    if let latestDay = latestDay {
        recencyDays = weightDaysBetween(latestDay, endStart)
    } else {
        recencyDays = -1
    }
    let recencyPoints: Int
    switch recencyDays {
    case 0:
        recencyPoints = 20
    case 1:
        recencyPoints = 15
    case 2...3:
        recencyPoints = 10
    case 4...6:
        recencyPoints = 5
    default:
        recencyPoints = 0
    }

    // Fluctuation: MAD of daily weights vs trailing 7-day trend.
    var dailyValues: [(day: Date, weight: Double)] = []
    for day in windowDaysSorted {
        let readings = readingsByDay[day] ?? []
        guard !readings.isEmpty else { continue }
        dailyValues.append((day: day, weight: readings.reduce(0, +) / Double(readings.count)))
    }
    let fluctuationPoints: Int
    if dailyValues.count < 2 {
        fluctuationPoints = 0
    } else {
        var deviations: [Double] = []
        for entry in dailyValues {
            var trendValues: [Double] = []
            for other in dailyValues {
                let back = weightDaysBetween(other.day, entry.day)
                if back >= 0, back <= 6 {
                    trendValues.append(other.weight)
                }
            }
            guard !trendValues.isEmpty else { continue }
            let trend = trendValues.reduce(0, +) / Double(trendValues.count)
            deviations.append(abs(entry.weight - trend))
        }
        let mad: Double
        if deviations.isEmpty {
            mad = 0
        } else {
            let sorted = deviations.sorted()
            let middle = sorted.count / 2
            if sorted.count % 2 == 1 {
                mad = sorted[middle]
            } else {
                mad = (sorted[middle - 1] + sorted[middle]) / 2
            }
        }
        switch mad {
        case ...0.4:
            fluctuationPoints = 20
        case ...0.8:
            fluctuationPoints = 15
        case ...1.2:
            fluctuationPoints = 10
        case ...1.6:
            fluctuationPoints = 5
        default:
            fluctuationPoints = 0
        }
    }

    let score = coverage * 40 + Double(gapPoints + recencyPoints + fluctuationPoints)
    let band: Band
    if score >= 75 {
        band = .high
    } else if score >= 45 {
        band = .medium
    } else {
        band = .low
    }
    let segments = min(7, max(0, Int((score / 100 * 7).rounded())))
    return (
        score: score,
        band: band,
        segments: segments,
        coverage: coverage,
        longestGapDays: longestGapDays,
        recencyDays: recencyDays
    )
}

/// Trend series (Patch 107, F35/F36; Patch 206, W4-28): a
/// centred moving average over TIME, not reading count — each
/// point averages the readings within ±3 calendar days of it
/// (±7 when the series holds more than 60 points, matching the
/// old 5/9-reading windows for daily logging). A month-long gap
/// is no longer smoothed across as if the readings either side
/// were adjacent. Display smoothing only: the median trend the
/// math uses is `rollingMedian` (user decision, Patch 169) and
/// is untouched. One point in gives that point back; empty in
/// gives empty out.
public func trendSeries(points: [(date: Date, weightLbs: Double)]) -> [Double] {
    guard !points.isEmpty else { return [] }
    let halfWindowDays = points.count > 60 ? 7 : 3
    // Patch 264: same window rule, O(n log n) instead of O(n²)
    // with a Calendar call per pair. Each point gets a day
    // ordinal once; points are visited in day order with a
    // sliding window (running sum/count), and results map back
    // to input order, so unsorted input reads identically.
    // The window is the same ±halfWindowDays calendar days,
    // inclusive; only floating-point summation order differs.
    let ordinals = points.map {
        weightCalendar.ordinality(of: .day, in: .era, for: weightCalendar.startOfDay(for: $0.date)) ?? 0
    }
    let order = points.indices.sorted { ordinals[$0] < ordinals[$1] }
    var result = [Double](repeating: 0, count: points.count)
    var windowTotal = 0.0
    var windowCount = 0
    var low = 0
    var high = 0
    for position in order.indices {
        let index = order[position]
        let day = ordinals[index]
        while high < order.count, ordinals[order[high]] <= day + halfWindowDays {
            windowTotal += points[order[high]].weightLbs
            windowCount += 1
            high += 1
        }
        while ordinals[order[low]] < day - halfWindowDays {
            windowTotal -= points[order[low]].weightLbs
            windowCount -= 1
            low += 1
        }
        result[index] = windowCount > 0
            ? windowTotal / Double(windowCount)
            : points[index].weightLbs
    }
    return result
}

/// Sparkline sampling (Patch 107, F35; cap enforced Patch 206,
/// W4-28): at most `maxPoints` points, first and last always
/// included. The stride is ceil((n-1)/(maxPoints-1)) so the
/// sampled count plus the forced last point can never exceed
/// the cap (the old floor(n/12) stride returned up to 14).
public func sparklineSample(_ values: [Double], maxPoints: Int = 12) -> [Double] {
    guard maxPoints >= 1, !values.isEmpty else { return [] }
    guard values.count > maxPoints else { return values }
    guard maxPoints > 1 else { return [values[values.count - 1]] }
    let step = max(1, Int(ceil(Double(values.count - 1) / Double(maxPoints - 1))))
    var sampled = stride(from: 0, to: values.count, by: step).map { values[$0] }
    if sampled.last != values.last {
        // Stride landed short of the end: the last point replaces
        // nothing — the ceil stride guarantees room for it.
        sampled.append(values.last!)
    }
    return Array(sampled.prefix(maxPoints))
}

/// One weekly bucket for long-range weight charts (Patch 262,
/// charts review rec 3): the week's median (daily-averaged first,
/// exactly the `datedWeeklyMedians` rule), plotted at the week's
/// centre date so a partial current week sits where its readings
/// actually are. `loggedDays` is the evidence count the callout
/// names. Weeks with no weigh-ins are omitted, never zero-filled.
public typealias WeeklyWeightBucket = (
    weekStart: Date,
    centreDate: Date,
    medianLbs: Double,
    loggedDays: Int
)

public func weeklyWeightBuckets(
    weighIns: [(date: Date, weightLbs: Double)],
    weekStart: WeekStart
) -> [WeeklyWeightBucket] {
    datedWeeklyMedians(weighIns: weighIns, weekStart: weekStart)
        .map { (weekStart: $0.weekStart, centreDate: $0.centreDate, medianLbs: $0.medianLbs, loggedDays: $0.loggedDays) }
}
