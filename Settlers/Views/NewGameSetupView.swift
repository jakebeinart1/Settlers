import SwiftUI
import CatanEngine

/// Surface A of the settings spec: the match contract, chosen before a game
/// exists and fixed the moment Start is pressed.
///
/// ## What this screen replaced
/// Two toggles on the main menu ("Randomized Board", "Randomize Seat") and
/// nothing else. Everything else the match is made of - how many seats, which
/// of them a person is sitting in, what those people are called, which empire
/// each seat leads, how long the game runs - was either hardcoded, buried in
/// App Settings as a *preference* that silently became the value the game ran
/// on, or simply absent. The spec's rule for where a setting goes (section 0)
/// puts all of it here: if changing it mid-game would change what a legal move
/// is, who is playing, or what winning means, it is match contract.
///
/// ## Where validity lives, and why not here
/// This view never decides whether a configuration can start. `MatchSetup`
/// does, in one place, and it answers with a *sentence* rather than a boolean
/// (`validationProblem`). The screen's job is to show that sentence and to
/// disable Start, so a control that is unavailable always says why (A6.1) -
/// the failure mode this replaces is a greyed-out button with no explanation,
/// which is indistinguishable from a broken one.
///
/// The one rule enforced in the view rather than in the model is A1.3, the
/// last human seat: it is a rule about an *edit* ("you may not make this
/// change") rather than about a state, and refusing the tap with a reason is
/// strictly better than allowing an invalid state and then explaining it.
///
/// ## Why no system controls
/// No `Picker`, `Form`, `List`, `.segmented` or `NavigationStack` chrome -
/// they render grey-on-grey against this palette and cannot take the painted
/// gold-hairline treatment. `SettingsView` is the one screen in the app built
/// that way and is considered a defect. The painted equivalents live in
/// `SettingsChrome`.
struct NewGameSetupView: View {
    /// Handed a configuration that has already passed `validationProblem` and
    /// has already been confirmed against any save it would destroy.
    let onStart: (MatchSetup) -> Void
    let onCancel: () -> Void

    @State private var setup: MatchSetup
    /// Keeps an unfinished solo edit if the player briefly adds guests, then
    /// returns to one human. Guests never supply the phone owner's defaults.
    @State private var soloIdentityDraft: MatchSetup.Seat?
    /// Naval has its own world. Remember the land board while editing so
    /// returning to Standard or Conquest restores the player's Classic/Vast choice.
    @State private var landMode: GameMode
    /// Naval always generates islands at random. Keep that requirement from
    /// replacing a fixed land board chosen before visiting the Naval rules.
    @State private var landRandomizedBoard: Bool
    /// Which seat's civilization picker is open, or `nil`.
    @State private var pickingCivilizationForSeat: Int?
    /// Which seat's turn-order picker is open, or `nil`. Only reachable when
    /// Turn Order is "As Shown" - `SeatCardView`'s header is a locked label,
    /// not a button, while it's Random (Jake's ask, 2026-09-03).
    @State private var pickingSeatNumberForSeat: Int?
    @State private var pickingGhostForSeat: Int?
    /// Read once when the screen opens; nothing reachable here trains a ghost.
    private let ghosts = GhostStore.shared.pickable()
    private let knownGhosts = Set(GhostStore.shared.all().map(\.id))
    @State private var isConfirmingOverwrite = false
    /// The reason the last seat edit was refused (A1.3), shown in place of the
    /// standing note under the grid. Cleared by the next edit rather than on a
    /// timer: a message that vanishes on its own is a message the player who
    /// looked away has no way to get back.
    @State private var refusal: String?
    @State private var openHelp: HelpTopic?
    @State private var isShowingNavalSettings = false
    @State private var isShowingUnreadableSetupAlert: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Read once, at init. Both are App Settings *preferences* - they prefill
    /// this screen (A2.3, A3.7, C1.1, C2.1) and are never the value the game
    /// runs on (X1.2), so nothing here writes back to them.
    private let preferredName: String
    private let preferredCivilization: Civilization

    /// Whether starting would destroy a game in progress (A6.2). Cached rather
    /// than asked on every render: nothing reachable from this screen can
    /// create or delete a save while it is open, and `MainMenuView` previously
    /// paid a full decode of a 17-40KB state per body evaluation to answer the
    /// same question.
    private let hasSavedGame: Bool
    private let ratingLossOnReplacement: Bool

    init(hasSavedGame: Bool = false, ratingLossOnReplacement: Bool = false,
         setupLoadResult: MatchSetupStore.LoadResult = .none,
         onStart: @escaping (MatchSetup) -> Void, onCancel: @escaping () -> Void) {
        self.onStart = onStart
        self.onCancel = onCancel
        let name = PlayerNameStore.shared.load()
        let civilization = CivilizationSettingsStore.shared.load().yourCivilization
        preferredName = name
        preferredCivilization = civilization
        self.hasSavedGame = hasSavedGame
        self.ratingLossOnReplacement = ratingLossOnReplacement
        let initial = Self.initialSetup(
            from: setupLoadResult,
            preferredName: name,
            preferredCivilization: civilization
        )
        _setup = State(initialValue: initial.setup)
        _landMode = State(initialValue: initial.setup.mode == .naval ? .classic : initial.setup.mode)
        _landRandomizedBoard = State(initialValue: initial.setup.randomizedBoard)
        _isShowingUnreadableSetupAlert = State(initialValue: initial.wasUnreadable)
        #if DEBUG
        _isConfirmingOverwrite = State(initialValue: QALaunchFlag.showNewGameOverwrite.isSet)
        _pickingCivilizationForSeat = State(
            initialValue: QALaunchFlag.showNewGameCivilizationPicker.isSet ? 1 : nil)
        #endif
    }

