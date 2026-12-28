import SwiftUI
import SwiftData
import UIKit

/// Add / edit food detail, PUSHED inside its flow's single
/// NavigationStack (PATCH24-MENU) — never a second sheet over
/// search. Every selection has a measurement-unit
/// picker. Mass conversions use the serving weight only when it is
/// set; volume units convert among themselves exactly. Volume <->
/// mass is honestly unavailable (no density data) and says so.
struct AddFoodView: View {
    var food: FoodItem
    var meal: Meal
    var date: Date
    /// When non-nil, editing this entry instead of creating one.
    var existingEntry: FoodEntry?
    /// Pick mode (Patch 93.4): when set, saving hands the portion
    /// to this callback (the saved-meal editor's picker) instead
    /// of inserting a FoodEntry — the search sheet's documented
    /// "picking happens instead of logging" contract, which the
    /// detail page previously bypassed by always logging. Nil
    /// for every direct-log caller; favorite/last-used writes
    /// are skipped in pick mode (nothing was logged).
    var onPick: ((QueuedFood) -> Void)? = nil
    /// Patch 99: when set, a fresh (non-edit, non-pick) save
    /// calls this instead of the plain pop — the search sheet
    /// passes its sheet dismiss so a single add returns to
    /// the Nutrition tab. Nil everywhere else. Patch 323:
    /// carries the meal actually logged into (`selectedMeal`,
    /// which the picker may have changed) so that section
    /// expands on return.
    var onLogged: ((Meal) -> Void)? = nil

    /// The meal this entry logs into. A local state (not the passed-in
    /// `meal` directly) so the detail shows a meal picker the user can
    /// change before saving.
    @State private var selectedMeal: Meal

    init(food: FoodItem, meal: Meal, date: Date, existingEntry: FoodEntry? = nil, onPick: ((QueuedFood) -> Void)? = nil, onLogged: ((Meal) -> Void)? = nil) {
        self.food = food
        self.meal = meal
        self.date = date
        self.existingEntry = existingEntry
        self.onPick = onPick
        self.onLogged = onLogged
        _selectedMeal = State(initialValue: existingEntry?.meal ?? meal)
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var favorites: [FavoriteFood]
    /// Patch 227: own custom foods, to find the record behind
    /// a "Custom food" item for editing.
    @Query private var customFoods: [CustomFood]
    /// Patch 227: after an edit save, the refreshed item —
    /// `food` is a let, so the page reads this override.
    @State private var editedFood: FoodItem?
    @State private var showingCustomFoodEditor = false
    /// Patch 570 (#15): the custom-food editor now pushes
    /// inside the host stack instead of sheeting over it.
    /// Deleting the food there must pop BOTH pages (the
    /// editor, then this Add food page whose food is
    /// gone): the editor's `onDeleted` sets this, its own
    /// dismiss pops back here, and `onAppear` finishes
    /// the second pop. (The sheet version popped this
    /// page under the sheet, then dismissed the sheet.)
    @State private var popAfterCustomDelete = false
    /// Patch 228: draft override for a database/live food
    /// with no personal copy yet — built on Edit tap from
    /// the food's values, inserted only if the form saves.
    @State private var overrideDraft: CustomFood?

    @State private var amountText: String = ""
    @State private var selectedUnit: String = ""
    @State private var isFavorite: Bool = false
    /// Patch 295: prefill runs once. A re-appear (returning
    /// from the edit-values sheet) must not reset the amount,
    /// unit, or star the user already set on this page.
    @State private var didPrefill = false
    /// Patch 264: `platonSave()` failed — say so plainly. The
    /// sheet already stayed open on the same values (Patch
    /// 150); without this it read as a dead button.
    @State private var showSaveFailedAlert = false
    @FocusState private var amountFocused: Bool

    /// Patch 197: the stored custom units for this food, loaded on
    /// appear and updated by the suggestion/custom-unit saves, so
    /// the menu, scale, and reconversion all read one merged map.
    @State private var storedCustomUnits: [String: Double] = [:]
    /// Patch 206 (F181): units defined in THIS sheet session,
    /// not yet persisted. They price the portion immediately
    /// (via `storedCustomUnits`) but reach UserDefaults only
    /// when the user saves/logs/picks — backing out, or a
    /// failed save, leaves no permanent unit behind.
    @State private var pendingCustomUnits: [String: Double] = [:]
    @State private var showingCustomUnitEditor: Bool = false
    @State private var customUnitName: String = ""
    @State private var customUnitGramsText: String = ""
    /// Patch 583: one focus Bool PER field. Name and
    /// grams shared a single Bool, the Custom food
    /// Serving trap: once one field held it true,
    /// tapping the other box could not take focus.
    @FocusState private var customUnitNameFocused: Bool
    @FocusState private var customUnitGramsFocused: Bool

    // Patch 104.1: keyboard tracking for the floating Add/Save
    // button + Done pill (regen: the pill rides beside the
    // button). The MainTabView subtree strips the keyboard from
    // the safe area (Patch 91.6), so a safeAreaInset footer
    // cannot rise above the keyboard in the pushed edit flow —
    // and a keyboard toolbar is banned (Patch 91.7, see the
    // comment on the body below). The lift therefore comes
    // from `KeyboardOverlapReader` (below): UIKit's
    // `UIKeyboardLayoutGuide`, maintained by Auto Layout.
    // Patch 104's notification + PreferenceKey mechanism
    // computed zero on-device and is gone from both files.
    /// How much of this page the on-screen keyboard covers, in
    /// points, as reported by `KeyboardOverlapReader` (0 until
    /// the first layout pass, 0 with the keyboard down or a
    /// hardware keyboard attached).

    /// Whether the on-screen keyboard is up at all, as reported
    /// by `KeyboardOverlapReader` from the keyboard guide's own
    /// frame. Patch 104.3: this — not the overlap — drives the
    /// floating pills' visibility. The device diagnosis proved
    /// the container shrinks to the keyboard's top edge as the
    /// keyboard appears, so the steady-state overlap is zero
    /// by construction and an overlap gate hides the pills
    /// forever; the guide's frame stays non-empty while the
    /// keyboard is up.
    @State private var isKeyboardUp = false

    /// The floating button's lift: the reported overlap, with
    /// the same 0.5pt threshold Patch 104 used, so a sub-point
    /// residual never strands the button with no keyboard
    /// under it. In the sheet flow the steady-state overlap is
    /// 0 (the container ends at the keyboard's top edge), so
    /// the pills sit 12pt above that edge; where the container
    /// still extends under the keyboard, the lift is the real
    /// overlap.

    /// The effective per-unit map for this sheet (Patch 197): the
    /// food's database map merged with the user's stored custom
    /// units for this foodKey. Stored units win on a name
    /// collision. Every menu, scale, and reconversion in this
    /// sheet reads this map, never the raw database map.
    private var effectiveUnitWeights: [String: Double]? {
        mergeUnitWeights(base: effectiveFood.unitWeightsGrams, overlay: storedCustomUnits)
    }

    /// The units the picker may offer (Patch 93.1, G1): the
    /// same convertible-only rule the editors use, resolved
    /// against `effectiveFood` so edits (whose serving unit is
    /// the logged unit) offer exactly the units the edit can
    /// convert. The old all-nine-units list is gone: it offered
    /// units the scale could not honour, which zeroed entries.
    /// Patch 197: the map is the effective map, so stored custom
    /// units ("slice") appear alongside database units, and the
    /// "serving" unit appears whenever the serving weight is
    /// known (see `portionUnitOptions`).
    private var units: [String] {
        // Patch 206 (F179): "serving" is offered only on a fresh
        // add, where it means one LISTED serving. On an edit the
        // scale context is per one logged unit, so a "serving"
        // row would silently mean 1 g/oz/slice of the entry —
        // the unit is not offered there at all.
        portionUnitOptions(
            servingUnit: effectiveFood.servingUnit,
            servingWeightGrams: effectiveFood.servingWeightGrams,
            unitWeightsGrams: effectiveUnitWeights,
            includeServingUnit: existingEntry == nil
        )
    }

    /// The food whose per-serving values scaling uses. For a fresh
    /// add it is `food` unchanged. For an EDIT it is the stored
    /// entry re-expressed per ONE unit of the logged amount: the
    /// edit sheet rebuilds `food` with nutrients = the entry TOTALS
    /// and serving = the logged amount, which breaks
    /// `scaleForAmount`'s per-one-serving invariant in the mass
    /// branch (it returns absolute listed servings and multiplies
    /// by the totals — e.g. 200 g logged, edit to 7 oz, ~2x too
    /// many calories). Dividing the totals by the logged amount
    /// restores the invariant for same-unit and volume branches
    /// and for mass amounts when the logged unit is itself a mass
    /// unit (grams per one logged unit is then exact). When the
    /// logged unit is a serving/volume unit, the grams in one
    /// logged unit cannot be recovered from the entry (the
    /// original listed serving is not stored), so the serving
    /// weight is nil here and mass conversion is honestly
    /// unavailable instead of silently wrong — except when
    /// the food carries verified per-unit weights (Patch
    /// 93.1, G1): those are per-unit and unit-independent,
    /// so they carry through unchanged and restore mass
    /// conversion for weighted foods. Saving without
    /// changing amount/unit reproduces the entry totals exactly.
    /// NOTE: the serving weight here is per logged unit and must
    /// never be stored on the entry — `save()` stores the
    /// original `food.servingWeightGrams` (per listed serving).
    /// Patch 227: the stored record behind a "Custom food"
    /// item, matched by barcode when present, else exact
    /// name + brand. Patch 228: matched for ANY source — a
    /// personal override of a database food is found the
    /// same way, so re-editing updates the copy instead of
    /// making another. Nil when no copy exists yet.
    private var matchingCustomFood: CustomFood? {
        // Patch 295: after a rename the record carries the
        // EDITED name/brand/barcode — match that identity
        // first, or re-opening the pencil would draft a
        // second copy of the same food.
        let identity = editedFood ?? food
        if let barcode = identity.barcode, !barcode.isEmpty,
           let match = customFoods.first(where: {
               guard let candidate = $0.barcode, !candidate.isEmpty else { return false }
               // Patch 331: UPC-E/UPC-A variant sets, like the
               // bundled lookup — a custom override stored
               // under one form matches a scan of the other.
               return !Set(FoodDatabase.barcodeLookupVariants(candidate))
                   .isDisjoint(with: FoodDatabase.barcodeLookupVariants(barcode))
           }) {
            return match
        }
        // Patch 331: same trimmed/case-folded equivalence the
        // duplicate check uses — exact matching dead-ended
        // when the existing custom differed only by case.
        func folded(_ value: String?) -> String {
            (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        return customFoods.first {
            folded($0.name) == folded(identity.name) && folded($0.brand) == folded(identity.brand)
        }
    }

    private var effectiveFood: FoodItem {
        // Patch 227: an edited custom food replaces the
        // passed-in item everywhere below.
        let base = editedFood ?? food
        guard let existingEntry else { return base }
        let amount = existingEntry.servingAmount
        guard amount > 0, amount.isFinite else { return base }
        // Patch 148 (F72): copy-then-mutate, not a fresh
        // initializer — every field `food` carries survives
        // unless divided below, so a nutrient a fresh
        // initializer argument would omit cannot silently
        // drop to nil here. The nine micronutrients divide
        // exactly like fiber/sugar/sodium: nil stays nil
        // ("not listed"), a listed value divides by the
        // logged amount, and saving at the same amount/unit
        // reproduces the entry totals exactly.
        var divided = base
        divided.serving = 1
        divided.servingUnit = existingEntry.servingUnit
        divided.calories /= amount
        divided.protein /= amount
        divided.carbs = divided.carbs.map { $0 / amount }
        divided.fat = divided.fat.map { $0 / amount }
        divided.fiber = divided.fiber.map { $0 / amount }
        divided.sugar = divided.sugar.map { $0 / amount }
        divided.sodium = divided.sodium.map { $0 / amount }
        divided.cholesterol = divided.cholesterol.map { $0 / amount }
        divided.vitaminC = divided.vitaminC.map { $0 / amount }
        divided.vitaminD = divided.vitaminD.map { $0 / amount }
        divided.vitaminB12 = divided.vitaminB12.map { $0 / amount }
        divided.calcium = divided.calcium.map { $0 / amount }
        divided.iron = divided.iron.map { $0 / amount }
        divided.magnesium = divided.magnesium.map { $0 / amount }
        divided.potassium = divided.potassium.map { $0 / amount }
        divided.zinc = divided.zinc.map { $0 / amount }
        divided.servingWeightGrams = gramsPerMassUnit(existingEntry.servingUnit)
        return divided
    }

    /// Scale factor from the chosen amount/unit to one listed serving.
    /// Nil means conversion is honestly unavailable for this unit.
    /// Delegates to the Logic helper `scaleForAmount`, which guards
    /// every divisor and result: a zero or non-positive serving (one
    /// bundled food has serving 0.0) yields nil, never an infinite
    /// scale. Mass units convert through the serving weight (servings
    /// <-> grams, via the Logic bridge — never guessed). Volume units
    /// convert to each other exactly through millilitres. Volume <->
    /// mass is never offered: it needs the food's density, which no
    /// record carries. Editing scales through `effectiveFood` (see
    /// above), so the per-one-serving invariant holds on edits too.
    private var scale: Double? {
        // Patch 295: bounded amount (see conversion text).
        guard let amount = Double(amountText.trimmingCharacters(in: .whitespacesAndNewlines)),
              amount > 0, amount <= 1_000_000 else { return nil }
        return scaleForAmount(
            amount: amount,
            selectedUnit: selectedUnit,
            serving: effectiveFood.serving,
            servingUnit: effectiveFood.servingUnit,
            servingWeightGrams: effectiveFood.servingWeightGrams,
            gramsPerUnit: gramsPerMassUnit(selectedUnit),
            unitWeightsGrams: effectiveUnitWeights
        )
    }

    /// The honest reason a conversion is unavailable, naming the
    /// actual blocker. An empty/invalid amount and a zero listed
    /// serving get their own wording — neither is a missing
    /// conversion — and only a valid amount that still cannot
    /// scale names the volume/weight blocker.
    private var conversionUnavailableText: String? {
        guard scale == nil else { return nil }
        // A zero or non-positive listed serving can never scale:
        // say so plainly instead of blaming the amount or unit.
        if !food.serving.isFinite || food.serving <= 0 {
            return "This food's listed serving is 0, so it can't be logged as an amount. It stays in the database, but no amount can be converted from it."
        }
        let trimmedAmount = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedAmount.isEmpty {
            return "Enter an amount greater than 0."
        }
        guard let amount = Double(trimmedAmount), amount.isFinite else {
            return "Enter a valid amount greater than 0."
        }
        if amount <= 0 {
            return "Enter an amount greater than 0."
        }
        // Patch 295: unbounded amounts stored absurd/inf
        // totals; a million units is beyond any real portion.
        if amount > 1_000_000 {
            return "That amount is too large — check the number."
        }
        if isVolumeUnit(selectedUnit) {
            return "Volume units can't convert to weight without this food's density for this unit, which isn't listed. Choose \(effectiveFood.servingUnit) to log it."
        }
        if gramsPerMassUnit(selectedUnit) != nil {
            if let existingEntry,
               food.servingWeightGrams != nil,
               effectiveFood.servingWeightGrams == nil {
                return "This entry was logged in \(existingEntry.servingUnit), so weight units can't convert from it without the original listed serving. Choose \(effectiveFood.servingUnit) to log it."
            }
            return "Serving weight is not listed for this food, so weight units can't convert to servings. Choose \(effectiveFood.servingUnit) to log it."
        }
        return "This unit can't be converted for this food. Choose \(effectiveFood.servingUnit) to log it."
    }

    private var scaledCalories: Double? { scale.map { $0 * effectiveFood.calories } }
    private var scaledProtein: Double? { scale.map { $0 * effectiveFood.protein } }
    /// Carbs/fat stay nil when the food does not list them (like
    /// fiber/sugar/sodium): the row shows "not listed" instead of a
    /// zero the source never stated. Scaled through `effectiveFood`
    /// so edits rescale per-unit values, not entry totals.
    private var scaledCarbs: Double? { effectiveFood.carbs.flatMap { carbs in scale.map { $0 * carbs } } }
    private var scaledFat: Double? { effectiveFood.fat.flatMap { fat in scale.map { $0 * fat } } }

    var body: some View {
        ScrollView {
            // D12/D13/D31 rebuild, in the reference order: name /
            // brand / serving, 4-stat grid, Portion prow, conv
            // note, Meal prow (edit only), facts, Save. The
            // favorite control sits in the header row: the
            // reference `.favtoggle` lives in the sheet-top
            // chrome's trailing slot, which this page does not
            // use, so the star goes beside the name instead of
            // inventing chrome (flagged).
            VStack(alignment: .leading, spacing: PlatonLayout.gap) {
                HStack(alignment: .top, spacing: PlatonLayout.gap) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(effectiveFood.name) // Patch 280 (N2): edited identity
                            .platonFont(PlatonType.title2, weight: .bold)
                            .tracking(PlatonType.trackingValue)
                            .foregroundStyle(PlatonColor.text)
                        if let brand = effectiveFood.brand {
                            Text(brand)
                                .platonFont(PlatonType.sub, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                                .padding(.top, PlatonLayout.space4)
                        }
                    }
                    Spacer()
                    // `.favtoggle`, governing LATER unified rule
                    // L2619–2628 (V-22): 36px circle, 1px
                    // glass-line border, surface-2 background,
                    // muted when off, link when on. The earlier
                    // L751 transparency is superseded by that
                    // later rule (verification report §8 #1/#25).
                    // Size (36), glyph (21pt filled star) and
                    // on-colour were already correct. Hidden when
                    // the entry has no genuine favorite key
                    // (Patch 93.4): no star for a key that would
                    // be invented and match nothing.
                    // Patch 231.1 (user, Dec 14, 2026): just a
                    // little pencil next to the star, like
                    // BuiltWithScience — no edit row.
                    if existingEntry == nil {
                        Button {
                        if matchingCustomFood == nil {
                            // Patch 295: draft from the effective
                            // (possibly already edited) food.
                            let base = effectiveFood
                            overrideDraft = CustomFood(
                                name: base.name, brand: base.brand,
                                servingAmount: base.serving, servingUnit: base.servingUnit,
                                servingWeightGrams: base.servingWeightGrams,
                                calories: base.calories, protein: base.protein,
                                carbs: base.carbs ?? 0, fat: base.fat ?? 0,
                                fiber: base.fiber, sugar: base.sugar, sodium: base.sodium,
                                barcode: base.barcode,
                                cholesterol: base.cholesterol, vitaminC: base.vitaminC,
                                vitaminD: base.vitaminD, vitaminB12: base.vitaminB12,
                                calcium: base.calcium, iron: base.iron,
                                magnesium: base.magnesium, potassium: base.potassium,
                                zinc: base.zinc
                            )
                        }
                        showingCustomFoodEditor = true
                        } label: {
                            Image(systemName: "pencil")
                                .platonFont(PlatonLayout.tileLargeGlyph, maxScale: 1.3)
                                .foregroundStyle(PlatonColor.muted)
                                .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                                .background(Circle().fill(PlatonColor.surfaceSecondary))
                                .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 1))
                                // Patch 295: 44pt hit target, same visual.
                                .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PlatonPressOpacityStyle())
                        .accessibilityLabel("Edit food values")
                    }
                    // Patch 295: Edit food gains a delete path
                    // (was swipe-only on the meal list).
                    if existingEntry != nil {
                        Button { deleteExistingEntry() } label: {
                            Image(systemName: "trash")
                                .platonFont(PlatonLayout.tileLargeGlyph, maxScale: 1.3)
                                .foregroundStyle(PlatonColor.danger)
                                .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                                .background(Circle().fill(PlatonColor.surfaceSecondary))
                                .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 1))
                                .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PlatonPressOpacityStyle())
                        .accessibilityLabel("Delete this food entry")
                    }
                    if genuineFavoriteKey {
                        // Patch 295: the star persists on tap,
                        // not only when the food is logged —
                        // backing out used to lose it silently.
                        Button { toggleFavorite() } label: {
                            Image(systemName: "star.fill")
                                .platonFont(PlatonLayout.tileLargeGlyph, maxScale: 1.3)
                                .foregroundStyle(isFavorite ? PlatonColor.accent : PlatonColor.muted)
                                .frame(width: PlatonLayout.iconButtonSize, height: PlatonLayout.iconButtonSize)
                                .background(Circle().fill(PlatonColor.surfaceSecondary))
                                .overlay(Circle().stroke(PlatonColor.glassLine, lineWidth: 1))
                                .frame(width: PlatonLayout.hitTarget, height: PlatonLayout.hitTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PlatonPressOpacityStyle())
                        .accessibilityLabel(isFavorite ? "Unstar this food" : "Star this food")
                    }
                }
                // "Listed serving" line: EXCLUDED (§10) — wording
                // and styling left exactly as they were. Patch 120
                // (N-33): shown for custom foods only — database
                // foods carry the serving in the facts below.
                if effectiveFood.source == "Custom food" {
                    Text(listedServingText)
                        .platonFont(PlatonType.sub, weight: .medium).foregroundStyle(PlatonColor.muted)
                }
                // Patch 227: own foods are editable — values,
                // serving, and serving weight (1 serving =
                // X g, which unlocks gram portions below).
                // Patch 228: database/live foods too — editing
                // saves a personal copy (same name/barcode)
                // that replaces the database entry in search
                // and scan; the database row and past entries
                // stay untouched. Fresh adds only: on an entry
                // edit the values shown are entry totals, not
                // the food's listed serving.

                // 4-stat grid: 4 columns, gap 8, centred, margin
                // 22/0/6 (12pt stack gap + 10pt top / 6pt
                // bottom padding). Values are the SCALED values
                // at the chosen portion, rounded whole numbers
                // (reference `num()`/`setStat` round); `small`
                // is 16pt "g" for protein/carbs/fat, calories
                // bare. Unlisted carbs/fat read "not listed"
                // (12/600, -0.01em).
                HStack(spacing: PlatonLayout.gapRow) {
                    statColumn(label: "Calories", value: scaledCalories, listed: true, color: PlatonColor.accent, unitSmall: false)
                    statColumn(label: "Protein", value: scaledProtein, listed: true, color: PlatonColor.protein, unitSmall: true)
                    statColumn(label: "Carbs", value: scaledCarbs, listed: effectiveFood.carbs != nil, color: PlatonColor.carbs, unitSmall: true)
                    statColumn(label: "Fat", value: scaledFat, listed: effectiveFood.fat != nil, color: PlatonColor.fat, unitSmall: true)
                }

                // `.prow` Portion row (surface, radius 18, padding
                // 14/16, 16/600) with the 84pt centred 16/700
                // link amount field (PlatonPInput) + unit pill.
                // The unit picker is a Menu styled as a `.punit`
                // pill (PlatonUnitPill is a label, not a picker).
                // Patch 318.4: label left, spacer, then amount
                // and unit together all the way right, both
                // boxes the same 84pt width and 44pt height
                // floor. Long custom units scale/truncate
                // inside the unit box. Number text remains
                // centred by `PlatonPInput` itself.
                // Patch 349: inter-box gap = card padding
                // (11.5), matching the unit box's right inset —
                // the old 9.5 gap read uneven beside it.
                HStack(spacing: PlatonLayout.cardPadH) {
                    // Patch 567 (#3): tapping "Portion" or the
                    // empty row focuses the amount, Apple-style.
                    Button {
                        amountFocused = true
                    } label: {
                        Text("Portion")
                            .platonFont(PlatonType.body, weight: .semibold)
                            .foregroundStyle(PlatonColor.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHidden(true)
                    PlatonPInput(text: $amountText, accessibilityName: "Portion amount")
                        .focused($amountFocused)
                    Menu {
                        // Patch 567 (#7): Picker inside the
                        // Menu, so the current unit carries
                        // Apple's checkmark (the filter-menu
                        // pattern). Picking still runs the
                        // same reconversion.
                        Picker("Unit", selection: Binding(
                            get: { selectedUnit },
                            set: { selectUnit($0, unitWeightsGrams: effectiveUnitWeights) }
                        )) {
                            ForEach(units, id: \.self) { unit in
                                Text(unit).tag(unit)
                            }
                        }
                    } label: {
                        PlatonUnitPill(text: selectedUnit, minWidth: 84)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(width: 84)
                    }
                }
                .padding(.horizontal, PlatonLayout.cardPadH)
                .padding(.vertical, PlatonLayout.cardPadV)
                .background(PlatonColor.surface)
                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))

                // Patch 197: the one-tap household suggestion and
                // the custom-unit affordance. The suggestion only
                // becomes data when tapped; the "Custom unit"
                // button is always present so any food can gain a
                // named unit. No keyboard toolbar is added (Patch
                // 91.7): the fields dismiss by scroll-drag, by
                // tapping another control, or by the Done pill.
                if showingCustomUnitEditor {
                    VStack(alignment: .leading, spacing: PlatonLayout.space10) {
                        HStack(spacing: PlatonLayout.gap) {
                            Text("Custom unit")
                                .platonFont(PlatonType.body, weight: .semibold)
                                .foregroundStyle(PlatonColor.text)
                            Spacer()
                            Button("Cancel") {
                                showingCustomUnitEditor = false
                                customUnitNameFocused = false
                                customUnitGramsFocused = false
                            }
                            .platonFont(PlatonType.body, weight: .semibold)
                            .foregroundStyle(PlatonColor.muted)
                            .buttonStyle(PlatonPressOpacityStyle())
                        }
                        PlatonTextInput(placeholder: "Unit name, e.g. slice", text: $customUnitName)
                            .focused($customUnitNameFocused)
                        HStack(spacing: PlatonLayout.space7) {
                            PlatonPInput(text: $customUnitGramsText, accessibilityName: "Grams in one unit")
                                .focused($customUnitGramsFocused)
                            Text("g")
                                .platonFont(PlatonType.body, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                            Spacer()
                            Button("Save unit") { saveCustomUnitFromEditor() }
                                .platonFont(PlatonType.body, weight: .bold)
                                .foregroundStyle(customUnitFormValid ? PlatonColor.accent : PlatonColor.muted)
                                .padding(.horizontal, PlatonLayout.pillPadH)
                                .padding(.vertical, PlatonLayout.space10)
                                .background(PlatonColor.surfaceSecondary)
                                .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous))
                                .buttonStyle(PlatonPressOpacityStyle())
                                .disabled(!customUnitFormValid)
                        }
                        if customUnitNameIsReserved {
                            Text("That name is already a unit — pick another.")
                                .platonFont(PlatonType.sub, weight: .semibold)
                                .foregroundStyle(PlatonColor.danger)
                        } else if customUnitNameIsServingUnit {
                            Text("That name is this food's serving unit — pick another.")
                                .platonFont(PlatonType.sub, weight: .semibold)
                                .foregroundStyle(PlatonColor.danger)
                        } else {
                            // Patch 206 (F152): grams start blank;
                            // the weight comes from the user, never
                            // from the listed serving.
                            Text("Enter the grams in one unit — from the label or a scale.")
                                .platonFont(PlatonType.sub, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                        }
                    }
                    .padding(.horizontal, PlatonLayout.cardPadH)
                    .padding(.vertical, PlatonLayout.cardPadV)
                    .background(PlatonColor.surface)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))
                    // Patch 571 (#17): Return chains unit
                    // name -> grams. Scoped to this card so
                    // the portion field above keeps Done.
                    .platonReturnAdvances()
                } else {
                    HStack(spacing: PlatonLayout.gapRow) {
                        if let suggestion = householdSuggestion {
                            Button {
                                applyCustomUnit(name: suggestion.unit, grams: suggestion.grams)
                            } label: {
                                // Patch 560: baseline HStack
                                // (see statColumn); the outer
                                // font/color now sit on the
                                // stack, the unit run keeps
                                // its own.
                                HStack(alignment: .firstTextBaseline, spacing: 0) {
                                    Text("Use ")
                                    Text(suggestion.unit)
                                        .platonFont(PlatonType.sub, weight: .bold)
                                        .foregroundStyle(PlatonColor.accent)
                                    Text("? 1 \(suggestion.unit) = \(suggestion.grams.cleanNumber) g")
                                }
                                .platonFont(PlatonType.sub, weight: .medium)
                                .foregroundStyle(PlatonColor.muted)
                            }
                            .buttonStyle(PlatonPressOpacityStyle())
                            .frame(minHeight: PlatonLayout.hitTarget)
                            .contentShape(Rectangle())
                        }
                        Spacer()
                        Button("Custom unit") { openCustomUnitEditor() }
                            .platonFont(PlatonType.sub, weight: .semibold)
                            .foregroundStyle(PlatonColor.accent)
                            .buttonStyle(PlatonPressOpacityStyle())
                            .frame(minHeight: PlatonLayout.hitTarget)
                            .contentShape(Rectangle())
                    }
                }