    /// Horizontal inset for the whole screen. 20pt each side leaves 335pt of
    /// content on a 375pt iPhone SE / 13 mini, which is the width every layout
    /// decision below (and in `SeatCardView`) is sized against.
    private static let screenInset: CGFloat = 20
    /// Gap between the two seat columns and between the two seat rows. 14pt
    /// rather than 10pt (Jake's ask, 2026-09-03: the cards read as too large/
    /// cramped) - the number-badge removal in `SeatCardView` freed up enough
    /// header height that the grid can give some of it back as breathing
    /// room between cards instead.
    private static let seatGutter: CGFloat = 14
    /// The heading and its info glyph share one touch target. This removes
    /// the old empty label lane while giving every selector the same left edge.
    private static let settingsHeadingWidth: CGFloat = 114
    private static let settingsColumnGap: CGFloat = 8
    private static let settingsChoiceHeight: CGFloat = 46
    /// Five full-height setting rows plus the seat grid exceeded the regular
    /// phone viewport in the spacious layout. Keep its optional padding for
    /// taller surfaces; phone controls retain their existing touch heights.
    private static let spaciousLayoutMinimumHeight: CGFloat = 900

    var body: some View {
        GeometryReader { geometry in
            let isShortScreen = geometry.size.height < Self.spaciousLayoutMinimumHeight
            // Explicit, not `.frame(maxWidth: .infinity)` on each card - two
            // flexible siblings in an `HStack` are not guaranteed pixel-equal
            // width by construction, only "each gets as much as it asks for,
            // divided fairly" - and content that reports even a hair more
            // ideal width (a `fixedSize` `Text`, a longer accessibility
            // label) can tip that division unevenly. Measured, reproducibly:
            // two seat cards with byte-identical content ("Aztec"/"Aztec")
            // still rendered the right one's text larger than the left's,
            // which only a genuine width difference between the two columns
            // could produce. A width computed once here and applied with
            // `.frame(width:)` (not `maxWidth:`) removes the ambiguity
            // instead of negotiating around it (Jake's ask, 2026-09-03).
            let seatCardWidth = (geometry.size.width - 2 * Self.screenInset - Self.seatGutter) / 2
            ZStack {
                paintedBackground

                VStack(spacing: 0) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            configuration(isShortScreen: isShortScreen, seatCardWidth: seatCardWidth)
                                .id(Self.footerAnchor)
                        }
                        .scrollDismissesKeyboard(.interactively)
                        .onChange(of: openHelp) {
                            guard let topic = openHelp else { return }
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                                proxy.scrollTo("new-game.row.\(topic.rawValue)", anchor: .top)
                            }
                        }
                        #if DEBUG
                        .task { await qaScrollToFooter(proxy) }
                        #endif
                    }