                if let unavailableText = conversionUnavailableText {
                    // `.formnote` (direct CSS read — the task's
                    // ".sheet-note" label conflated two classes):
                    // muted 14/500, margin-top 12 (the stack gap).
                    Text(unavailableText)
                        .platonFont(PlatonType.sub, weight: .medium)
                        .foregroundStyle(PlatonColor.muted)
                }

                // Meal selector (Patch 120, N-09): shown for ALL
                // adds, not edit-only — the reference shows the
                // Meal row for fresh adds too. The fresh-add meal
                // was already chosen by the + button, but the row
                // lets it be changed here before logging.
                // Chevron meal-title selector, no segmented
                // picker: `.prow` + `.mealpick` button (surface-2,
                // radius 10, link 700, padding 10/14) with the CSS
                // chevron (8x8, 2.2px, 45deg, 0.75 opacity, 7pt
                // gap, rendered with the SF chevron —
                // device-only). Tapping opens the meal choice as
                // a menu; no new meal-picker page is invented.
                HStack(spacing: PlatonLayout.gap) {
                        Text("Meal")
                            .platonFont(PlatonType.body, weight: .semibold)
                            .foregroundStyle(PlatonColor.text)
                        Spacer()
                        Menu {
                            Picker("Meal", selection: $selectedMeal) {
                                ForEach(Meal.allCases, id: \.self) { meal in
                                    Text(meal.label).tag(meal)
                                }
                            }
                        } label: {
                            HStack(spacing: PlatonLayout.space7) {
                                Text(selectedMeal.label)
                                    .platonFont(PlatonType.body, weight: .semibold)
                                    .foregroundStyle(PlatonColor.accent)
                                Image(systemName: "chevron.down")
                                    .platonFont(PlatonType.micro, weight: .semibold)
                                    .foregroundStyle(PlatonColor.accent)
                                    .opacity(0.75)
                            }
                            .padding(.horizontal, PlatonLayout.pillPadH)
                            .padding(.vertical, PlatonLayout.space10)
                            .background(PlatonColor.surfaceSecondary)
                            .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusXS, style: .continuous))
                        }
                    }
                    .padding(.horizontal, PlatonLayout.cardPadH)
                    .padding(.vertical, PlatonLayout.cardPadV)
                    .background(PlatonColor.surface)
                    .clipShape(RoundedRectangle(cornerRadius: PlatonLayout.radiusS, style: .continuous))

                // Facts: heading margin 24/0/2 (12pt stack gap +
                // 12pt top / 2pt bottom padding); rows flex
                // space-between, gap 16, padding 12/0, 1px top
                // dividers except the first row; key muted 500,
                // value 16/600 tabular; `.sub` keys indented
                // 16px. Order and conditional rows follow
                // `updateDetail` exactly (Sugar IS a facts row;
                // Cholesterol/Micronutrients have no native data
                // and are omitted). On edit, the serving fact
                // shows the logged amount, matching the
                // "Logged amount" line above.
                Text("Nutrition facts")
                    .platonFont(PlatonType.body, weight: .bold)
                    .foregroundStyle(PlatonColor.text)
                VStack(spacing: 0) {
                    factRow(label: servingFactLabel, value: servingFactValue, showDivider: false)
                    factRow(label: "Calories", value: factValue(scaledCalories, listed: true, unit: "Cal"))
                    factRow(label: "Total fat", value: factValue(scaledFat, listed: effectiveFood.fat != nil, unit: "g"), isSub: true)
                    factRow(label: "Total carbs", value: factValue(scaledCarbs, listed: effectiveFood.carbs != nil, unit: "g"), isSub: true)
                    factRow(label: "Protein", value: factValue(scaledProtein, listed: true, unit: "g"), isSub: true)
                    factRow(label: "Sodium", value: factValue(scale.flatMap { $0 * (effectiveFood.sodium ?? 0) }, listed: effectiveFood.sodium != nil, unit: "mg"), isSub: true)
                    factRow(label: "Fiber", value: factValue(scale.flatMap { $0 * (effectiveFood.fiber ?? 0) }, listed: effectiveFood.fiber != nil, unit: "g"), isSub: true)
                    factRow(label: "Sugar", value: factValue(scale.flatMap { $0 * (effectiveFood.sugar ?? 0) }, listed: effectiveFood.sugar != nil, unit: "g"), isSub: true)
                    // Patch 295: facts read the effective
                    // (edited) identity, not the original.
                    if let barcode = effectiveFood.barcode, !barcode.isEmpty {
                        factRow(label: "Barcode", value: barcode)
                    }
                    if !effectiveFood.source.isEmpty {
                        // Patch 120 (N-33): custom foods read "My
                        // foods" here — the database source label
                        // ("Custom food") is not user-facing copy.
                        factRow(label: "Source", value: effectiveFood.source == "Custom food" ? "My foods" : effectiveFood.source)
                    }
                }

                // Save button (Patch 104): the shared `saveButton`
                // below, unchanged in look and action. While the
                // keyboard is up it stays in the layout — invisible
                // and untappable — so the content size and scroll
                // position never jump; the floating copy above the
                // keyboard is the live one.
                // Patch 572: why Log item is dim, right at
                // the button — the reason used to sit only
                // mid-page, far from the tap that failed.
                if scale == nil, let conversionUnavailableText, !isKeyboardUp {
                    PlatonInlineError(message: conversionUnavailableText)
                }
                saveButton
                    .opacity(isKeyboardUp ? 0 : 1)
                    .disabled(isKeyboardUp)
                    .accessibilityHidden(isKeyboardUp)
            }
            .padding(PlatonLayout.margin)
        }
        // Patch 590: while the keyboard is up the floating
        // Log/Save pill (44pt + 12pt gap) overlays the
        // scroll content. Patch 349's bottom padding only
        // added scroll room at the very end — the facts
        // under the pill at the current position stayed
        // covered (Dec 27 11:48 PM video: Save changes
        // over Total fat / Protein). Patch 590's clear
        // bottom safe-area inset only became a
        // scroll-content inset, so the viewport still ran
        // under the pill. Patch 599: the same 56 as real
        // bottom frame padding on the ScrollView, so its
        // frame ends at the pill's top edge and the facts
        // rest clear; keyboard-down padding is 0, layout
        // identical, pill placement unchanged. Animates
        // on the keyboard-up flip only; Reduce Motion
        // cuts it (read at access time, `PlatonMotion`
        // precedent).
        .padding(.bottom, isKeyboardUp ? 56 : 0)
        .animation(UIAccessibility.isReduceMotionEnabled
            ? nil
            : .easeInOut(duration: 0.25), value: isKeyboardUp)
        .scrollDismissesKeyboard(.interactively)
        // PATCH28: the pushed edit flow names this screen
        // "Edit food" (the same title NutritionView uses for
        // the edit entry point); a fresh add stays "Add food".
        // Patch 73 (SH-02): the shared `.sheet-top` chrome, with
        // no field repaint — this page is pushed from both the
        // Nutrition stack (window field shows through) and the
        // search sheet's stack (opaque sheetBg governs), and
        // repainting either background would break the other.
        .platonSheetTopChrome(title: existingEntry == nil ? "Add food" : "Edit food", paintsField: false)
        // Patch 227: edit-values page for own custom foods.
        // On save the page refreshes from the updated record,
        // so a newly set serving weight immediately offers
        // gram portions.
        // Patch 570 (#15): PUSHED inside whichever stack
        // hosts this page (food-search sheet or Nutrition
        // tab) instead of a sheet over it — one stack, one
        // back chevron, swipe-back returns here. The
        // editor's own dismiss/save/delete exits pop it
        // exactly as they dismissed the sheet.
        .navigationDestination(isPresented: $showingCustomFoodEditor) {
            if let record = matchingCustomFood ?? overrideDraft {
                CustomFoodPage(
                    meal: meal, date: date,
                    editing: record,
                    onEdited: { updated in
                        // Patch 295: capture the old
                        // identity before the rename
                        // lands, to move star/units.
                        let oldKey = effectiveFoodKey
                        let oldUnit = effectiveFood.servingUnit
                        // Patch 331: verified unit weights
                        // and pending custom units survive
                        // a value edit; the favorite state
                        // is the intended one, not a stale
                        // @Query snapshot.
                        let oldUnitWeights = effectiveFood.unitWeightsGrams
                        let pendingBeforeEdit = pendingCustomUnits
                        let wasFavoriteBeforeEdit = isFavorite
                        editedFood = FoodItem(
                            name: updated.name, brand: updated.brand,
                            serving: updated.servingAmount, servingUnit: updated.servingUnit,
                            calories: updated.calories, protein: updated.protein,
                            carbs: updated.carbs, fat: updated.fat,
                            fiber: updated.fiber, sugar: updated.sugar, sodium: updated.sodium,
                            barcode: updated.barcode, source: "Custom food",
                            servingWeightGrams: updated.servingWeightGrams,
                            unitWeightsGrams: oldUnitWeights,
                            cholesterol: updated.cholesterol, vitaminC: updated.vitaminC,
                            vitaminD: updated.vitaminD, vitaminB12: updated.vitaminB12,
                            calcium: updated.calcium, iron: updated.iron,
                            magnesium: updated.magnesium, potassium: updated.potassium,
                            zinc: updated.zinc
                        )
                        // Patch 295: a rename changes
                        // the key — star, custom units
                        // and last-used serving move to
                        // the new key instead of staying
                        // on the original identity.
                        let newKey = effectiveFoodKey
                        if !foodKeysAreEquivalent(oldKey, newKey) {
                            for (unitName, grams) in loadCustomUnits(foodKey: oldKey, from: .standard) {
                                storeCustomUnit(foodKey: newKey, unitName: unitName, grams: grams, in: .standard)
                            }
                            if let last = loadLastUsedServing(foodKey: oldKey, from: .standard) {
                                storeLastUsedServing(foodKey: newKey, serving: last, in: .standard)
                            }
                            let wasFavorite = favorites.contains {
                                foodKeysAreEquivalent($0.foodKey, oldKey)
                            }
                            if wasFavorite || isFavorite {
                                for favorite in favorites where foodKeysAreEquivalent(favorite.foodKey, oldKey) {
                                    modelContext.delete(favorite)
                                }
                                if isFavorite {
                                    modelContext.insert(FavoriteFood(foodKey: newKey))
                                }
                                if !modelContext.platonSave() {
                                    showSaveFailedAlert = true
                                }
                            }
                        }
                        isFavorite = wasFavoriteBeforeEdit || favorites.contains {
                            foodKeysAreEquivalent($0.foodKey, newKey)
                        }
                        // Patch 331: merge session-pending
                        // units into the persisted set
                        // instead of discarding them.
                        var mergedUnits = loadCustomUnits(foodKey: newKey, from: .standard)
                        for (name, grams) in pendingBeforeEdit { mergedUnits[name] = grams }
                        pendingCustomUnits = mergedUnits
                        storedCustomUnits = mergedUnits
                        if selectedUnit == oldUnit, updated.servingUnit != oldUnit {
                            selectedUnit = updated.servingUnit
                            amountText = exactNumberText(updated.servingAmount)
                        } else if !units.contains(selectedUnit) {
                            // Patch 331: never keep the
                            // number under a different unit
                            // (2 tbsp became 2 g). Reset
                            // amount+unit together to the
                            // listed serving.
                            selectedUnit = updated.servingUnit
                            amountText = exactNumberText(updated.servingAmount)
                        }
                    },
                    // Patch 233: the food was deleted —
                    // this Add food page's food no longer
                    // exists, so pop back to search/list.
                    // Patch 570 (#15): flag it; the
                    // editor pops itself first, then
                    // `onAppear` below pops this page.
                    onDeleted: { popAfterCustomDelete = true },
                    // Patch 570 (#15): pop exactly the editor
                    // (Patch 402 one-level rule).
                    onExit: { showingCustomFoodEditor = false }
                )
            }
        }
        .onAppear {
            if popAfterCustomDelete {
                popAfterCustomDelete = false
                dismiss()
            }
        }
        // No Cancel toolbar item (UM-22): this page is always
        // pushed (inside the search sheet's stack or the
        // Nutrition stack), so the chrome bar's back circle is
        // the exit; the Add/Save button below is the action.
        // No keyboard Done toolbar (Patch 91.7, user-directed):
        // the amount field uses the decimal pad, which has no
        // return key, so the keyboard dismisses by scroll-drag,
        // tapping another control, the back circle, or the
        // Add/Save button (Patch 213 removed the floating Done
        // pill — logging is the done button).
        // Patch 104.3: the keyboard's overlap with this page
        // and whether the keyboard is up at all, reported by
        // `KeyboardOverlapReader` (below) from UIKit's keyboard
        // layout guide — the same values in the sheet flow and
        // the pushed flow, with no frame measurement and no
        // coordinate-space assumption. Visibility is driven by
        // keyboard-up (see `isKeyboardUp`): the container
        // shrinks to the keyboard's top edge, so the overlap
        // alone reads zero once the keyboard settles.
        // Patch 104.1: no notification observer and no toolbar
        // of any kind — the Patch 91.7 ban stands. Patch 557:
        // the lift tracks the guide directly, no added curve.
        // Patch 104.3: the floating copy of the Add/Save button,
        // offset to sit directly above the keyboard — the
        // reported overlap plus a 12pt gap, matching the
        // reference's floating pills — with the page margin on
        // the sides. It exists only while the keyboard is up;
        // with the keyboard down the in-flow button is the only
        // one. Patch 213 (user, Dec 13, 2026): no Done pill
        // beside it — logging the food is the done button,
        // same call as Add Beverage (Patch 212). The keyboard
        // dismisses by scroll-drag, tapping another control,
        // the back circle, or the Add/Save button itself.
        // `.offset` (not padding) carries the lift, so only the
        // button's own rect is tappable.
        .keyboardFloating(isKeyboardUp: $isKeyboardUp) { lift in
            if isKeyboardUp {
                saveButton
                    .padding(.horizontal, PlatonLayout.margin)
                    .offset(y: -(lift + 12))
                    // Patch 257: no opacity transition and no
                    // SwiftUI lift animation. The guide-driven lift
                    // already moves with the keyboard's own layout
                    // animation; re-animating each reported step
                    // (Patch 252's scoped animation) plus the fade
                    // turned the transient over-report (clamped in
                    // KeyboardOverlapView above) into a visible
                    // float-down ghost over the rows. The button
                    // now tracks the guide directly and pins 12pt
                    // above the keyboard.
            }
        }
        // Patch 264: plain save-failure message (see
        // `showSaveFailedAlert`).
        // Patch 565: non-modal banner, entry stays live.
        .overlay(alignment: .top) {
            if showSaveFailedAlert {
                PlatonFeedbackBanner(
                    message: "Couldn't save — nothing changed. Your entry is still here; tap again to retry."
                ) { showSaveFailedAlert = false }
                .padding(.top, PlatonLayout.gap)
            }
        }
        .onAppear {
            // Patch 295: prefill once only (see didPrefill).
            guard !didPrefill else { return }
            didPrefill = true
            // Patch 208: opening a live (Open Food Facts) food
            // caches it on-device, so logging or favoriting it
            // from here still renders in Recents/Favorites
            // offline afterward. No-op for bundled/custom
            // items, which have their own records.
            LiveFoodCache.store(food)
            // Patch 197: load this food's stored custom units
            // FIRST (local let: state reads in this same block
            // would see the pre-load value), so the prefill's
            // allowed units already include them.
            let loadedCustomUnits = loadCustomUnits(foodKey: effectiveFoodKey, from: .standard)
            storedCustomUnits = loadedCustomUnits
            selectedUnit = food.servingUnit
            // Prefill at full precision: the amount is
            // parsed back, so rounding it to 1 decimal
            // (cleanNumber) would silently drift values
            // like 0.33 or 1.25 on a no-touch save.
            // Priority: the entry being edited, then the
            // last-used amount for this foodKey, then the
            // food's listed serving. No history means the
            // listed serving — never a guessed amount.
            // A zero/non-finite serving leaves Amount
            // blank; the scale guard keeps Add disabled
            // for such foods.
            let prefilled = prefillAmountAndUnit(
                serving: food.serving, servingUnit: food.servingUnit,
                existingAmount: existingEntry?.servingAmount,
                existingUnit: existingEntry?.servingUnit,
                lastUsed: existingEntry == nil ? loadLastUsedServing(foodKey: effectiveFoodKey, from: .standard) : nil,
                allowedUnits: portionUnitOptions(
                    servingUnit: effectiveFood.servingUnit,
                    servingWeightGrams: effectiveFood.servingWeightGrams,
                    unitWeightsGrams: mergeUnitWeights(base: effectiveFood.unitWeightsGrams, overlay: loadedCustomUnits),
                    includeServingUnit: existingEntry == nil
                )
            )
            amountText = prefilled.amountText
            selectedUnit = prefilled.unit
            // Patch 206 (F180): a favorite stored under a
            // legacy/padded key still stars this food.
            isFavorite = favorites.contains { foodKeysAreEquivalent($0.foodKey, effectiveFoodKey) }
        }
    }

    /// The Add/Save action, shared by the in-flow button and the
    /// floating keyboard copy (Patch 104): one label rule, one
    /// `save()`, one `.platonPrimary()` style (verified-clean in
    /// the audit: primary geometry, 44pt capsule). In pick mode
    /// the label reads "Add item": nothing is logged to the meal
    /// — the portion joins the meal under construction. Patch
    /// 120 (N-09): a fresh add reads "Log item" (the reference
    /// label), an edit reads "Save changes".
    private var saveButton: some View {
        Button(existingEntry == nil ? (onPick != nil ? "Add item" : "Log item") : "Save changes") {
            save()
        }
        .platonPrimary()
        .disabled(scale == nil)
        // Patch 572: the dim button says why, in the same
        // words the page shows — it was silent.
        .accessibilityHint(scale == nil ? (conversionUnavailableText ?? "") : "")
    }

    /// One `.dstat`: value (18/700 tabular, nutrient colour)
    /// with a 16pt "g" small for macros, label `.dl2` muted
    /// 12/500. Unlisted nutrients read "not listed"; a listed
    /// nutrient with no valid scale reads "—".
    private func statColumn(label: String, value: Double?, listed: Bool, color: Color, unitSmall: Bool) -> some View {
        VStack(spacing: PlatonLayout.space2) {
            if !listed {
                Text("not listed")
                    .platonFont(PlatonType.footnote, weight: .semibold)
                    .tracking(PlatonType.trackingRow)
                    .foregroundStyle(PlatonColor.muted)
            } else if let value {
                // Patch 560: baseline HStack, not Text
                // concatenation — each run carries its own
                // scaled font (platonFont is a View modifier).
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("\(cappedInt(value))")
                        .platonFont(PlatonType.title3, weight: .bold)
                        .monospacedDigit()
                    if unitSmall {
                        Text("g")
                            .platonFont(PlatonType.body, weight: .bold)
                    }
                }
                .foregroundStyle(color)
                    .lineLimit(1)
            } else {
                Text("—")
                    .platonFont(PlatonType.title3, weight: .bold)
                    .foregroundStyle(PlatonColor.muted)
            }
            Text(label)
                .platonFont(PlatonType.footnote, weight: .medium)
                .foregroundStyle(PlatonColor.muted)
        }
        .frame(maxWidth: .infinity)
    }

    /// Serving-size fact value, mirroring `listedServingText`
    /// without its prefix. Custom foods use the "Serving" label
    /// and the serving-weight form ("weight not listed" when
    /// no weight is listed).
    private var servingFactLabel: String {
        food.source == "Custom food" ? "Serving" : "Serving size"
    }

    private var servingFactValue: String {
        // Patch 93.4: on edit, `food.serving` is the LOGGED
        // amount but `food.servingWeightGrams` is the weight of
        // the ORIGINAL listed serving — pairing them ("7 oz ·
        // 36 g") misstates the portion's weight. Edits show
        // the logged amount and unit only. Patch 99 removed
        // the Total weight/volume rows as redundant, so on
        // edit no grams figure appears on this page.
        if existingEntry != nil {
            return "\(food.serving.cleanNumber) \(food.servingUnit)"
        }
        if food.source == "Custom food" {
            if let weight = food.servingWeightGrams {
                return "\(food.serving.cleanNumber) \(food.servingUnit) · \(weight.cleanNumber) g"
            }
            return "\(food.serving.cleanNumber) \(food.servingUnit) · weight not listed"
        }
        var text = "\(food.serving.cleanNumber) \(food.servingUnit)"
        if let weight = food.servingWeightGrams, food.servingUnit != "g" {
            text += " · \(weight.cleanNumber) g"
        }
        return text
    }

    /// One facts value: "not listed" when the source never
    /// listed the nutrient, "—" when it is listed but the
    /// portion does not convert, otherwise the scaled value.
    private func factValue(_ scaled: Double?, listed: Bool, unit: String) -> String {
        guard listed else { return "not listed" }
        guard let scaled else { return "—" }
        return "\(scaled.cleanNumber) \(unit)"
    }

    /// One `.facts` row: flex space-between, gap 16, padding
    /// 12/0, 1px top divider (except the first row), key muted
    /// 500, value 16/600 tabular, `.sub` keys indented 16px.
    private func factRow(label: String, value: String, isSub: Bool = false, showDivider: Bool = true) -> some View {
        VStack(spacing: 0) {
            if showDivider {
                Rectangle().fill(PlatonColor.line).frame(height: 1)
            }
            HStack(spacing: PlatonLayout.space11) {
                Text(label)
                    .platonFont(PlatonType.body, weight: .medium)
                    .foregroundStyle(PlatonColor.muted)
                    .padding(.leading, isSub ? 16 : 0)
                Spacer()
                Text(value)
                    .platonFont(PlatonType.body, weight: .semibold)
                    .monospacedDigit()
                    .foregroundStyle(PlatonColor.text)
                    .lineLimit(1)
            }
            .padding(.vertical, PlatonLayout.gap)
        }
    }

    private var foodKey: String {
        // Patch 295: identity follows the effective food —
        // after a rename, entries/favorites/custom units key
        // to the renamed food, not the original.
        let identity = effectiveFood
        return addFoodFavoriteKey(barcode: identity.barcode, source: identity.source, name: identity.name, brand: identity.brand)
    }

    /// The favorites key for this sheet: the stored key when editing
    /// an entry that has one, so the favorite link survives the edit
    /// sheet rebuilding the food without its barcode/source.
    private var effectiveFoodKey: String {
        existingEntry?.foodKey ?? foodKey
    }

    /// Whether the favorites key is genuine (Patch 93.4): a
    /// fresh add always has one (barcode or "source:name"); an
    /// edit has one only when the entry stored one. Editing an
    /// entry with no stored key (Quick Log entries carry none)
    /// would otherwise INVENT "Logged food:<name>", a key no
    /// search ranking ever matches — starring it fragments
    /// favorites. With no genuine key the star hides and no
    /// favorite record is written (a stale invented record is
    /// removed on save).
    private var genuineFavoriteKey: Bool {
        existingEntry?.foodKey != nil || existingEntry == nil
    }

    /// "Listed serving: 100 g" — the weight suffix is omitted when the
    /// serving unit is already grams, so it never reads "100 g · 100 g".
    /// On EDIT the rebuilt food's serving is the logged amount, so
    /// the label reads "Logged amount:" — calling it the listed
    /// serving would be wrong.
    private var listedServingText: String {
        if let existingEntry {
            return "Logged amount: \(existingEntry.servingAmount.cleanNumber) \(existingEntry.servingUnit)"
        }
        var text = "Listed serving: \(food.serving.cleanNumber) \(food.servingUnit)"
        if let weight = food.servingWeightGrams {
            if food.servingUnit != "g" {
                text += " · \(weight.cleanNumber) g"
            }
        } else {
            text += " · serving weight not listed"
        }
        return text
    }

    /// Switches the portion unit, reconverting the amount through
    /// the scale engine when the switch converts (Patch 120, Q4).
    /// Shared by the unit Menu, the Patch 197 suggestion tap, and
    /// the custom-unit save, so all three switch identically. The
    /// map is a parameter (not the computed property) because a
    /// just-saved custom unit must reconvert against the map
    /// including itself before the next render.
    private func selectUnit(_ unit: String, unitWeightsGrams: [String: Double]?) {
        // Patch 120 (Q4): Hydration-style reconversion — switching
        // to a unit that converts reconverts the amount through
        // the scale engine; an unparseable amount or a unit with
        // no scale keeps the text and switches the unit only.
        if let amount = Double(amountText.trimmingCharacters(in: .whitespacesAndNewlines)),
           let converted = reconvertedAmount(
               amount: amount,
               fromUnit: selectedUnit,
               toUnit: unit,
               serving: effectiveFood.serving,
               servingUnit: effectiveFood.servingUnit,
               servingWeightGrams: effectiveFood.servingWeightGrams,
               unitWeightsGrams: unitWeightsGrams
           ) {
            amountText = trim2String(converted)
        }
        selectedUnit = unit
    }

    /// The Patch 197 one-tap suggestion, or nil. Patch 206
    /// (F152): the suggestion fires ONLY when the record itself
    /// proves one piece per serving — the listed serving is
    /// exactly 1 of the suggested piece unit (or its plural)
    /// with a known weight. The pre-206 gate assigned the whole
    /// listed serving's grams to one piece whenever the name
    /// matched, including mass/volume servings ("1 cookie =
    /// 360 g", "1 egg = 266 g" for an egg sandwich): the app
    /// inventing a per-piece weight, which the standing rule
    /// forbids even with a confirming tap. A serving of
    /// "1 serving"/"100 g"/"2 serving" proves nothing about
    /// piece count, so those foods get the manual editor with
    /// BLANK grams instead (the user types the piece weight
    /// from the label or a scale). In practice the proven case
    /// already offers the piece in the unit menu, so the
    /// one-tap row now rarely appears — that is the honest
    /// outcome, flagged for the user's veto.
    private var householdSuggestion: (unit: String, grams: Double)? {
        // Re-edits never suggest: the reconstructed `food`
        // carries the ENTRY's stored portion weight (e.g. 84 g
        // for 3 slices), not the label's per-serving weight, so
        // a suggestion here would name the wrong grams. The
        // manual custom-unit editor stays available on edits.
        guard existingEntry == nil else { return nil }
        // Patch 295: the effective (edited) food, not the original.
        guard let weight = effectiveFood.servingWeightGrams, weight > 0, weight.isFinite else { return nil }
        guard !hasNamedHouseholdUnit(effectiveUnitWeights) else { return nil }
        guard effectiveFood.serving == 1 else { return nil }
        guard let unit = suggestedHouseholdUnit(foodName: effectiveFood.name) else { return nil }
        let servingUnit = effectiveFood.servingUnit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard servingUnit == unit || servingUnit == unit + "s" else { return nil }
        return (unit, weight)
    }

    /// Applies a custom unit (suggested or typed) for this
    /// sheet session and switches to it, reconverting the
    /// amount. Patch 206 (F181): persistence is DEFERRED to
    /// the save/log/pick decision (`persistPendingCustomUnits`
    /// in `save()`) — defining a unit and backing out, or a
    /// failed save, stores nothing. A name equal to the food's
    /// own serving unit is rejected (the scale's first branch
    /// would ignore the weight silently); the editor shows the
    /// reason. Redefining the currently selected unit
    /// reconverts the amount so the priced portion does not
    /// jump under the new weight.
    private func applyCustomUnit(name: String, grams: Double) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidCustomUnitName(trimmed), grams > 0, grams.isFinite else { return }
        guard trimmed.lowercased() != effectiveFood.servingUnit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return }
        let oldMap = effectiveUnitWeights
        var updated = storedCustomUnits
        updated = updated.filter {
            $0.key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != trimmed.lowercased()
        }
        updated[trimmed] = grams
        storedCustomUnits = updated
        var pending = pendingCustomUnits.filter {
            $0.key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != trimmed.lowercased()
        }
        pending[trimmed] = grams
        pendingCustomUnits = pending
        let freshMap = mergeUnitWeights(base: effectiveFood.unitWeightsGrams, overlay: updated)
        if selectedUnit.lowercased() == trimmed.lowercased(),
           let amount = Double(amountText.trimmingCharacters(in: .whitespacesAndNewlines)),
           let oldScale = scaleForAmount(
               amount: amount, selectedUnit: selectedUnit,
               serving: effectiveFood.serving, servingUnit: effectiveFood.servingUnit,
               servingWeightGrams: effectiveFood.servingWeightGrams,
               gramsPerUnit: gramsPerMassUnit(selectedUnit), unitWeightsGrams: oldMap
           ),
           let newPerUnit = scaleForAmount(
               amount: 1, selectedUnit: selectedUnit,
               serving: effectiveFood.serving, servingUnit: effectiveFood.servingUnit,
               servingWeightGrams: effectiveFood.servingWeightGrams,
               gramsPerUnit: gramsPerMassUnit(selectedUnit), unitWeightsGrams: freshMap
           ), newPerUnit > 0 {
            amountText = trim2String(oldScale / newPerUnit)
        } else {
            selectUnit(trimmed.lowercased(), unitWeightsGrams: freshMap)
        }
        showingCustomUnitEditor = false
        customUnitNameFocused = false
        customUnitGramsFocused = false
    }

    /// Writes this session's pending custom units to
    /// UserDefaults (Patch 206, F181). Called only after a
    /// successful save/log, or on pick — never on define.
    /// Skipped when the sheet has no genuine food key (Quick
    /// Log edits): nothing is written under an invented key.
    private func persistPendingCustomUnits() {
        guard genuineFavoriteKey else { return }
        for (name, grams) in pendingCustomUnits {
            storeCustomUnit(foodKey: effectiveFoodKey, unitName: name, grams: grams, in: .standard)
        }
        pendingCustomUnits = [:]
    }

    /// Whether the custom-unit form can save: a valid name and a
    /// positive finite grams weight.
    private var customUnitFormValid: Bool {
        guard isValidCustomUnitName(customUnitName), !customUnitNameIsServingUnit else { return false }
        // Patch 295: bounded grams (100 kg per unit is a typo).
        guard let grams = Double(customUnitGramsText.trimmingCharacters(in: .whitespacesAndNewlines)),
              grams > 0, grams.isFinite, grams <= 100_000 else { return false }
        return true
    }

    /// Whether the typed name is non-empty but reserved (a mass,
    /// volume, or "serving" name): the form shows the hint.
    private var customUnitNameIsReserved: Bool {
        let trimmed = customUnitName.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && isReservedUnitName(trimmed)
    }

    /// Whether the typed name is this food's own serving unit
    /// (Patch 206, F181): defining it would be silently dead —
    /// the scale prices the serving unit from the listed
    /// serving, never from a custom weight — so the form
    /// rejects it with a message instead.
    private var customUnitNameIsServingUnit: Bool {
        let trimmed = customUnitName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let serving = effectiveFood.servingUnit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !trimmed.isEmpty && !serving.isEmpty && trimmed == serving
    }

    /// Opens the custom-unit editor with BLANK grams (Patch
    /// 206, F152). The pre-206 prefill put the whole listed
    /// serving's weight in the field, so typing "slice" and
    /// saving stored the serving weight as one slice — an
    /// invented per-piece weight. The user types the grams in
    /// one unit from the label or a scale; nothing is proposed.
    private func openCustomUnitEditor() {
        customUnitName = ""
        customUnitGramsText = ""
        showingCustomUnitEditor = true
    }

    private func saveCustomUnitFromEditor() {
        guard customUnitFormValid,
              let grams = Double(customUnitGramsText.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
        applyCustomUnit(name: customUnitName, grams: grams)
        customUnitName = ""
        customUnitGramsText = ""
    }

    /// Patch 295: star/unstar persists immediately (the
    /// save-time reconciliation in save() stays idempotent).
    private func toggleFavorite() {
        let key = effectiveFoodKey
        if isFavorite {
            for favorite in favorites where foodKeysAreEquivalent(favorite.foodKey, key) {
                modelContext.delete(favorite)
            }
        } else {
            if !favorites.contains(where: { foodKeysAreEquivalent($0.foodKey, key) }) {
                modelContext.insert(FavoriteFood(foodKey: key))
            }
            LiveFoodCache.store(effectiveFood)
        }
        guard modelContext.platonSave() else {
            showSaveFailedAlert = true
            return
        }
        isFavorite.toggle()
    }

    /// Patch 295: delete the entry being edited; a failed
    /// save keeps the page (and the entry) in place. Patch
    /// 558 (Apple-feel #3): immediate, no confirmation —
    /// the same delete the meal list's swipe already does
    /// (Patch 533) — popping this pushed editor and offering
    /// Undo on the shared pill for five seconds. The
    /// snapshot is every stored field, captured BEFORE the
    /// delete (the Nutrition swipe snapshot exactly); Undo
    /// re-inserts those exact values, so the row returns to
    /// the same meal slot. The food itself stays in search
    /// either way. A failed save offers no pill.
    private func deleteExistingEntry() {
        guard let existingEntry else { return }
        let context = modelContext
        let name = existingEntry.foodName
        let date = existingEntry.date
        let meal = existingEntry.meal
        let brand = existingEntry.brand
        let calories = existingEntry.calories
        let protein = existingEntry.protein
        let carbs = existingEntry.carbs
        let fat = existingEntry.fat
        let fiber = existingEntry.fiber
        let sugar = existingEntry.sugar
        let sodium = existingEntry.sodium
        let servingAmount = existingEntry.servingAmount
        let servingUnit = existingEntry.servingUnit
        let servingWeightGrams = existingEntry.servingWeightGrams
        let isCustom = existingEntry.isCustom
        let foodKey = existingEntry.foodKey
        let cholesterol = existingEntry.cholesterol
        let vitaminC = existingEntry.vitaminC
        let vitaminD = existingEntry.vitaminD
        let vitaminB12 = existingEntry.vitaminB12
        let calcium = existingEntry.calcium
        let iron = existingEntry.iron
        let magnesium = existingEntry.magnesium
        let potassium = existingEntry.potassium
        let zinc = existingEntry.zinc
        let sortOrder = existingEntry.sortOrder
        modelContext.delete(existingEntry)
        guard modelContext.platonSave() else {
            showSaveFailedAlert = true
            return
        }
        dismiss()
        PlatonUndoCenter.shared.show(message: "Deleted \(name)") {
            let restored = FoodEntry(
                date: date, meal: meal, foodName: name, brand: brand,
                calories: calories, protein: protein, carbs: carbs, fat: fat,
                fiber: fiber, sugar: sugar, sodium: sodium,
                servingAmount: servingAmount, servingUnit: servingUnit,
                servingWeightGrams: servingWeightGrams, isCustom: isCustom,
                foodKey: foodKey,
                cholesterol: cholesterol, vitaminC: vitaminC,
                vitaminD: vitaminD, vitaminB12: vitaminB12,
                calcium: calcium, iron: iron,
                magnesium: magnesium, potassium: potassium,
                zinc: zinc
            )
            restored.sortOrder = sortOrder
            context.insert(restored)
            return context.platonSaveChecked()
        }
    }

    private func save() {
        // Calories/protein are required: FoodItem always carries
        // them. Carbs/fat may be unlisted: FoodEntry's schema stores
        // them non-optionally and cannot represent "not listed", so
        // an unlisted nutrient is stored as 0 in the entry only.
        // The food record itself keeps nil (see FoodItem), and the
        // row above shows "not listed" at log time. Making
        // FoodEntry.carbs/fat optional needs a schema change, which
        // is out of scope here — flagged as a seam note.
        guard let scale,
              let calories = scaledCalories, calories.isFinite,
              let protein = scaledProtein, protein.isFinite,
              let amount = Double(amountText.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
        let carbs = scaledCarbs ?? 0
        let fat = scaledFat ?? 0

        // Pick mode (Patch 93.4): hand the portion to the picker
        // callback instead of logging — no entry, no favorite
        // or last-used writes, just the callback + dismiss,
        // mirroring the queue summary's onPick path.
        if let onPick {
            // Patch 206 (F181): picking is the save decision for
            // a unit defined in this sheet, so pending units
            // persist now (the picked item also carries the
            // effective map, so pricing never depends on it).
            persistPendingCustomUnits()
            // Patch 197: the queued item carries the effective map,
            // so the queue summary prices custom units with the
            // same weights this sheet used.
            var picked = effectiveFood
            picked.unitWeightsGrams = effectiveUnitWeights
            onPick(QueuedFood(item: picked, amountText: amountText, unit: selectedUnit))
            dismiss()
            return
        }

        if let existingEntry {
            existingEntry.meal = selectedMeal
            existingEntry.foodName = food.name
            existingEntry.brand = food.brand
            existingEntry.calories = calories
            existingEntry.protein = protein
            existingEntry.carbs = carbs
            existingEntry.fat = fat
            existingEntry.fiber = effectiveFood.fiber.map { $0 * scale }
            existingEntry.sugar = effectiveFood.sugar.map { $0 * scale }
            existingEntry.sodium = effectiveFood.sodium.map { $0 * scale }
            existingEntry.cholesterol = effectiveFood.cholesterol.map { $0 * scale }
            existingEntry.vitaminC = effectiveFood.vitaminC.map { $0 * scale }
            existingEntry.vitaminD = effectiveFood.vitaminD.map { $0 * scale }
            existingEntry.vitaminB12 = effectiveFood.vitaminB12.map { $0 * scale }
            existingEntry.calcium = effectiveFood.calcium.map { $0 * scale }
            existingEntry.iron = effectiveFood.iron.map { $0 * scale }
            existingEntry.magnesium = effectiveFood.magnesium.map { $0 * scale }
            existingEntry.potassium = effectiveFood.potassium.map { $0 * scale }
            existingEntry.zinc = effectiveFood.zinc.map { $0 * scale }
            // Patch 206 (F182): when no catalogue row backs this
            // entry (a saved-meal relog), the stored grams are
            // the PORTION's grams, and an amount edit must move
            // them proportionally or every later snapshot prices
            // the old portion. With a catalogue row the stored
            // weight stays the listed serving's, as before.
            let oldAmount = existingEntry.servingAmount
            let oldGrams = existingEntry.servingWeightGrams
            existingEntry.servingAmount = amount
            existingEntry.servingUnit = selectedUnit
            // The stored serving weight is per ORIGINAL listed
            // serving (from the rebuilt food), never the
            // per-logged-unit weight `effectiveFood` scales with.
            if let oldGrams, oldAmount > 0,
               existingEntry.foodKey.flatMap({ FoodDatabase.lookupByFoodKey($0) }) == nil {
                existingEntry.servingWeightGrams = oldGrams * scale / oldAmount
            } else {
                existingEntry.servingWeightGrams = food.servingWeightGrams
            }
            // Never overwrite a missing stored key with the
            // invented fallback (Patch 93.4): no stable key
            // stays no key.
            if genuineFavoriteKey {
                existingEntry.foodKey = effectiveFoodKey
            }
        } else {
            let entry = FoodEntry(
                date: date, meal: selectedMeal, foodName: effectiveFood.name, brand: effectiveFood.brand,
                calories: calories, protein: protein, carbs: carbs, fat: fat,
                fiber: effectiveFood.fiber.map { $0 * scale },
                sugar: effectiveFood.sugar.map { $0 * scale },
                sodium: effectiveFood.sodium.map { $0 * scale },
                servingAmount: amount, servingUnit: selectedUnit,
                servingWeightGrams: effectiveFood.servingWeightGrams,
                foodKey: foodKey,
                cholesterol: effectiveFood.cholesterol.map { $0 * scale },
                vitaminC: effectiveFood.vitaminC.map { $0 * scale },
                vitaminD: effectiveFood.vitaminD.map { $0 * scale },
                vitaminB12: effectiveFood.vitaminB12.map { $0 * scale },
                calcium: effectiveFood.calcium.map { $0 * scale },
                iron: effectiveFood.iron.map { $0 * scale },
                magnesium: effectiveFood.magnesium.map { $0 * scale },
                potassium: effectiveFood.potassium.map { $0 * scale },
                zinc: effectiveFood.zinc.map { $0 * scale }
            )
            modelContext.insert(entry)
        }

        let key = effectiveFoodKey
        // Patch 206 (F180): legacy/padded favorite records count
        // as this food's star; un-starring removes every
        // equivalent record so no ghost star survives.
        let equivalentFavorites = favorites.filter { foodKeysAreEquivalent($0.foodKey, key) }
        let alreadyFavorite = !equivalentFavorites.isEmpty
        if genuineFavoriteKey {
            if isFavorite && !alreadyFavorite {
                modelContext.insert(FavoriteFood(foodKey: canonicalFoodKey(key)))
            } else if !isFavorite {
                for record in equivalentFavorites { modelContext.delete(record) }
            }
        } else if let record = favorites.first(where: { $0.foodKey == key }) {
            // Stale invented record (written before the Patch
            // 93.4 guard): it matches no searchable food, so
            // saving removes it instead of preserving it.
            modelContext.delete(record)
        }

        // Patch 150 (F102): the save gates everything after it.
        // A failed save records no last-used serving (no phantom
        // portion prefill), fires no `onLogged()`, and does not
        // dismiss — the sheet stays open on the same values, so
        // a failed log never reads as a successful one. What
        // counts as a failure is unchanged: `platonSave()` only
        // reports whether `save()` threw.
        guard modelContext.platonSave() else {
            showSaveFailedAlert = true
            return
        }
        // Patch 206 (F181): units defined in this sheet persist
        // only now that the log/edit actually saved.
        persistPendingCustomUnits()
        // Remember this amount/unit for this foodKey only after the
        // log above, so a cancelled sheet never writes history and
        // a future add prefills the amount actually used.
        storeLastUsedServing(foodKey: key, serving: LastUsedServing(amount: amount, unit: selectedUnit), in: .standard)
        // Patch 99: a fresh single add from the search sheet
        // returns to the Nutrition tab instead of staying in
        // the search. Edits and pick-mode saves keep the plain
        // pop (the onPick branch above already returned).
        if existingEntry == nil, onPick == nil, let onLogged {
            onLogged(selectedMeal)
        } else {
            dismiss()
        }
    }
}

/// Patch 150 (F102): the ONE save path for the food-logging
/// surfaces in this file, `FoodSearchView.swift`, and
/// `NutritionView.swift`. Returns `true` only when `save()`
/// succeeds; callers gate every success-only follow-on on it
/// (last-used serving writes, dismissals, `onLogged()`), so a
/// failed save never reads as a success.
///
/// Patch 206 (F153): a failed save now ROLLS THE CONTEXT BACK
/// before returning false. Every caller inserts/mutates first
/// and saves second; without the rollback the pending insert
/// or edit stayed in the context, so a retry duplicated the
/// entry and backing out still left the mutation to be saved
/// by the next unrelated save. Rollback discards the pending
/// insert/edit/delete whole — retry starts clean, back-out
/// discards. It is context-wide by SwiftData's design: any
/// other unsaved change in the same context is discarded too.
/// That is safe here because these surfaces save immediately
/// after mutating and nothing else holds pending changes
/// across them (flagged for veto). Shared on purpose, like
/// `KeyboardOverlapReader` below: internal, never private —
/// the other two files call it, and a private helper here
/// would be invisible there. No new file, so no project
/// regeneration.
extension Notification.Name {
    /// Patch 265: a checked save failed somewhere without its
    /// own message surface; MainTabView shows the plain alert.
    static let platonSaveFailed = Notification.Name("platon.saveFailed")
}

extension ModelContext {
    func platonSave() -> Bool {
        do {
            try save()
            return true
        } catch {
            rollback()
            return false
        }
    }

    /// Patch 265 (sweep P1-13): every formerly unchecked
    /// `try? save()` goes through here — same checked save +
    /// rollback as `platonSave()`, plus a plain user-visible
    /// alert via MainTabView when it fails. Surfaces with
    /// their own failure message keep calling `platonSave()`
    /// so the user never sees two messages for one failure.
    @discardableResult
    func platonSaveChecked() -> Bool {
        let saved = platonSave()
        if !saved {
            NotificationCenter.default.post(name: .platonSaveFailed, object: nil)
        }
        return saved
    }
}

/// Patch 104.1: reports how much of the hosting page the
/// on-screen keyboard covers, via UIKit's
/// `UIKeyboardLayoutGuide` — maintained by Auto Layout, so
/// there is no notification to miss, no frame to measure, and
/// no coordinate space to assume. Patch 104's notification +
/// PreferenceKey mechanism computed
/// zero on-device (Dec 6, 2026: fresh b66f959 install, no pills
/// on either screen) and is gone from both files; this ONE
/// helper serves both. Patch 104.3: it also reports whether
/// the keyboard is up at all, from the guide's own frame —
/// the hosting container shrinks to the keyboard's top edge
/// as the keyboard appears, so the steady-state overlap is
/// zero by construction and cannot gate visibility. Shared on
/// purpose: internal, never private — `FoodSearchView` uses
/// the same type, and a private type here would be invisible
/// there. No new file, so no project regeneration.
struct KeyboardOverlapReader: UIViewRepresentable {
    /// The keyboard's overlap with the hosting view, in points;
    /// 0 when the keyboard is down or a hardware keyboard is
    /// attached.
    @Binding var overlap: CGFloat
    /// Whether the on-screen keyboard is up. Patch 237:
    /// driven by keyboardWillShow/Hide notifications, NOT the
    /// guide's frame — Patch 229's safe-area test still read
    /// "up" idle on the Add sheet (user screenshot Dec 14,
    /// 2026 6:47 PM). This drives the floating pills'
    /// visibility, not the overlap.
    @Binding var isKeyboardUp: Bool

    func makeUIView(context: Context) -> KeyboardOverlapView {
        let view = KeyboardOverlapView()
        view.onKeyboardChange = { height, keyboardUp in
            // `layoutSubviews` runs inside the layout pass:
            // hop to the next runloop turn before writing the
            // bindings, so SwiftUI never sees state change
            // mid-update. The guards inside the view already
            // dedupe repeat reports.
            let overlapBinding = _overlap
            let keyboardUpBinding = _isKeyboardUp
            DispatchQueue.main.async {
                if overlapBinding.wrappedValue != height {
                    overlapBinding.wrappedValue = height
                }
                if keyboardUpBinding.wrappedValue != keyboardUp {
                    keyboardUpBinding.wrappedValue = keyboardUp
                }
            }
        }
        return view
    }

    func updateUIView(_ uiView: KeyboardOverlapView, context: Context) {}
}

/// Patch 419 (speed list #1): keyboard-height isolation.
/// The overlap height changes on every keyboard animation
/// frame; when the page itself owned it as `@State`, the
/// whole sheet (search rows, meal rows, ~100 views)
/// re-rendered per frame — the likeliest remaining
/// "logging feels slow". This modifier owns the height;
/// only the floating pill layer re-renders as it ramps.
/// The page keeps the `isKeyboardUp` bool (one change per
/// show/hide, and page layout legitimately reads it).
/// Same pattern as the live workout's Done pill layer.
struct KeyboardFloatingModifier<Floating: View>: ViewModifier {
    @Binding var isKeyboardUp: Bool
    @ViewBuilder var floating: (CGFloat) -> Floating
    @State private var overlap: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .background(KeyboardOverlapReader(overlap: $overlap, isKeyboardUp: $isKeyboardUp))
            .overlay(alignment: .bottom) {
                floating(overlap > 0.5 ? overlap : 0)
            }
    }
}

extension View {
    /// Floating pill(s) above the keyboard, lift-isolated
    /// (see `KeyboardFloatingModifier`). The closure gets
    /// the lift in points (0.5pt threshold applied).
    func keyboardFloating<Floating: View>(
        isKeyboardUp: Binding<Bool>,
        @ViewBuilder floating: @escaping (CGFloat) -> Floating
    ) -> some View {
        modifier(KeyboardFloatingModifier(isKeyboardUp: isKeyboardUp, floating: floating))
    }

    /// Patch 453: the search-surface Done pill as one shared
    /// modifier (Patch 443 audit: six search fields had no
    /// Done pill at all — workout pickers, beverage search,
    /// exercise picker/browser/add). Owns its keyboard-up
    /// state, floats trailing above the keyboard like the
    /// food-search pill, and resigns first responder (search
    /// fields expose no focus binding). `footerClearance`
    /// lifts it over a bottom action footer when one shows.
    /// Search surfaces get Done only (Patch 91.7 pill rule).
    /// Patch 599: `footerOutside` marks a call site that
    /// sits INSIDE its page's footer `safeAreaInset` (the
    /// footer is outside this modifier), so the reserve
    /// padding below cannot lift the footer itself.
    /// `reservesScrollRoom: false` keeps the pill but
    /// reserves no room (exercise progress, deferred —
    /// see that call site).
    func platonSearchDonePill(footerClearance: CGFloat = 0,
                              footerOutside: Bool = false,
                              reservesScrollRoom: Bool = true) -> some View {
        modifier(PlatonSearchDonePillModifier(footerClearance: footerClearance,
                                              footerOutside: footerOutside,
                                              reservesScrollRoom: reservesScrollRoom))
    }
}