                    bottomBar(isShortScreen: isShortScreen)
                }

                if let seatIndex = pickingCivilizationForSeat { civilizationPicker(for: seatIndex) }
                if let seatIndex = pickingSeatNumberForSeat { seatNumberPicker(for: seatIndex) }
                if let seatIndex = pickingGhostForSeat { ghostPicker(for: seatIndex) }
                if isConfirmingOverwrite { overwriteConfirmation }
            }
        }
        // The keyboard OVERLAYS this screen; it does not compress it. Without
        // this, typing a name shrank the safe area, which shrank the
        // `GeometryReader` above, which re-decided `isShortScreen` and every
        // spacing derived from it - so the whole configuration visibly
        // scrunched up (and animated doing it) the moment the field was
        // tapped, then sprang back on dismiss. The layout is already scrollable
        // and `.scrollDismissesKeyboard(.interactively)`, so a field the
        // keyboard covers is reachable by scrolling rather than by rebuilding
        // the screen around it - Jake's ask, 2026-09-07.
        //
        // Guarded by `NewGameKeyboardInvarianceTests`, which measures the
        // pinned bottom bar before and after the keyboard opens. Note that the
        // guard only bites with the simulator's HARDWARE keyboard disconnected
        // (Simulator ▸ I/O ▸ Keyboard): with it connected no software keyboard
        // appears, the safe area never changes, and the test passes against the
        // broken build - measured on 2026-09-07, both ways.
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .onChange(of: setup.mode) { releaseGhostsOutsideClassic() }
        .onChange(of: setup.variant) { releaseGhostsOutsideClassic() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.Screen.newGame)
        .foregroundStyle(.white)
        .fontDesign(.serif)
        .fullScreenCover(isPresented: $isShowingNavalSettings) {
            NavalAdvancedSettingsView(options: $setup.navalOptions,
                                      onDone: { isShowingNavalSettings = false })
        }
        .alert("Couldn't open your previous setup", isPresented: $isShowingUnreadableSetupAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The saved setup could not be read. It was left untouched, and safe defaults are shown instead.")
        }
    }

    /// The same painted seaside world + dark scrim `MainMenuView` sits on,
    /// rather than the flat navy `SettingsChrome.screenBackground` this
    /// screen used before - Jake's ask, 2026-09-03, that the two screens read
    /// as one continuous flow rather than the New Game screen dropping into
    /// separate "settings-app" chrome the moment New Game is tapped.
    private var paintedBackground: some View {
        ZStack {
            GeometryReader { geo in
                ThemedBackgroundImage()
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
            }
            LinearGradient(
                colors: [
                    Color.black.opacity(0.55),
                    Color.black.opacity(0.25),
                    Color.black.opacity(0.55),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }

    private func configuration(isShortScreen: Bool, seatCardWidth: CGFloat) -> some View {
        VStack(spacing: isShortScreen ? 6 : 12) {
            titleBlock
            tableSizeSection
            seatsSection(isShortScreen: isShortScreen, seatCardWidth: seatCardWidth)
            matchSettingsSection
        }
        .padding(.horizontal, Self.screenInset)
        .padding(.top, isShortScreen ? 2 : 8)
        .padding(.bottom, isShortScreen ? 4 : 24)
    }

    // MARK: - Prefill (A6.4, X4.2)

    /// The configuration the screen opens on: the last one started, or a
    /// standard four-seat table built from the stored preferences.
    ///
    /// The stored setup is checked before it is trusted. It is decoded from
    /// `UserDefaults` and could in principle carry a seat count this build no
    /// longer supports or a victory target this screen has no button for, and
    /// `MatchSetup.resize` traps on the former. Both fall back rather than
    /// opening a screen whose controls disagree with the value behind them.
    static func initialSetup(
        from loadResult: MatchSetupStore.LoadResult,
        preferredName: String,
        preferredCivilization: Civilization
    ) -> (setup: MatchSetup, wasUnreadable: Bool) {
        #if DEBUG
        if let fixture = qaFixture() { return (fixture, false) }
        #endif
        let fallback = MatchSetup.default(preferredName: preferredName,
                                          preferredCivilization: preferredCivilization)
        guard case .loaded(var saved) = loadResult else {
            if case .unreadable = loadResult { return (fallback, true) }
            return (fallback, false)
        }
        guard GameSetup.supportedPlayerCounts.contains(saved.seats.count) else {
            return (fallback, true)
        }
        // A prefill saved before the table size was fixed at four would open
        // this screen on three seats with no control left to change it, so the
        // player would be stuck at a size they can no longer choose. Grow it
        // instead of rejecting the whole prefill - their names and
        // civilizations are still what they last asked for.
        if !GameSetup.newGameTableSizes.contains(saved.seats.count),
           let size = GameSetup.newGameTableSizes.first {
            saved.resize(to: size, preferredName: preferredName, preferredCivilization: preferredCivilization)
        }
        // Retired modes and targets must be representable by today's controls;
        // normalize only this prefill copy, never the active match or restart.
        saved = saved.normalizedForNewGame()
        // Realized profiles belong to a saved match, not next-game preferences.
        // Clear only this value copy; resume/restart retain their stored roster.
        for index in saved.seats.indices { saved.seats[index].opponentProfile = nil }
        applyAppPreferences(
            to: &saved,
            preferredName: preferredName,
            preferredCivilization: preferredCivilization
        )
        return (saved, false)
    }

    /// The phone owner's defaults prefill solo games. A shared table already
    /// carries its own names and civilizations, independent of those defaults.
    /// Swap an occupied solo civilization to keep both choices available.
    private static func applyAppPreferences(
        to setup: inout MatchSetup,
        preferredName: String,
        preferredCivilization: Civilization?
    ) {
        guard setup.humanSeats.count == 1,
              let humanIndex = setup.seats.firstIndex(where: \.isHuman) else { return }
        let previousCivilization = setup.seats[humanIndex].civilization
        if let preferredCivilization, let occupiedIndex = setup.seats.firstIndex(where: {
            $0.index != humanIndex && $0.civilization == preferredCivilization
        }) {
            setup.seats[occupiedIndex].civilization = previousCivilization
        }
        setup.seats[humanIndex].name = preferredName
        setup.seats[humanIndex].civilization = preferredCivilization
    }

    // MARK: - Title

    /// Title only. The subtitle explained what the screen is to somebody who
    /// can already see four seat cards and a Start button, and cost ~30pt of
    /// the height that the match settings needed. No flanking diamond
    /// ornaments - Jake's ask, 2026-09-03, along with the matching ornaments
    /// on `InGameSettingsView`'s title and both screens' section headers.
    private var titleBlock: some View {
        Text("New Game")
            .font(.system(size: 26, weight: .bold, design: .serif))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    // MARK: - Table size (A1.1)

    /// Inline label rather than an ornamented section header of its own - one
    /// control does not need a section, and the header cost ~40pt.
    ///
    /// Hidden entirely while only one table size is offered, rather than shown
    /// as a single chip: a control with one option is a control that cannot be
    /// used, and the four seat cards directly below already say how many seats
    /// there are. It reappears on its own if `newGameTableSizes` ever grows.
    @ViewBuilder private var tableSizeSection: some View {
        if GameSetup.newGameTableSizes.count > 1 {
            HStack(spacing: 12) {
                Text("Table")
                    .font(.system(size: 13, weight: .semibold, design: .serif))
                    .foregroundStyle(.white.opacity(0.75))
                PaintedChoiceRow(
                    options: GameSetup.newGameTableSizes,
                    title: { "\($0) Players" },
                    selection: setup.seats.count,
                    onSelect: setTableSize
                )
            }
        }
    }

    /// Growing adds an AI seat, shrinking drops the highest one, and neither
    /// may leave a table with nobody in it - all three are `MatchSetup.resize`,
    /// not this screen. The seat cards are a pure function of `setup.seats`, so
    /// there is no separate "number of players" that could disagree with them
    /// (A1.5).
    private func setTableSize(_ count: Int) {
        guard count != setup.seats.count else { return }
        refusal = nil
        setup.resize(to: count, preferredName: preferredName, preferredCivilization: preferredCivilization)
    }

    // MARK: - Seats (A1, A2, A3)

    private func seatsSection(isShortScreen: Bool, seatCardWidth: CGFloat) -> some View {
        VStack(spacing: isShortScreen ? 5 : 12) {
            SettingsSectionHeader(title: "Players & Civilizations", titleColor: .white)
            seatGrid(isShortScreen: isShortScreen, seatCardWidth: seatCardWidth)
            // Only the refusal. The standing note explained that seat 4 is
            // optional, which the "Optional" pill on that card already says,
            // and it occupied ~45pt permanently to do it.
            if let refusal {
                plaque(icon: "exclamationmark.triangle.fill", text: refusal,
                       tint: Self.problemTint, accent: Self.problemAccent)
            }
        }
    }

    /// Two rows of `HStack`, not `LazyVGrid` - Jake's ask, 2026-09-03. Lazy
    /// grids defer each row's layout pass, and that deferral was producing a
    /// measurable, reproducible size difference (confirmed pixel-for-pixel
    /// against a device screenshot: the bottom row's `minimumScaleFactor`
    /// text rendered visibly larger than the top row's, both at the
    /// identical explicit point size) between rows that are otherwise laid
    /// out identically. Four cards is a fixed, tiny count with nothing to
    /// gain from laziness, so a plain `HStack` per row - computed eagerly,
    /// in one pass - removes that inconsistency, but not the one below it.
    ///
    /// Each card also gets an explicit `seatCardWidth` (see `body`) rather
    /// than `.frame(maxWidth: .infinity)`: two flexible `HStack` siblings are
    /// not guaranteed pixel-equal width, and with identical content in both
    /// columns ("Aztec" in both) the right one still measurably rendered
    /// larger than the left. An explicit, precomputed, identical width for
    /// every card removes the ambiguity instead of negotiating around it.
    private func seatGrid(isShortScreen: Bool, seatCardWidth: CGFloat) -> some View {
        VStack(spacing: Self.seatGutter) {
            ForEach(seatRows.indices, id: \.self) { rowIndex in
                HStack(spacing: Self.seatGutter) {
                    ForEach(seatRows[rowIndex]) { seat in
                        seatCard(for: seat, isShortScreen: isShortScreen)
                            .frame(width: seatCardWidth)
                    }
                    // An odd seat count (3 players) leaves the last row with
                    // one card; a spacer holds the second column's width so
                    // that lone card doesn't stretch to fill the row.
                    if seatRows[rowIndex].count < 2 {
                        Color.clear.frame(width: seatCardWidth)
                    }
                }
            }
        }
    }

    /// `setup.seats` chunked into rows of two, in seat order - what
    /// `LazyVGrid`'s two-column layout produced implicitly, made explicit so
    /// `seatGrid` can lay each row out with a plain `HStack`.
    private var seatRows: [[MatchSetup.Seat]] {
        stride(from: 0, to: setup.seats.count, by: 2).map {
            Array(setup.seats[$0..<min($0 + 2, setup.seats.count)])
        }
    }

    private func seatCard(for seat: MatchSetup.Seat, isShortScreen: Bool) -> some View {
        SeatCardView(
            seat: seat,
            // "Optional" meant "a 3-player table drops this seat". With the
            // table fixed at four there is no smaller table to drop it to, so
            // the pill would be telling the player about a control that is no
            // longer on the screen. It returns by itself if the table size ever
            // becomes a choice again.
            isOptional: GameSetup.newGameTableSizes.count > 1
                && seat.index == GameSetup.supportedPlayerCounts.upperBound - 1,
            onSelectRole: { setSeatRole($0, at: seat.index) },
            onRename: { setup.seats[seat.index].name = $0 },
            onEditCivilization: { pickingCivilizationForSeat = seat.index },
            onEditSeatNumber: { pickingSeatNumberForSeat = seat.index },
            seatOrderIsRandom: setup.randomizeSeatOrder,
            isShortScreen: isShortScreen,
            ghostName: seat.ghostID.flatMap { id in ghosts.first { $0.id == id }?.name }
        )
    }

    /// Ghosts are fitted on Classic standard games and play only there, so a
    /// ghost seat returns to AI when the rules change - and says so.
    private func releaseGhostsOutsideClassic() {
        guard setup.mode != .classic || setup.variant != .standard else { return }
        let released = setup.seats.filter { $0.ghostID != nil }.map(\.index)
        guard !released.isEmpty else { return }
        for index in released { setup.seats[index].ghostID = nil }
        let seats = released.map { "seat \($0 + 1)" }.joined(separator: " and ")
        refusal = "Ghosts play Classic only, so \(seats) is AI again."
    }

    /// People need names and ghosts are only available for supported rules.
    private var startProblem: String? { setup.newGameProblem(knownGhosts: knownGhosts) }

    /// A3.3 is served by handing the picker exactly the set `MatchSetup`
    /// computes, rather than the view working out what is taken for itself.
    private func civilizationPicker(for seatIndex: Int) -> some View {
        CivilizationPickerPopup(
            seatIndex: seatIndex,
            selection: setup.seats[seatIndex].civilization,
            taken: setup.civilizationsTaken(excluding: seatIndex),
            onSelect: { civilization in
                setup.seats[seatIndex].civilization = civilization
                setup.seats[seatIndex].opponentProfile = nil
                pickingCivilizationForSeat = nil
            },
            onCancel: { pickingCivilizationForSeat = nil }
        )
    }

    private func seatNumberPicker(for seatIndex: Int) -> some View {
        SeatNumberPickerPopup(
            seatIndex: seatIndex,
            seatCount: setup.seats.count,
            onSelect: { number in
                setSeatNumber(seatIndex, to: number)
                pickingSeatNumberForSeat = nil
            },
            onCancel: { pickingSeatNumberForSeat = nil }
        )
    }

    /// Swaps this seat's turn-order position with whichever seat currently
    /// holds `number` (Jake's ask, 2026-09-03: picking a number "trades
    /// places" rather than leaving two cards claiming it or one orphaned).
    ///
    /// Swaps *content* (who's sitting there), never `.index` itself:
    /// `validationProblem` requires `hasOrderedSeatIndices` - every seat's
    /// `index` must equal its array position - so array position *is* turn
    /// order here, and every other seat mutation in this file already
    /// addresses seats by that same position (`setup.seats[seat.index]`).
    /// Reassigning `.index` values instead would silently break every one of
    /// those call sites.
    private func setSeatNumber(_ seatIndex: Int, to number: Int) {
        let targetIndex = number - 1
        guard targetIndex != seatIndex, setup.seats.indices.contains(targetIndex) else { return }
        setup.seats.swapAt(seatIndex, targetIndex)
        setup.seats[seatIndex].index = seatIndex
        setup.seats[targetIndex].index = targetIndex
    }

    // MARK: - Match settings (A4, A5)

    private var matchSettingsSection: some View {
        VStack(spacing: 10) {
            NewGameVictoryHeading(target: setup.victoryPointTarget)
            modeRow
            rulesRow
            boardRow
            difficultyRow
            if !setup.aiSeats.isEmpty { aiTradeRow }
            seatingRow
        }
    }

    private var modeRow: some View {
        labelledChoice(
            label: "Game Mode",
            help: .mode,
            explanations: [
                .init("Classic", "A compact 19-tile board. First to 10 victory points wins."),
                .init("Vast", "A 61-tile board with more pieces, resources and development cards. "
                    + "First to 26 points wins; Longest Road and Largest Army are worth 4 points each."),
                .init("Naval island world", "Choosing Naval under Rules opens a randomized island world. "
                    + "Sail between islands and race to 14 victory points.")
            ]
        ) {
            if setup.mode == .naval {
                Text("Island world · \(setup.victoryPointTarget) VP")
                    .font(.system(size: SeatCardView.bodyTextSize, weight: .semibold, design: .serif))
                    .foregroundStyle(CatanTheme.cityPennantGold)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("new-game.mode.islands")
            } else {
                PaintedChoiceRow(
                options: GameMode.newGameChoices.filter { $0 != .naval },
                title: \.displayName,
                selection: setup.mode,
                isCompact: true,
                minimumHeight: Self.settingsChoiceHeight,
                fontSize: SeatCardView.bodyTextSize,
                optionIdentifier: { "new-game.mode.\($0.rawValue)" },
                onSelect: { mode in
                    landMode = mode
                    setup.mode = mode
                    // Each mode offers its own targets - Classic's 8/10/12
                    // against Vast's single 26 - so a mode change can strand a
                    // target the new mode refuses, which surfaces as a disabled
                    // Start with its reason two rows away. The popup called this
                    // in its own `onSelect`; the chip row has to as well.
                    setup.normalizeNewGameOptions()
                }
            )
            }
        }
    }

    /// The player's Rules vocabulary maps to the existing saved engine tags;
    /// Naval remains a distinct world, not a Conquest overlay on a land board.
    private enum RulesChoice: String, CaseIterable {
        case standard, conquest, naval
    }

    private var selectedRules: RulesChoice {
        if setup.mode == .naval { return .naval }
        return setup.variant == .conquest ? .conquest : .standard
    }

    private func selectRules(_ choice: RulesChoice) {
        if choice == .naval {
            if setup.mode != .naval {
                landMode = setup.mode
                landRandomizedBoard = setup.randomizedBoard
            }
            setup.mode = .naval
        } else {
            if setup.mode == .naval {
                setup.mode = landMode
                setup.randomizedBoard = landRandomizedBoard
            }
            setup.variant = choice == .conquest ? .conquest : .standard
        }
        setup.normalizeNewGameOptions()
    }

    private var rulesRow: some View {
        labelledChoice(
            label: "Rules",
            help: .rules,
            explanations: [
                .init("Standard", "Collect resources from the dice, trade, and build roads, settlements "
                    + "and cities. Play on Classic or Vast with that board's victory target."),
                .init("Conquest", "Tribes hold the land. Buy an Army card with any 3 resource cards "
                    + "and spend it to capture a hex beside your buildings. Its controller collects "
                    + "all production, plus one. Available on Classic and Vast."),
                .init("Naval", "Buy independent ships for 2 wood, 1 sheep and 2 iron. Explore islands, "
                    + "clear mist within two hexes and establish colonies. Discoveries stay visible "
                    + "for everyone. Optional ship stealing is off by default; enable it in Advanced Settings. First to 14 points wins.")
            ]
        ) {
            PaintedChoiceRow(
                options: RulesChoice.allCases,
                title: { $0.rawValue.capitalized },
                selection: selectedRules,
                isCompact: true,
                minimumHeight: Self.settingsChoiceHeight,
                fontSize: SeatCardView.bodyTextSize,
                optionIdentifier: { "new-game.rules.\($0.rawValue)" },
                onSelect: selectRules
            )
        }
    }

    private var boardRow: some View {
        labelledChoice(
            label: setup.mode == .naval ? "World" : "Board",
            help: .board,
            explanations: setup.mode == .naval
                ? [.init("Advanced Settings", "Choose the island layout, whether ships uncover mist, "
                    + "whether islands can produce a resource you choose, and ship stealing. These choices are fixed when the match starts.")]
                : MatchSettingHelpEntry.board(naval: false)
        ) {
            if setup.mode == .naval {
                NavalAdvancedSettingsButton(options: setup.navalOptions,
                                            onOpen: { isShowingNavalSettings = true })
            } else {
                PaintedChoiceRow(
                options: [false, true],
                title: { $0 ? "Randomized" : "Standard" },
                selection: setup.randomizedBoard,
                isCompact: true,
                minimumHeight: Self.settingsChoiceHeight,
                fontSize: SeatCardView.bodyTextSize,
                optionIdentifier: { "new-game.board.\($0 ? "randomized" : "standard")" },
                onSelect: { setup.randomizedBoard = $0 }
                )
            }
        }
    }

    /// Difficulty belongs here and not on the In-Game Settings screen, whose
    /// subtitle promises "nothing here changes the rules of the game in
    /// progress". Swapping every opponent's brain mid-match is exactly the
    /// thing that promise rules out, so the choice is made when the match is
    /// made and travels with it in `MatchSetup`.
    private var difficultyRow: some View {
        labelledChoice(
            label: "AI Opponents",
            help: .difficulty,
            explanations: [
                .init("Classic", setup.mode == .naval
                    ? "Steady opponents that buy ships, explore and build colonies, following your selected ship rules."
                    : "The original opponents, following steady building and trading priorities."),
                .init("Expert", setup.mode == .naval
                    ? "Opponents that compare expeditions, production, settlement opportunities and rivals."
                    : "Opponents that plan around your position and the other players' opportunities.")
            ]
        ) {
            PaintedChoiceRow(
                options: BotDifficulty.allCases,
                title: \.displayName,
                selection: setup.difficulty,
                isCompact: true,
                minimumHeight: Self.settingsChoiceHeight,
                fontSize: SeatCardView.bodyTextSize,
                optionIdentifier: { "new-game.difficulty.\($0.rawValue)" },
                onSelect: { setup.difficulty = $0 }
            )
        }
    }

    /// A5.4: with "As Shown" the cards above *are* the turn order, so it is
    /// visible before Start; with "Random" the caption says plainly that it is
    /// not yet decided, which is the other half of that criterion.
    private var seatingRow: some View {
        labelledChoice(
            label: "Turn Order",
            help: .seating,
            explanations: [
                .init("As Shown", "Play in the seat order displayed above. Tap a seat number to change its position."),
                .init("Random", "Shuffle who goes first when the match starts. You keep your chosen name and civilization.")
            ]
        ) {
            PaintedChoiceRow(
                options: [false, true],
                title: { $0 ? "Random" : "As Shown" },
                selection: setup.randomizeSeatOrder,
                isCompact: true,
                minimumHeight: Self.settingsChoiceHeight,
                fontSize: SeatCardView.bodyTextSize,
                optionIdentifier: { "new-game.seating.\($0 ? "random" : "shown")" },
                onSelect: { setup.randomizeSeatOrder = $0 }
            )
        }
    }

    private var aiTradeRow: some View {
        labelledChoice(label: "AI Trade Offers", help: .aiTradeOffers, explanations: [
            .init("On", "Computer players can propose trades. You choose whether to accept."),
            .init("Off", "Only people can propose trades. Computer players can still accept or decline your offers.")
        ]) {
            PaintedChoiceRow(
                options: [true, false], title: { $0 ? "On" : "Off" }, selection: setup.allowsAITradeOffers,
                isCompact: true, minimumHeight: Self.settingsChoiceHeight, fontSize: SeatCardView.bodyTextSize,
                optionIdentifier: { "new-game.ai-trade-offers.\($0 ? "on" : "off")" },
                onSelect: { setup.allowsAITradeOffers = $0 }
            )
        }
    }

    private enum HelpTopic: String {
        case mode
        case rules
        case board
        case difficulty
        case aiTradeOffers
        case seating
    }

    /// The heading and info glyph share one compact lane, leaving the saved
    /// horizontal space for selectors. Help opens below without moving the footer.
    @ViewBuilder
    private func labelledChoice<Control: View>(
        label: String,
        help: HelpTopic,
        explanations: [MatchSettingHelpEntry],
        @ViewBuilder control: () -> Control
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if dynamicTypeSize.isAccessibilitySize {
                helpButton(label: label, topic: help)
                control()
            } else {
                HStack(alignment: .center, spacing: Self.settingsColumnGap) {
                    helpButton(label: label, topic: help)
                        .frame(width: Self.settingsHeadingWidth)
                    control()
                }
            }
            if openHelp == help {
                MatchSettingHelpView(entries: explanations, identifier: "new-game.help.\(help.rawValue)")
            }
        }
        .id("new-game.row.\(help.rawValue)")
    }

    private func choiceLabel(_ label: String) -> some View {
        Text(label)
            // The row reflows at accessibility sizes, so the label can grow
            // without squeezing its options. Cap it at 20pt to keep all three
            // settings practically browsable on a 667pt phone; an uncapped
            // semantic `.headline` reached ~48pt at Accessibility XXL while
            // every seat-card label remained the app's intentional 13pt.
            .font(.system(
                size: dynamicTypeSize.isAccessibilitySize ? 20 : 13,
                weight: .semibold,
                design: .serif
            ))
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            .minimumScaleFactor(0.75)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func helpButton(label: String, topic: HelpTopic) -> some View {
        Button {
            openHelp = (openHelp == topic) ? nil : topic
        } label: {
            HStack(spacing: 4) {
                choiceLabel(label)
                Spacer(minLength: 0)
                Image(systemName: "info.circle")
                    .font(.system(size: dynamicTypeSize.isAccessibilitySize ? 20 : 14))
                    .foregroundStyle(.white.opacity(openHelp == topic ? 0.95 : 0.65))
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("About \(label)")
        .accessibilityValue(openHelp == topic ? "Expanded" : "Collapsed")
    }

    // MARK: - Status (A6.1)

    /// The screen's single answer to "can this start, and if not, why not".
    /// Green with a summary, or amber with the exact sentence `MatchSetup`
    /// gives - never a bare disabled button.
    @ViewBuilder
    private var statusPlaque: some View {
        if let problem = startProblem {
            plaque(icon: "exclamationmark.triangle.fill", text: problem,
                   tint: Self.problemTint, accent: Self.problemAccent)
        } else if hasSavedGame {
            // Amber, not green: this configuration is valid AND starting it
            // destroys a game in progress. Two facts, one line, and the colour
            // carries which one matters more.
            plaque(icon: "exclamationmark.triangle.fill", text: readySummary,
                   tint: Self.warningTint, accent: Self.warningAccent)
        } else {
            plaque(icon: "checkmark.circle", text: readySummary,
                   tint: Self.readyTint, accent: Self.readyAccent)
        }
    }

    /// Counts read off the seats themselves (A1.5). The civilization count is
    /// the seat count because distinctness is an invariant of a startable setup
    /// (A3.2), not an aspiration - a seat left on Random draws from what is
    /// still free.
    /// One line, because it lives in the pinned bar and every point it takes
    /// comes off the configuration above it. Two stacked plaques - the summary
    /// and the saved-game warning - pushed Board and Turn Order back off the
    /// screen, which is the problem this move was meant to solve.
    private var readySummary: String {
        let ghostCount = setup.seats.filter { $0.ghostID != nil }.count
        let bots = setup.aiSeats.count - ghostCount
        if setup.humanSeats.count > 1 {
            var parts = ["Pass & Play", "\(setup.humanSeats.count) people"]
            if bots > 0 { parts.append("\(bots) AI") }
            if ghostCount > 0 { parts.append("\(ghostCount) Ghost\(ghostCount == 1 ? "" : "s")") }
            if hasSavedGame { parts.append("replaces saved game") }
            return parts.joined(separator: " • ")
        }
        let composition = "You • \(bots) AI" + (ghostCount == 0 ? "" : " • \(ghostCount) Ghost\(ghostCount == 1 ? "" : "s")")
        return hasSavedGame
            ? "Ready • \(composition) • replaces your saved game"
            : "Ready to start • \(composition)"
    }

    private var savedGameWarning: some View {
        plaque(
            icon: "exclamationmark.triangle.fill",
            text: "Saved game in progress — starting a new game will replace it.",
            tint: Self.warningTint,
            accent: Self.warningAccent
        )
    }

    private func plaque(icon: String, text: String, tint: Color, accent: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.footnote)
                .foregroundStyle(accent)
            Text(text)
                .font(.system(size: 14, design: .serif))
                .foregroundStyle(.white.opacity(0.92))
                // One line, shrinking rather than wrapping. This plaque sits in
                // the pinned bar, so a second line is 28pt taken directly off
                // the configuration it is describing.
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .background(PaintedChromeBackground(fill: .tintedTexture(tint), cornerRadius: 10, notchScale: 0.6))
    }

    // Painted tints for the three plaque states, deep enough that white text
    // still reads on them, each paired with a brighter accent so the icon
    // carries the state at a glance rather than only the words.
    private static let readyTint = Color(red: 0.05, green: 0.20, blue: 0.10)
    private static let readyAccent = Color(red: 0.30, green: 0.82, blue: 0.40)
    private static let warningTint = Color(red: 0.24, green: 0.16, blue: 0.02)
    private static let warningAccent = Color(red: 0.95, green: 0.72, blue: 0.25)
    private static let problemTint = Color(red: 0.26, green: 0.08, blue: 0.06)
    private static let problemAccent = Color(red: 0.95, green: 0.42, blue: 0.35)

    // MARK: - Bottom bar

    /// Pinned outside the `ScrollView`, because the screen is taller than a
    /// phone and an action bar that has to be scrolled to is an action bar that
    /// gets lost.
    /// Pinned, and it carries the status line.
    ///
    /// The status used to sit at the end of the scroll view, roughly 900pt down,
    /// while Start was pinned outside it - so an invalid configuration showed a
    /// dimmed button with the reason nowhere on screen. A6.1 asks for the
    /// reason to be stated; stating it where the player cannot see it satisfies
    /// the letter and not the point. Here it is always visible, and always next
    /// to the button it is about.
    private func bottomBar(isShortScreen: Bool) -> some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(SettingsChrome.ornamentGold.opacity(0.4))
                .frame(height: 1)

            statusPlaque
                .padding(.horizontal, Self.screenInset)
                .padding(.top, isShortScreen ? 4 : 8)

            HStack(spacing: 12) {
                UniformActionButton(
                    title: "Cancel",
                    systemImage: "chevron.left",
                    isEnabled: true,
                    backgroundImageName: "button-fill-trade",
                    action: onCancel
                )
                .accessibilityIdentifier(AccessibilityID.NewGame.cancel)
                .frame(width: Self.cancelWidth)
                UniformActionButton(
                    title: "Start New Game",
                    systemImage: "flag.fill",
                    isEnabled: startProblem == nil,
                    backgroundImageName: "button-fill-turn",
                    action: startTapped
                )
                .accessibilityIdentifier(AccessibilityID.NewGame.start)
            }
            // `UniformActionButton` grows to whatever height it is given
            // (`maxHeight: .infinity`), so the row has to state one.
            .frame(height: isShortScreen ? 48 : 62)
            .padding(.horizontal, Self.screenInset)
            .padding(.vertical, isShortScreen ? 6 : 12)
        }
        // Matches the scrim's darkest stop rather than the old flat navy, so
        // the pinned bar reads as part of the same painted background instead
        // of a solid-colour strip stitched onto the bottom of it.
        .background(Color.black.opacity(0.55))
        // This is fixed-height, always-visible game chrome rather than prose.
        // Letting semantic icon and button fonts expand independently makes
        // the controls paint outside their 48pt row and off the device. The
        // configuration itself reflows and scrolls above; this critical bar
        // keeps the same readable, 44pt-plus controls at every text setting.
        .dynamicTypeSize(.large)
    }

    /// Cancel is fixed and narrow so Start gets the rest: at 375pt that is
    /// 335 - 108 - 12 = 215pt for "Start New Game", which measures ~100pt at
    /// footnote weight.
    private static let cancelWidth: CGFloat = 108

    // MARK: - Starting (A6.1, A6.2)

    /// The guard is belt and braces - the button is already disabled - but it
    /// is the only thing standing between a future caller and an invalid game,
    /// and `validationProblem` is the single place that decides.
    private func startTapped() {
        guard startProblem == nil else { return }
        if hasSavedGame {
            isConfirmingOverwrite = true
        } else {
            onStart(setup)
        }
    }

    // MARK: - QA fixtures

    /// Identity of the whole scrollable column, used only as a scroll target.
    private static let footerAnchor = "newGameSetupContent"

    #if DEBUG
    /// `-qaScrollNewGameToBottom`: parks the screen at the bottom so the half
    /// of it that is below the fold can be photographed. The short sleep is
    /// load-bearing - `scrollTo` before the content has been laid out lands on
    /// a height that is still growing and leaves the view part-way down.
    private func qaScrollToFooter(_ proxy: ScrollViewProxy) async {
        guard QALaunchFlag.scrollNewGameToBottom.isSet else { return }
        try? await Task.sleep(for: .milliseconds(400))
        proxy.scrollTo(Self.footerAnchor, anchor: .bottom)
    }
    #endif

    #if DEBUG
    /// What the `-qaShowNewGame*` flags open the screen on, so both the valid
    /// and the invalid state can be photographed without a way to tap.
    ///
    /// There is no touch injection on the simulator and SwiftUI presents no
    /// element tree to the accessibility APIs, so a screen that can only be
    /// reached by typing into it cannot be verified at all otherwise - see
    /// `QALaunchFlag`.
    private static func qaFixture() -> MatchSetup? {
        var valid = MatchSetup(
            seats: [
                MatchSetup.Seat(index: 0, isHuman: true, name: "Alex", civilization: .greece),
                MatchSetup.Seat(index: 1, isHuman: false, name: "", civilization: .rome),
                MatchSetup.Seat(index: 2, isHuman: false, name: "", civilization: .japan),
                MatchSetup.Seat(index: 3, isHuman: false, name: "", civilization: nil),
            ],
            victoryPointTarget: Ruleset.forMode(.classic).defaultVictoryPointTarget,
            randomizedBoard: true,
            randomizeSeatOrder: true
        )
        if QALaunchFlag.newGameThreeSeats.isSet {
            valid.resize(to: GameSetup.supportedPlayerCounts.lowerBound,
                         preferredName: "Alex", preferredCivilization: .greece)
        }
        if QALaunchFlag.navalMode.isSet {
            valid.mode = .naval
            valid.victoryPointTarget = 14
            valid.navalOptions = NavalOptions(fogEnabled: !QALaunchFlag.navalNoFog.isSet,
                resourceChoiceEnabled: !QALaunchFlag.navalNoResourceChoice.isSet,
                mapFamily: QALaunchOption.navalMapFamily)
            valid.difficulty = QALaunchFlag.navalExpert.isSet ? .expert : .classic
        }
        if QALaunchFlag.showNewGameInvalid.isSet {
            var invalid = valid
            // Whitespace-only, which A2.6 requires to read as empty.
            invalid.seats[0].name = "   "
            return invalid
        }
        let opensOnTheFixture = QALaunchFlag.showNewGame.isSet
            || QALaunchFlag.showNewGameOverwrite.isSet
            || QALaunchFlag.showNewGameCivilizationPicker.isSet
        guard opensOnTheFixture else { return nil }
        return valid
    }
    #endif
}

#Preview {
    NewGameSetupView(onStart: { _ in }, onCancel: {})
}

// MARK: - Seat role editing

private extension NewGameSetupView {
    /// Only a confirmed Ghost pick changes the seat. A canceled picker leaves
    /// the player and their place in the current setup intact.
    func setSeatRole(_ role: MatchSetup.Seat.Role, at index: Int) {
        refusal = nil
        if role == .ghost {
            openGhostPicker(at: index)
            return
        }
        guard role != setup.seats[index].role else { return }
        changeSeat(at: index, isHuman: role == .human)
    }

    func openGhostPicker(at index: Int) {
        guard canReplaceHuman(at: index) else { return }
        guard setup.mode == .classic, setup.variant == .standard else {
            refusal = "Ghosts play Classic only."
            return
        }
        guard !ghosts.isEmpty else {
            refusal = "No ghosts yet: a player's ghost joins after \(GhostStore.minimumGamesToPlay) finished Classic games."
            return
        }
        pickingGhostForSeat = index
    }

    func canReplaceHuman(at index: Int) -> Bool {
        if setup.seats[index].isHuman && setup.humanSeats.count == 1 {
            refusal = "Keep at least one Human seat."
            return false
        }
        return true
    }

    func changeSeat(at index: Int, isHuman: Bool, ghostID: String? = nil) {
        guard isHuman || canReplaceHuman(at: index) else { return }
        let humansBeforeEdit = setup.humanSeats
        if isHuman && humansBeforeEdit.count == 1 { soloIdentityDraft = humansBeforeEdit.first }
        setup.seats[index].isHuman = isHuman
        setup.seats[index].ghostID = ghostID
        setup.seats[index].opponentProfile = nil
        if humansBeforeEdit.count == 2 && setup.humanSeats.count == 1 { restoreSoloIdentity() }
    }

    func restoreSoloIdentity() {
        let identity = soloIdentityDraft.map { (name: $0.name, civilization: $0.civilization) }
            ?? (name: preferredName, civilization: preferredCivilization)
        Self.applyAppPreferences(to: &setup, preferredName: identity.name, preferredCivilization: identity.civilization)
        soloIdentityDraft = nil
    }

    func ghostPicker(for seatIndex: Int) -> some View {
        GhostPickerPopup(
            seatIndex: seatIndex,
            ghosts: ghosts,
            taken: Set(setup.seats.filter { $0.index != seatIndex }.compactMap(\.ghostID)),
            ratings: RatingStore.shared.load(),
            onSelect: { id in
                changeSeat(at: seatIndex, isHuman: false, ghostID: id)
                pickingGhostForSeat = nil
            },
            onCancel: { pickingGhostForSeat = nil }
        )
    }
}

private extension NewGameSetupView {
    /// Cancelling leaves the save intact; the parent replaces it only after
    /// this confirmation discloses the rating consequence of abandonment.
    var overwriteConfirmation: some View {
        ConfirmationPopupCard(
            title: "Replace your saved game?",
            message: "Starting a new game replaces the saved table. Its recording will be preserved."
                + (ratingLossOnReplacement ? " The unfinished game will count as a loss in its rating record." : ""),
            confirmTitle: "Start New Game",
            confirmIdentifier: AccessibilityID.NewGame.confirmOverwrite,
            onConfirm: { onStart(setup) },
            onCancel: { isConfirmingOverwrite = false }
        )
    }
}

/// The goal shares the existing heading row so it stays visible without
/// adding height to the compact phone configuration.
private struct NewGameVictoryHeading: View {
    let target: Int
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: 10) {
            SettingsSectionHeader(title: "Match Settings", titleColor: .white)
            Text(VictoryTargetText.compactGoal(target))
                .font(.system(size: dynamicTypeSize.isAccessibilitySize ? 17 : 13,
                              weight: .semibold, design: .serif))
                .foregroundStyle(CatanTheme.cityPennantGold)
                .fixedSize()
                .accessibilityLabel(VictoryTargetText.goal(target))
                .accessibilityIdentifier("new-game.victory-target")
        }
    }
}