/// Patch 453: see `platonSearchDonePill`. Patch 557: the
/// lift tracks the keyboard guide 1:1 with no added
/// animation (Patch 257) and no cross-fade (Patch 364).
struct PlatonSearchDonePillModifier: ViewModifier {
    var footerClearance: CGFloat = 0
    /// Patch 599: true when this modifier is applied
    /// inside the page's footer `safeAreaInset`. The
    /// reserve/offset maths deliberately does NOT branch
    /// on it: a `safeAreaInset` expands the safe area
    /// without shrinking the content frame or the
    /// overlay's alignment (that is exactly why the
    /// Patch 595 clear inset failed on scroll content),
    /// so the pill still sits `footerClearance` above
    /// the frame's bottom edge and the reserve must
    /// still span footer + pill. The flag records the
    /// placement contract at the call site; moving the
    /// modifier inside is what stops the reserve
    /// padding from lifting the footer.
    var footerOutside: Bool = false
    /// Patch 599: false = pill only, no reserve padding.
    var reservesScrollRoom: Bool = true
    @State private var isKeyboardUp = false
    /// Patch 595: the keyboard's overlap with this
    /// surface, owned here (not only inside
    /// `keyboardFloating`) so the reserve below
    /// (Patch 599 frame padding) can include it. In a host that shrinks to the
    /// keyboard top the overlap reads ~0 and nothing
    /// changes; in a sheet that ignores the keyboard
    /// safe area to keep its frame (Patch 527: swap /
    /// Select exercise / day picker) the list ran
    /// behind the keyboard and Patch 580's fixed 56pt
    /// inset left the last rows trapped under the
    /// keys + pill (Dec 28 video).
    @State private var keyboardOverlap: CGFloat = 0

    func body(content: Content) -> some View {
        content
            // Patch 580: reserve the pill's height while
            // the keyboard is up, so the last row rests
            // clear instead of sitting untappable under
            // the floating Done pill. Patch 595 made the
            // reserve the whole covered stack — keyboard
            // overlap (527 sheets) + any bottom footer
            // the pill clears + the pill itself (44 + 12
            // gap) — but as a clear `safeAreaInset`. On
            // scroll content that only becomes a
            // scroll-content inset: the viewport still
            // runs under the pill and a short list's last
            // row stays trapped under it (Dec 28 video:
            // Add beverage / Add to Snacks / Lunch).
            // Patch 599: the same heights as real bottom
            // frame padding, so the content frame itself
            // ends at the pill's top edge. The reader and
            // pill overlay stay OUTSIDE the padding, so
            // the pill's placement is unchanged, and
            // keyboard-down padding is 0 — layout
            // identical. Reserve is the exact 56
            // (44 pill + 12 gap); at the largest capped
            // text size the pill reaches ~48 and the gap
            // narrows to ~8, still clear. The padding
            // animates on the keyboard-up flip only
            // (overlap steps ride the keyboard guide
            // unanimated, Patch 557); Reduce Motion cuts
            // it, read at access time like `PlatonMotion`.
            .padding(.bottom, reservesScrollRoom && isKeyboardUp
                ? keyboardOverlap + footerClearance + 56
                : 0)
            .animation(UIAccessibility.isReduceMotionEnabled
                ? nil
                : .easeInOut(duration: 0.25), value: isKeyboardUp)
            .background(KeyboardOverlapReader(
                overlap: $keyboardOverlap,
                isKeyboardUp: $isKeyboardUp))
            .overlay(alignment: .bottom) {
                if isKeyboardUp {
                    PlatonDonePill {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                    .padding(.trailing, PlatonLayout.margin)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .offset(y: -((keyboardOverlap > 0.5 ? keyboardOverlap : 0) + 12 + footerClearance))
                    .transition(.identity)
                }
            }
    }
}

/// The UIKit half of `KeyboardOverlapReader`: a clear,
/// untappable view that fills its SwiftUI host (placed in
/// `.background`, so its frame IS the page frame). A measure
/// view is pinned between the keyboard guide's top anchor and
/// this view's bottom anchor, so its height IS the keyboard's
/// overlap with the page: 0 when the keyboard is down (the
/// guide collapses to the bottom edge) or a hardware keyboard
/// is attached, and the guide's frame is the intersection with
/// this view, so the height can never go negative. Split,
/// floating, and undocked keyboards and rotation are tracked
/// by the guide itself. `layoutSubviews` fires on every
/// animation step while the keyboard moves, so the reported
/// height ramps with the keyboard; callers apply it directly
/// with no added animation (Patch 557 — re-animating each
/// step made pills lag the keyboard). Requires iOS 15+;
/// the app targets iOS 17.
/// Patch 104.3: the view ALSO reports whether the keyboard is
/// up, from the guide's own frame height — the container
/// shrinks to the keyboard's top edge as the keyboard appears
/// (device diagnosis, Dec 6, 2026: 804pt tall mid-animation,
/// 491pt settled, ending at the keyboard's top edge), so the
/// overlap ramps to zero while the guide's frame stays
/// non-empty (347pt), and the overlap alone cannot gate
/// visibility.
final class KeyboardOverlapView: UIView {
    var onKeyboardChange: ((CGFloat, Bool) -> Void)?

    private let measureView = UIView()
    private var lastReportedHeight: CGFloat = -1
    private var lastReportedKeyboardUp = false
    /// Patch 237: notification-driven keyboard state, the
    /// single source of truth for pill visibility. Starts
    /// false; only a real keyboardWillShow (with an end frame
    /// taller than the bottom safe area, so a hardware
    /// keyboard's shortcut bar alone does not count) sets it,
    /// keyboardWillHide clears it. The guide frame is no
    /// longer consulted for visibility at all.
    private var keyboardIsUp = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        measureView.backgroundColor = .clear
        measureView.isUserInteractionEnabled = false
        measureView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(measureView)
        NSLayoutConstraint.activate([
            measureView.topAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
            measureView.bottomAnchor.constraint(equalTo: bottomAnchor),
            measureView.leadingAnchor.constraint(equalTo: leadingAnchor),
            measureView.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        // Patch 218 (user screenshot, Dec 13, 2026): the Done
        // pill stuck visible with the keyboard down, tapping
        // it doing nothing — the F8 stuck gate. The guide
        // only reports from `layoutSubviews`, and when the
        // keyboard dismisses while this view is covered or
        // out of the window, no layout pass fires on return,
        // so `isKeyboardUp` stays true forever. The hide
        // notification is the reliable reset: it fires
        // regardless of this view's place in the hierarchy.
        // (Patch 104 dropped notifications for FRAME
        // measurement, which computed zero on-device; this
        // uses the hide event only as a gate reset, no frame
        // math.) Re-reporting on window attach covers the
        // covered-page return path the same way.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardWillHide),
            name: UIResponder.keyboardWillHideNotification,
            object: nil
        )
        // Patch 237: show is the other half of the gate.
        // keyboardWillChangeFrame covers split/floating/
        // undocked transitions and frame changes while up.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardWillShowOrChangeFrame(_:)),
            name: UIResponder.keyboardWillShowNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(keyboardWillShowOrChangeFrame(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func keyboardWillShowOrChangeFrame(_ notification: Notification) {
        // Only a software keyboard counts: its end frame is
        // far taller than the bottom safe area. A hardware
        // keyboard reports a short accessory frame; the pill
        // would float over nothing.
        let endFrame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
        let safeBottom = window?.safeAreaInsets.bottom ?? safeAreaInsets.bottom
        // On-screen check: keyboardWillChangeFrame also fires
        // while hiding, with the end frame parked below the
        // screen at full keyboard height — height alone would
        // re-raise the gate after keyboardWillHide cleared it.
        let screenHeight = window?.bounds.height ?? UIScreen.main.bounds.height
        let onScreen = (endFrame?.minY ?? screenHeight) < screenHeight - 0.5
        let up = onScreen && (endFrame?.height ?? 0) > safeBottom + 0.5
        guard up != keyboardIsUp else { return }
        keyboardIsUp = up
        lastReportedKeyboardUp = up
        onKeyboardChange?(lastReportedHeight < 0 ? 0 : lastReportedHeight, up)
    }

    @objc private func keyboardWillHide() {
        keyboardIsUp = false
        guard lastReportedHeight != 0 || lastReportedKeyboardUp else { return }
        lastReportedHeight = 0
        lastReportedKeyboardUp = false
        onKeyboardChange?(0, false)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        // Force a fresh report on (re)attach: the dedupe
        // guards would otherwise swallow the correction if
        // the state changed while detached.
        lastReportedHeight = -1
        setNeedsLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Patch 257: clamp the reported overlap to the keyboard
        // guide's own height. On keyboard show the measure view
        // transiently reports far more than the keyboard covers
        // (user video Dec 15, 2026: floating Save button inserted
        // ~613pt up, then floated down to the real ~326pt lift
        // over the Nutrition facts rows — the surviving ghost
        // after Patches 252/256). The overlap can never exceed
        // the keyboard's height, so the guide height is a hard
        // cap; in flows where the container shrinks to the
        // keyboard's top edge the real overlap is below the cap
        // and passes through unchanged.
        let guideHeight = keyboardLayoutGuide.layoutFrame.height
        let height = keyboardIsUp ? min(measureView.frame.height, guideHeight) : measureView.frame.height
        // Patch 237: keyboard-up comes from show/hide
        // notifications only (see `keyboardIsUp`). The guide
        // frame tests of Patches 104.3/229 both read "up"
        // idle in a sheet — the reader view's safe area is
        // not the window's, so the comparison never held.
        // Layout still reports the overlap height for lift.
        let keyboardUp = keyboardIsUp
        guard height != lastReportedHeight || keyboardUp != lastReportedKeyboardUp else { return }
        lastReportedHeight = height
        lastReportedKeyboardUp = keyboardUp
        onKeyboardChange?(height, keyboardUp)
    }
}

// MARK: - Pure helpers (unit-tested in NutritionHydrationTests.swift)

/// The favorites key for a food (UN-2i): a non-empty barcode
/// when present, else "source:name" — exactly
/// `FoodItem.foodKey`. An EMPTY barcode counts as absent, the
/// edge the previous `??` formula missed (an empty string is
/// non-nil, so it became the key and never matched the stored
/// favorite). Patch 206 (F180): barcodes are canonicalized
/// (padding-insensitive) and a branded custom food keys as
/// "Custom food:<name>|<brand>" so same-name customs stop
/// sharing one star/unit/last-used record. Whitespace-only
/// barcodes are not trimmed here, matching `FoodItem.foodKey`
/// verbatim.
func addFoodFavoriteKey(barcode: String?, source: String, name: String, brand: String? = nil) -> String {
    if let barcode, !barcode.isEmpty { return canonicalFoodKey(barcode) }
    if source == "Custom food",
       let brand = brand?.trimmingCharacters(in: .whitespacesAndNewlines), !brand.isEmpty {
        return "Custom food:\(name)|\(brand)"
    }
    return "\(source):\(name)"
}

/// Grams in one unit of a mass unit, or nil for any other unit.
/// The single source for mass-unit weights: Add Food scaling,
/// edit normalisation, and the one-tap quick log in
/// FoodSearchView all resolve through it.
func gramsPerMassUnit(_ unit: String) -> Double? {
    switch unit {
    // Patch 295: database aliases — "gr"/"gm" rows are grams
    // and "oza" rows (7,916, mostly drinks) are ounces by
    // weight; both were non-convertible before.
    case "g", "gr", "gm": return 1
    case "oz", "oza": return 28.3495
    case "lb": return 453.592
    case "kg": return 1000
    default: return nil
    }
}

/// Full-precision editable text for a stored amount: whole
/// numbers print without a decimal part, anything else prints
/// with Swift's shortest round-tripping form, so parsing the
/// text back yields the stored Double exactly. Display labels
/// still use `cleanNumber`; this is only for fields that are
/// parsed back (amount prefill).
func exactNumberText(_ value: Double) -> String {
    guard value.isFinite else { return "" }
    if let whole = Int(exactly: value) { return String(whole) }
    return String(value)
}

/// The amount/unit last used for one foodKey, persisted after a
/// successful log only. Never guessed: no history means no
/// prefill beyond the listed serving, and an invalid stored
/// record is ignored on read.
struct LastUsedServing: Codable, Equatable {
    var amount: Double
    var unit: String
}

/// EXPORT CONTRACT (Patch 206, F183 — stable for the Export
/// All worker): UserDefaults key `platon.lastUsedAmounts.v1`,
/// JSON object `{ foodKey: { "amount": Double, "unit": String } }`
/// where foodKey is the canonical key (see `canonicalFoodKey`;
/// legacy padded/brand-less spellings may also appear and are
/// read-compatibly equivalent). Do not rename or reshape
/// without updating export/import together.
private let lastUsedAmountsDefaultsKey = "platon.lastUsedAmounts.v1"

/// Decodes the stored last-used map, dropping invalid records
/// (non-positive/non-finite amount, blank unit) instead of
/// prefilling from them.
func decodeLastUsedAmounts(_ data: Data?) -> [String: LastUsedServing] {
    guard let data,
          let decoded = try? JSONDecoder().decode([String: LastUsedServing].self, from: data)
    else { return [:] }
    return decoded.filter {
        $0.value.amount > 0 && $0.value.amount.isFinite
            && !$0.value.unit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

func loadLastUsedAmounts(from defaults: UserDefaults) -> [String: LastUsedServing] {
    decodeLastUsedAmounts(defaults.data(forKey: lastUsedAmountsDefaultsKey))
}

func loadLastUsedServing(foodKey: String, from defaults: UserDefaults) -> LastUsedServing? {
    // Patch 206 (F180): equivalent spellings (barcode padding,
    // legacy custom key) resolve, best first.
    let stored = loadLastUsedAmounts(from: defaults)
    for key in equivalentStoredKeys(for: foodKey, in: stored.keys) {
        if let serving = stored[key] { return serving }
    }
    return nil
}

/// Stores one last-used record, leaving the rest of the map
/// untouched. Invalid records are never written.
func storeLastUsedServing(foodKey: String, serving: LastUsedServing, in defaults: UserDefaults) {
    guard serving.amount > 0, serving.amount.isFinite,
          !serving.unit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return }
    var stored = loadLastUsedAmounts(from: defaults)
    // Patch 206 (F180): write the canonical key and drop
    // barcode-padding spellings of it (merged by the write).
    // A legacy custom name-only record is KEPT: another
    // same-name custom food may still read it.
    let canonical = canonicalFoodKey(foodKey)
    for key in equivalentStoredKeys(for: foodKey, in: stored.keys)
    where key != canonical && legacyCustomName(of: canonical) != key {
        stored.removeValue(forKey: key)
    }
    stored[canonical] = serving
    if let data = try? JSONEncoder().encode(stored) {
        defaults.set(data, forKey: lastUsedAmountsDefaultsKey)
    }
}

// MARK: - Patch 197: per-food custom units ("slice" and friends)

/// On-device custom household units, keyed by foodKey (the same
/// key favorites use), each mapping a unit name to the grams in
/// ONE unit. Never written to the bundled database; never a
/// migration. Every number is a weight the user typed or
/// confirmed for a serving the record proved is one piece
/// (Patch 206, F152).
///
/// EXPORT CONTRACT (Patch 206, F183 — stable for the Export
/// All worker): UserDefaults key `platon.customFoodUnits.v1`,
/// JSON object `{ foodKey: { unitName: gramsPerUnit } }` where
/// foodKey is the canonical key (see `canonicalFoodKey`;
/// legacy padded/brand-less spellings may also appear and are
/// read-compatibly equivalent). Do not rename or reshape
/// without updating export/import together.
private let customFoodUnitsDefaultsKey = "platon.customFoodUnits.v1"

/// Unit names that may never be defined as custom units: the
/// mass units, the volume units, and "serving" itself, whose
/// meanings the scale engine already owns. Defining one would
/// shadow a conversion branch.
func isReservedUnitName(_ name: String) -> Bool {
    ["g", "gr", "gm", "oz", "oza", "lb", "kg", "ml", "l", "fl oz", "cup", "cups", "tbsp", "tsp", "serving"]
        .contains(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
}

/// Whether a name may be saved as a custom unit: non-empty after
/// trimming, and not reserved.
func isValidCustomUnitName(_ name: String) -> Bool {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    return !trimmed.isEmpty && !isReservedUnitName(trimmed)
}

/// Decodes the stored custom-units map, dropping invalid records
/// (blank food keys, blank/reserved names, non-positive or
/// non-finite grams) instead of offering them.
func decodeCustomFoodUnits(_ data: Data?) -> [String: [String: Double]] {
    guard let data,
          let decoded = try? JSONDecoder().decode([String: [String: Double]].self, from: data)
    else { return [:] }
    var cleaned: [String: [String: Double]] = [:]
    for (foodKey, units) in decoded where !foodKey.isEmpty {
        let valid = units.filter { pair in
            isValidCustomUnitName(pair.key) && pair.value > 0 && pair.value.isFinite
        }
        if !valid.isEmpty { cleaned[foodKey] = valid }
    }
    return cleaned
}

/// Patch 206 (W2-16): decode cache for the standard defaults.
/// `effectiveUnitWeights` runs per row per render (queue
/// summary, saved-meal editor); decoding the whole map each
/// time was pure waste. The cache keys on the stored BYTES:
/// any write (ours or an import's) changes them and the next
/// load re-decodes, so it can never serve stale units.
/// Non-standard suites (tests) bypass it. Lock-guarded: queue
/// pricing can run off the main actor. The persisted format
/// is unchanged (F183).
private final class CustomFoodUnitsDecodeCache: @unchecked Sendable {
    static let shared = CustomFoodUnitsDecodeCache()
    private let lock = NSLock()
    private var stamp: Data?
    private var decoded: [String: [String: Double]] = [:]

    func units(for data: Data?) -> [String: [String: Double]] {
        lock.lock()
        defer { lock.unlock() }
        if stamp == data { return decoded }
        let fresh = decodeCustomFoodUnits(data)
        stamp = data
        decoded = fresh
        return fresh
    }
}

func loadCustomFoodUnits(from defaults: UserDefaults) -> [String: [String: Double]] {
    let data = defaults.data(forKey: customFoodUnitsDefaultsKey)
    guard defaults === UserDefaults.standard else {
        return decodeCustomFoodUnits(data)
    }
    return CustomFoodUnitsDecodeCache.shared.units(for: data)
}

/// The stored custom units for one foodKey, keyed by unit name as
/// the user typed it (matching is case-insensitive everywhere the
/// map is consumed, and menus display household names lowercased,
/// like every other household unit).
func loadCustomUnits(foodKey: String, from defaults: UserDefaults) -> [String: Double] {
    // Patch 206 (F180): merge every equivalent spelling (best
    // first wins per unit name, case-insensitively) so units
    // stored under a padded barcode or the legacy custom key
    // are never orphaned by the canonical key.
    let stored = loadCustomFoodUnits(from: defaults)
    var merged: [String: Double] = [:]
    for key in equivalentStoredKeys(for: foodKey, in: stored.keys) {
        for (name, grams) in stored[key] ?? [:]
        where !merged.keys.contains(where: { $0.lowercased() == name.lowercased() }) {
            merged[name] = grams
        }
    }
    return merged
}

/// Merges stored custom units over a food's database map. Stored
/// units win on a case-insensitive name collision: the user
/// explicitly confirmed or typed that weight for that food.
/// Returns nil when the merged map is empty, preserving the "no
/// map" meaning callers rely on.
func mergeUnitWeights(base: [String: Double]?, overlay: [String: Double]) -> [String: Double]? {
    var merged = base ?? [:]
    for (name, grams) in overlay {
        let wanted = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        merged = merged.filter {
            $0.key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != wanted
        }
        merged[name] = grams
    }
    return merged.isEmpty ? nil : merged
}

/// The effective per-unit map for one food: its database map
/// merged with the user's stored custom units for its foodKey.
/// The single merge point for menus, scaling, reconversion, and
/// history re-weighing. A nil/blank foodKey returns the base map
/// unchanged (nothing stored can key to it).
func effectiveUnitWeights(base: [String: Double]?, foodKey: String?, from defaults: UserDefaults = .standard) -> [String: Double]? {
    guard let foodKey, !foodKey.isEmpty else { return base }
    return mergeUnitWeights(base: base, overlay: loadCustomUnits(foodKey: foodKey, from: defaults))
}

/// Stores one custom unit for a food, leaving the rest of the map
/// untouched. Invalid records are never written.
func storeCustomUnit(foodKey: String, unitName: String, grams: Double, in defaults: UserDefaults) {
    let name = unitName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !foodKey.isEmpty, isValidCustomUnitName(name), grams > 0, grams.isFinite else { return }
    var stored = loadCustomFoodUnits(from: defaults)
    // Patch 206 (F180): consolidate equivalent spellings into
    // the canonical key on write (their units merge in, so
    // nothing is lost), except a legacy custom name-only
    // record, which another same-name custom may still read.
    let canonical = canonicalFoodKey(foodKey)
    var units = loadCustomUnits(foodKey: foodKey, from: defaults)
    for key in equivalentStoredKeys(for: foodKey, in: stored.keys)
    where key != canonical && legacyCustomName(of: canonical) != key {
        stored.removeValue(forKey: key)
    }
    units = units.filter {
        $0.key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != name.lowercased()
    }
    units[name] = grams
    stored[canonical] = units
    if let data = try? JSONEncoder().encode(stored) {
        defaults.set(data, forKey: customFoodUnitsDefaultsKey)
    }
}

// MARK: - Patch 197: suggest-and-confirm household names

/// Whole-word allowlist: words in a food's name suggesting the
/// food IS one countable piece per serving, and the unit name to
/// suggest. Whole-word matching only ("eggplant" never matches
/// "egg"; "breaded" never matches "bread"). Short on purpose:
/// when in doubt, no suggestion — the "serving" unit covers it.
private let suggestedHouseholdUnitWords: [(words: Set<String>, unit: String)] = [
    (["bread", "breads"], "slice"),
    (["tortilla", "tortillas"], "tortilla"),
    (["bagel", "bagels"], "bagel"),
    (["cookie", "cookies"], "cookie"),
    (["muffin", "muffins"], "muffin"),
    (["egg", "eggs"], "egg"),
    (["pita", "pitas"], "pita"),
]

/// Whole words that veto a suggestion outright, because the food
/// is many pieces per serving (the cracker trap: 1 serving of
/// crackers is ~15 crackers, so "1 cracker = 30 g" would mis-log
/// 15x), the piece count per serving is unknowable (rolls,
/// sliced/piled pieces, liquid egg whites, substitutes), or the
/// name is a compound dish (Patch 206, F152).
private let householdSuggestionExclusions: Set<String> = [
    // Patch 206 (F152): compound dishes whose name contains an
    // allowlisted word but which are not one piece — egg
    // noodles / fried rice / a sausage-egg sandwich, bread-and-
    // butter pickles, cookie dough/butter, and kin.
    "noodle", "noodles", "pasta", "fried", "rice",
    "sandwich", "sandwiches", "pickle", "pickles",
    "dough", "butter", "salad", "soup", "sauce", "spread",
    "mix", "flour", "batter", "coating", "breaded", "stuffed",
    "cracker", "crackers", "chip", "chips", "crisps",
    "cereal", "granola", "popcorn",
    "crumb", "crumbs", "breadcrumb", "breadcrumbs",
    "crouton", "croutons", "stuffing", "pudding",
    "slice", "slices", "sliced",
    "pretzel", "pretzels",
    "nugget", "nuggets", "tender", "tenders",
    "wing", "wings", "strip", "strips",
    "roll", "rolls", "bun", "buns", "bar", "bars",
    "cake", "cakes",
    "white", "whites", "yolk", "yolks",
    "substitute", "substitutes",
]

/// The household unit name to suggest for a food name, or nil.
/// Exclusions win over the allowlist ("bread pudding" never
/// suggests "slice"; "egg roll" never suggests "egg"). Nothing
/// here records anything: the suggestion becomes data only when
/// the user taps it.
func suggestedHouseholdUnit(foodName: String) -> String? {
    let words = foodName
        .lowercased()
        .components(separatedBy: CharacterSet.alphanumerics.inverted)
        .filter { !$0.isEmpty }
    guard !words.isEmpty else { return nil }
    let wordSet = Set(words)
    guard wordSet.isDisjoint(with: householdSuggestionExclusions) else { return nil }
    for entry in suggestedHouseholdUnitWords where !wordSet.isDisjoint(with: entry.words) {
        return entry.unit
    }
    return nil
}

/// Whether a per-unit map already names a household unit (any key
/// that is not a mass unit, not a volume unit, and not
/// "serving"). A food that already carries one never gets a
/// suggestion: the menu already offers the piece.
func hasNamedHouseholdUnit(_ unitWeightsGrams: [String: Double]?) -> Bool {
    guard let unitWeightsGrams else { return false }
    for key in unitWeightsGrams.keys {
        let unit = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !unit.isEmpty, gramsPerMassUnit(unit) == nil, mlPerVolumeUnit(unit) == nil, unit != "serving" {
            return true
        }
    }
    return false
}

/// Amount/unit prefill for Add Food, in priority order: the entry
/// being edited, then the last-used amount for the food, then the
/// food's listed serving. A last-used unit outside the picker's
/// units is ignored (the picker could not show it). A zero or
/// non-finite listed serving prefills blank, never a placeholder
/// that parses to nothing. All amounts use `exactNumberText`,
/// never a rounded display format.
func prefillAmountAndUnit(
    serving: Double,
    servingUnit: String,
    existingAmount: Double?,
    existingUnit: String?,
    lastUsed: LastUsedServing?,
    allowedUnits: [String]
) -> (amountText: String, unit: String) {
    if let existingAmount, let existingUnit {
        return (exactNumberText(existingAmount), existingUnit)
    }
    if let lastUsed,
       lastUsed.amount > 0, lastUsed.amount.isFinite,
       allowedUnits.contains(lastUsed.unit) {
        return (exactNumberText(lastUsed.amount), lastUsed.unit)
    }
    if serving.isFinite, serving > 0 {
        return (exactNumberText(serving), servingUnit)
    }
    return ("", servingUnit)
}
