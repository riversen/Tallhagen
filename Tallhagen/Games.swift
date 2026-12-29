import SwiftUI

// The four activity screens. Mathematical rules live in MathLogic.swift and the state
// transitions in GameSessions.swift; these views add layout, animation, haptics, sound cues and speech.
// What a step or a solution sounds like comes from SessionTones, and GameFeedback and the window's
// stage play it: no view here plays a note, starts a celebration or stops a count itself.

// MARK: - Bygg tallet

struct BuildGameView: View {
    @AppStorage(StorageKey.speakNorwegian) private var voice = true
    @AppStorage(StorageKey.solvedTotal) private var solvedTotal = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.challengeHost) private var challenge
    @Environment(\.gardenStage) private var stage

    @State private var session: BuildSession
    @State private var isDropTargeted = false
    /// The piece that the last placing action added, until a piece is taken back or a new puzzle comes.
    /// Only its chip lands: no chip may squash merely because it has become the newest.
    @State private var landedPiece: UUID?
    /// Rises with every placed piece, so the landing plays once for each.
    @State private var landings = 0
    /// True when the last piece was dragged and let go, false when it was tapped into place.
    @State private var wasDropped = false
    /// A map node pins its range; free play follows the stored level.
    private let fixedLevel: LearningLevel?

    init(level: LearningLevel? = nil) {
        fixedLevel = level
        _session = State(initialValue: BuildSession(level: level ?? .stored()))
    }

    /// The colour of the piece laid as number `index` once the puzzle is solved: its chip and its part of
    /// the target share it, so the child sees which part of the target is which piece.
    static func pieceTint(_ index: Int) -> Color {
        let tints = [GardenStyle.teal, GardenStyle.orange, GardenStyle.blue, GardenStyle.purple]
        return tints[index % tints.count]
    }

    var body: some View {
        GameScaffold(
            title: "Bygg tallet",
            subtitle: "Velg brikker som til sammen blir måltallet.",
            tint: GardenStyle.teal,
            creature: .snail,
            // Attentive once the first piece is placed, happy while solved; a wrong piece
            // changes nothing.
            mood: session.isSolved ? .happy : (session.selected.isEmpty ? .idle : .thinking),
            progress: Double(session.currentTotal) / Double(max(session.target, 1))
        ) {
            targetPanel
            piecesSection

            if let feedback = session.feedback {
                StatusMessage(text: feedback, isSuccess: session.isSolved)
            }

            if session.isSolved {
                BigActionButton(
                    label: "Neste oppgave",
                    symbol: "arrow.right.circle.fill",
                    tint: GardenStyle.teal,
                    identifier: "game.next",
                    hint: "Lager et nytt måltall",
                    sound: .paper,
                    action: startNewPuzzle
                )
            } else {
                // One row where it fits (regular widths), stacked at compact widths or huge text.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) {
                        readPromptButton
                        hintButton
                        Spacer(minLength: 0)
                        restartButton
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        readPromptButton
                        hintButton
                        restartButton
                    }
                }
            }
        }
        .onAppear(perform: speakPromptIfEnabled)
    }

    private var readPromptButton: some View {
        SecondaryActionButton(
            label: "Les opp oppgaven",
            symbol: "speaker.wave.2.fill",
            tint: GardenStyle.teal,
            identifier: "game.readPrompt",
            action: readPromptAloud
        )
    }

    private var hintButton: some View {
        SecondaryActionButton(
            label: "Få et hint",
            symbol: "lightbulb.fill",
            tint: GardenStyle.teal,
            identifier: "build.hint",
            action: showHint
        )
    }

    private var restartButton: some View {
        SecondaryActionButton(
            label: "Start på nytt",
            symbol: "arrow.counterclockwise",
            tint: GardenStyle.teal,
            identifier: "build.restart",
            action: clearSelection
        )
    }

    private var targetPanel: some View {
        WhitePanel {
            VStack(spacing: 16) {
                Text("Kan du lage")
                    .font(.garden(.title3, weight: .semibold))
                    .foregroundStyle(GardenStyle.muted)

                Text("\(session.target)?")
                    .font(.display(72))
                    .foregroundStyle(GardenStyle.purple)
                    .accessibilityLabel("Måltallet er \(session.target)")
                    .accessibilityIdentifier("build.target")

                targetDots

                Divider().padding(.vertical, 8)

                Text("Ditt tall: \(session.currentTotal)")
                    .font(.display(28))
                    .monospacedDigit()
                    .foregroundStyle(GardenStyle.ink)
                    .contentTransition(.numericText())
                    .accessibilityIdentifier("build.currentTotal")
                    .solvedPop()
                    .popsWhenCounted("build.target", isActive: session.isSolved)

                selectedArea
            }
            .frame(maxWidth: .infinity)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 28)
                .strokeBorder(isDropTargeted ? GardenStyle.teal : .clear, lineWidth: 5)
        }
        .solvedGlow(tint: GardenStyle.teal, cornerRadius: 28)
        .dropDestination(for: String.self) { items, _ in
            guard let idString = items.first else { return false }
            return drop(idString)
        } isTargeted: { isTargeted in
            isDropTargeted = isTargeted && !session.isSolved
        }
    }

    /// The target as dots. A tap counts them and leaves the puzzle as it is. Once solved the same dots
    /// show the pieces, in the order they were laid and in the colours of their chips.
    private var targetDots: some View {
        CountedFrame("build.target", tap: .always, plan: {
            session.isSolved
                ? SessionTones.build(before: session, after: session, outcome: .solved)
                : SessionTones.given(build: session)
        }) { light in
            BeadGroup(
                segments: session.isSolved ? pieceSegments : [.init(count: session.target, tint: GardenStyle.purple)],
                diameter: 17,
                maxColumns: session.level.dotColumns,
                lighting: light
            )
        }
        .accessibilityIdentifier("build.targetDots")
    }

    private var pieceSegments: [BeadGroup.Segment] {
        session.selected.enumerated().map { index, piece in
            .init(count: piece.value, tint: Self.pieceTint(index))
        }
    }

    /// Tall enough for a chip holding the puzzle's largest piece, so the layout below the
    /// answer area stays put while pieces come and go.
    private var answerAreaHeight: CGFloat {
        let largest = session.puzzle.pieces.map(\.value).max() ?? 1
        return max(54, BeadGroup.height(forCount: largest, diameter: 7, maxColumns: session.level.dotColumns) + 31 + 4 + 12)
    }

    @ViewBuilder
    private var selectedArea: some View {
        if session.selected.isEmpty {
            Text("Dra brikker hit, eller trykk på dem nedenfor.")
                .font(.garden(.body))
                .foregroundStyle(GardenStyle.muted)
                .multilineTextAlignment(.center)
                .frame(minHeight: answerAreaHeight)
        } else {
            // Centred when the chips fit; a horizontal scroll at narrow widths instead of clipping.
            ViewThatFits(in: .horizontal) {
                chipRow
                ScrollView(.horizontal, showsIndicators: false) {
                    chipRow
                }
                // The scroll view is exactly as tall as a chip and would cut off a chip that hops. The mask
                // opens it upwards and downwards only: chips that do not fit still end at its sides.
                .scrollClipDisabled()
                .mask { Rectangle().padding(.vertical, -24) }
            }
            .frame(minHeight: answerAreaHeight)
        }
    }

    private var chipRow: some View {
        HStack(spacing: 8) {
            ForEach(Array(session.selected.enumerated()), id: \.element.id) { index, piece in
                if index > 0 {
                    Text("+")
                        .font(.display(22, weight: .bold))
                        .foregroundStyle(GardenStyle.muted)
                        .accessibilityHidden(true)
                }
                let tint = session.isSolved ? Self.pieceTint(index) : GardenStyle.teal
                Button {
                    remove(piece)
                } label: {
                    VStack(spacing: 4) {
                        Text("\(piece.value)")
                            .font(.display(26))
                            .foregroundStyle(GardenStyle.ink)
                        BeadGroup(count: piece.value, tint: tint, diameter: 7, maxColumns: session.level.dotColumns)
                    }
                    .frame(minWidth: 60, minHeight: 54)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
                    .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 15))
                }
                .buttonStyle(BouncyButtonStyle())
                .disabled(session.isSolved)
                .accessibilityLabel("Valgt brikke \(piece.value)")
                .accessibilityHint("Trykk for å ta brikken tilbake")
                .accessibilityIdentifier("build.selected.\(piece.value)")
                .landing(trigger: piece.id == landedPiece ? landings : 0, momentum: wasDropped)
                // From the third chip on they hop together, so that the last hop ends with the celebration.
                .solvedHop(order: min(index, 2))
            }
        }
    }

    private var piecesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Tallbrikker")
                .font(.garden(.title2, weight: .heavy))
                .foregroundStyle(GardenStyle.ink)
                .accessibilityAddTraits(.isHeader)

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 128, maximum: 190), spacing: 13, alignment: .top)],
                spacing: 13
            ) {
                ForEach(session.availablePieces) { piece in
                    let card = Button {
                        choose(piece)
                    } label: {
                        NumberPieceCard(number: piece.value, tint: GardenStyle.teal, compact: true, columns: session.level.dotColumns)
                    }
                    .buttonStyle(BouncyButtonStyle())
                    .disabled(session.isSolved)
                    .accessibilityHint("Trykk for å legge brikken til tallet ditt")
                    .accessibilityIdentifier("build.piece.\(piece.value)")
                    // `.disabled` does not stop drags, so attach the drag only while active.
                    if session.isSolved {
                        card
                    } else {
                        card.draggable(piece.id.uuidString)
                    }
                }
            }
        }
    }

    private func choose(_ piece: NumberPiece) {
        let before = session
        let outcome = withAnimation(Motion.spring(reduceMotion)) {
            let outcome = session.choose(piece)
            markLanding(of: piece.id, dropped: false, after: outcome)
            return outcome
        }
        respond(to: outcome, before: before)
    }

    private func drop(_ idString: String) -> Bool {
        guard let id = UUID(uuidString: idString) else { return false }
        let before = session
        let outcome = withAnimation(Motion.spring(reduceMotion)) {
            let outcome = session.choose(pieceID: id)
            markLanding(of: id, dropped: true, after: outcome)
            return outcome
        }
        respond(to: outcome, before: before)
        return outcome == .progress || outcome == .solved
    }

    /// Names the piece that was just placed as the one that lands. A refused piece changes nothing.
    private func markLanding(of id: UUID, dropped: Bool, after outcome: AnswerOutcome) {
        guard outcome == .progress || outcome == .solved else { return }
        landedPiece = id
        landings += 1
        wasDropped = dropped
    }

    private func remove(_ piece: NumberPiece) {
        let before = session
        let removed = withAnimation(Motion.spring(reduceMotion)) {
            landedPiece = nil
            return session.remove(piece)
        }
        if removed {
            // Spoken like any other step, so the remaining amount never goes stale aloud.
            GameFeedback.react(
                to: .progress,
                feedback: session.feedback,
                voiceEnabled: voice,
                tones: SessionTones.build(before: before, after: session, outcome: .progress),
                stage: stage
            )
        }
    }

    private func clearSelection() {
        withAnimation(Motion.spring(reduceMotion)) {
            session.clearSelection()
            landedPiece = nil
        }
        // Several pieces that go at once are no single quantity, so this step keeps the tick.
        GameFeedback.react(to: .progress, feedback: "Alle brikkene er tatt tilbake.", voiceEnabled: voice, stage: stage)
    }

    private func showHint() {
        session.showHint()
        if let feedback = session.feedback {
            VoiceOverAnnouncer.announce(feedback)
            NorwegianVoice.shared.say(feedback, enabled: voice)
        }
    }

    private func readPromptAloud() {
        NorwegianVoice.shared.say(session.prompt, enabled: true, deferToVoiceOver: false)
    }

    private func speakPromptIfEnabled() {
        NorwegianVoice.shared.say(session.prompt, enabled: voice)
    }

    private func startNewPuzzle() {
        withAnimation(Motion.quick(reduceMotion)) {
            session = BuildSession(level: fixedLevel ?? .stored())
            landedPiece = nil
        }
        speakPromptIfEnabled()
    }

    /// The stage reads the stored total and the map task's leaves, so both are brought up to date first.
    private func respond(to outcome: AnswerOutcome, before: BuildSession) {
        if outcome == .solved {
            solvedTotal += 1
        }
        challenge?.report(outcome)
        GameFeedback.react(
            to: outcome,
            feedback: session.feedback,
            voiceEnabled: voice,
            tones: SessionTones.build(before: before, after: session, outcome: outcome),
            stage: stage
        )
    }
}

// MARK: - Finn tallvennen

struct PairGameView: View {
    @AppStorage(StorageKey.speakNorwegian) private var voice = true
    @AppStorage(StorageKey.solvedTotal) private var solvedTotal = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.challengeHost) private var challenge
    @Environment(\.gardenStage) private var stage

    @State private var session: PairSession
    private let fixedLevel: LearningLevel?

    init(level: LearningLevel? = nil) {
        fixedLevel = level
        _session = State(initialValue: PairSession(level: level ?? .stored()))
    }

    var body: some View {
        GameScaffold(
            title: "Finn tallvennen",
            subtitle: "Finn tallet som passer sammen med det første.",
            tint: GardenStyle.orange,
            creature: .butterfly,
            mood: session.isSolved ? .happy : .idle
        ) {
            WhitePanel {
                VStack(spacing: 20) {
                    Text("Hvilket tall mangler?")
                        .font(.garden(.title2, weight: .bold))
                        .foregroundStyle(GardenStyle.muted)

                    equation
                    beads
                }
                .frame(maxWidth: .infinity)
            }
            .solvedGlow(tint: GardenStyle.orange, cornerRadius: 28)

            Text("Velg riktig tall")
                .font(.garden(.title2, weight: .heavy))
                .foregroundStyle(GardenStyle.ink)
                .accessibilityAddTraits(.isHeader)

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 150, maximum: 235), spacing: 14, alignment: .top)],
                spacing: 14
            ) {
                ForEach(session.choices, id: \.self) { choice in
                    let tried = session.triedChoices.contains(choice)
                    Button {
                        answer(choice)
                    } label: {
                        NumberPieceCard(
                            number: choice,
                            tint: GardenStyle.orange,
                            compact: true,
                            columns: session.level.dotColumns,
                            accessibilityLabel: "Tallet \(choice)",
                            isTried: tried
                        )
                    }
                    .buttonStyle(BouncyButtonStyle())
                    .disabled(session.isSolved)
                    .accessibilityHint(tried ? "Du har prøvd dette tallet" : "Trykk for å svare \(choice)")
                    .accessibilityIdentifier("pair.choice.\(choice)")
                }
            }

            if let feedback = session.feedback {
                StatusMessage(text: feedback, isSuccess: session.isSolved)
            }

            if session.isSolved {
                BigActionButton(
                    label: "Neste oppgave",
                    symbol: "arrow.right.circle.fill",
                    tint: GardenStyle.orange,
                    identifier: "game.next",
                    hint: "Lager et nytt regnestykke",
                    sound: .paper,
                    action: startNewPuzzle
                )
            } else {
                SecondaryActionButton(
                    label: "Les opp oppgaven",
                    symbol: "speaker.wave.2.fill",
                    tint: GardenStyle.orange,
                    identifier: "game.readPrompt",
                    action: readPromptAloud
                )
            }
        }
        .onAppear(perform: speakPromptIfEnabled)
    }

    /// One VoiceOver element: "18 pluss hvilket tall er 40", not five fragments.
    private var equation: some View {
        HStack(spacing: 13) {
            equationNumber("\(session.given)", tint: GardenStyle.orange)
            equationSign("+")
            equationNumber(session.isSolved ? "\(session.answer)" : "?", tint: GardenStyle.teal)
                // One beat after the solve: until then the question mark is still turning into the number,
                // and that change would hide the pop.
                .solvedPop(order: 1)
                .popsWhenCounted("pair.frame", isActive: session.isSolved)
            equationSign("=")
            equationNumber("\(session.target)", tint: GardenStyle.purple)
        }
        .minimumScaleFactor(0.5)
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(session.spokenEquation)
        .accessibilityIdentifier("pair.equation")
        .countAction("pair.frame") {
            session.isSolved ? SessionTones.pair(after: session, outcome: .solved) : nil
        }
    }

    /// A tap counts the given dots, never the empty slots: how many those are is the question. Once solved
    /// it counts on from the given dots through the answer's.
    private var beads: some View {
        CountedFrame("pair.frame", tap: .always, plan: {
            session.isSolved
                ? SessionTones.pair(after: session, outcome: .solved)
                : SessionTones.given(pair: session)
        }) { light in
            VStack(spacing: 10) {
                if session.isSolved {
                    BeadGroup(
                        segments: [
                            .init(count: session.given, tint: GardenStyle.orange),
                            .init(count: session.answer, tint: GardenStyle.teal),
                        ],
                        diameter: 18,
                        maxColumns: session.level.dotColumns,
                        lighting: light
                    )
                    Text("\(session.given) og \(session.answer) er \(session.target) til sammen.")
                        .font(.garden(.subheadline, weight: .semibold))
                        .foregroundStyle(GardenStyle.muted)
                } else {
                    BeadGroup(
                        count: session.given,
                        tint: GardenStyle.orange,
                        diameter: 18,
                        maxColumns: session.level.dotColumns,
                        placeholders: session.answer,
                        lighting: light
                    )
                    Text("Tell de tomme plassene.")
                        .font(.garden(.subheadline, weight: .semibold))
                        .foregroundStyle(GardenStyle.muted)
                }
            }
        }
    }

    private func equationNumber(_ value: String, tint: Color) -> some View {
        Text(value)
            .font(.display(43))
            .foregroundStyle(tint)
            .frame(minWidth: 52)
            .contentTransition(.numericText())
    }

    private func equationSign(_ sign: String) -> some View {
        Text(sign)
            .font(.display(31))
            .foregroundStyle(GardenStyle.ink)
    }

    private func readPromptAloud() {
        NorwegianVoice.shared.say(session.prompt, enabled: true, deferToVoiceOver: false)
    }

    private func speakPromptIfEnabled() {
        NorwegianVoice.shared.say(session.prompt, enabled: voice)
    }

    private func answer(_ choice: Int) {
        let outcome = withAnimation(Motion.spring(reduceMotion)) {
            session.answer(choice)
        }
        if outcome == .solved {
            solvedTotal += 1
        }
        challenge?.report(outcome)
        GameFeedback.react(
            to: outcome,
            feedback: session.feedback,
            voiceEnabled: voice,
            tones: SessionTones.pair(after: session, outcome: outcome),
            stage: stage
        )
    }

    private func startNewPuzzle() {
        withAnimation(Motion.quick(reduceMotion)) {
            session = PairSession(level: fixedLevel ?? .stored())
        }
        speakPromptIfEnabled()
    }
}

// MARK: - Del opp

struct SplitGameView: View {
    @AppStorage(StorageKey.speakNorwegian) private var voice = true
    @AppStorage(StorageKey.solvedTotal) private var solvedTotal = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.challengeHost) private var challenge
    @Environment(\.gardenStage) private var stage

    @State private var session: SplitSession
    private let fixedLevel: LearningLevel?

    init(level: LearningLevel? = nil) {
        fixedLevel = level
        _session = State(initialValue: SplitSession(level: level ?? .stored()))
    }

    var body: some View {
        GameScaffold(
            title: "Del opp",
            subtitle: "Alle prikkene skal være med, men de skal fordeles i to grupper.",
            tint: GardenStyle.purple,
            creature: .bee,
            // Attentive once the child has moved a group; a wrong check changes nothing.
            mood: session.isSolved ? .happy : (session.left == session.puzzle.startingLeft ? .idle : .thinking)
        ) {
            WhitePanel {
                VStack(spacing: 20) {
                    Text(GameCopy.splitTotal(session.total))
                        .font(.display(25))
                        .foregroundStyle(GardenStyle.ink)
                        .accessibilityIdentifier("split.total")

                    Text(GameCopy.splitWanted(session.wantedLeft))
                        .font(.garden(.title3, weight: .bold))
                        .foregroundStyle(GardenStyle.purple)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("split.wanted")

                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 18) {
                            splitGroup(isLeft: true, number: session.left, tint: GardenStyle.teal, title: "Venstre", identifier: "split.left")
                            Image(systemName: "plus")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(GardenStyle.muted)
                                .padding(.top, 56)
                                .accessibilityHidden(true)
                            splitGroup(isLeft: false, number: session.right, tint: GardenStyle.orange, title: "Høyre", identifier: "split.right")
                        }
                        .frame(minWidth: 2 * (BeadGroup.width(forCount: session.level.dotColumns, diameter: 17, maxColumns: session.level.dotColumns) + 48) + 60)
                        VStack(spacing: 14) {
                            splitGroup(isLeft: true, number: session.left, tint: GardenStyle.teal, title: "Venstre", identifier: "split.left")
                            Image(systemName: "plus")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(GardenStyle.muted)
                                .accessibilityHidden(true)
                            splitGroup(isLeft: false, number: session.right, tint: GardenStyle.orange, title: "Høyre", identifier: "split.right")
                        }
                    }
                    .frame(maxWidth: .infinity)

                    Text("\(session.left) + \(session.right) = \(session.total)")
                        .font(.display(31))
                        .monospacedDigit()
                        .foregroundStyle(GardenStyle.ink)
                        .contentTransition(.numericText())
                        .accessibilityLabel("\(session.left) pluss \(session.right) er \(session.total)")
                        .accessibilityIdentifier("split.equation")
                        .countAction("split.left") {
                            session.isSolved ? SessionTones.splitSolved(session) : nil
                        }
                        .solvedPop(order: 2, scale: 1.12)

                    Slider(
                        value: Binding(
                            get: { Double(session.left) },
                            set: { setLeft(Int($0.rounded())) }
                        ),
                        in: Double(session.leftRange.lowerBound)...Double(session.leftRange.upperBound),
                        step: 1
                    )
                    .tint(GardenStyle.purple)
                    .disabled(session.isSolved)
                    .accessibilityLabel("Velg hvor mange prikker som skal være til venstre")
                    .accessibilityValue("\(session.left) til venstre og \(session.right) til høyre")
                    .accessibilityIdentifier("split.slider")

                    HStack(spacing: 16) {
                        StepButton(
                            symbol: "minus.circle.fill",
                            title: "Én mindre",
                            tint: GardenStyle.purple,
                            isEnabled: session.canDecrease,
                            accessibilityLabel: "Én mindre til venstre",
                            identifier: "split.decrease"
                        ) {
                            adjust { $0.decrease() }
                        }

                        StepButton(
                            symbol: "plus.circle.fill",
                            title: "Én mer",
                            tint: GardenStyle.purple,
                            isEnabled: session.canIncrease,
                            accessibilityLabel: "Én mer til venstre",
                            identifier: "split.increase"
                        ) {
                            adjust { $0.increase() }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .solvedGlow(tint: GardenStyle.purple, cornerRadius: 28)

            if let feedback = session.feedback {
                StatusMessage(text: feedback, isSuccess: session.isSolved)
            }

            if session.isSolved {
                BigActionButton(
                    label: "Neste oppgave",
                    symbol: "arrow.right.circle.fill",
                    tint: GardenStyle.purple,
                    identifier: "game.next",
                    hint: "Lager en ny oppgave",
                    sound: .paper,
                    action: startNewPuzzle
                )
            } else {
                BigActionButton(
                    label: "Sjekk svaret",
                    symbol: "checkmark.circle.fill",
                    tint: GardenStyle.purple,
                    identifier: "split.check",
                    hint: "Sjekker om gruppene stemmer",
                    action: check
                )
                SecondaryActionButton(
                    label: "Les opp oppgaven",
                    symbol: "speaker.wave.2.fill",
                    tint: GardenStyle.purple,
                    identifier: "game.readPrompt",
                    action: readPromptAloud
                )
            }
        }
        .onAppear(perform: speakPromptIfEnabled)
    }

    /// What a tap on a group counts: that group as the child has set it, and once solved the solution again,
    /// left group first.
    private func groupPlan(isLeft: Bool) -> TonePlan {
        session.isSolved ? SessionTones.splitSolved(session) : SessionTones.given(split: session, left: isLeft)
    }

    /// `identifier` names the number for the tests and is also the track its dots are counted on.
    private func splitGroup(isLeft: Bool, number: Int, tint: Color, title: String, identifier: String) -> some View {
        VStack(spacing: 14) {
            Text(title)
                .font(.garden(.body, weight: .bold))
                .foregroundStyle(GardenStyle.muted)
                .accessibilityHidden(true)

            // One VoiceOver element per group: "Venstre: 12 prikker".
            Text("\(number)")
                .font(.display(43))
                .foregroundStyle(tint)
                .contentTransition(.numericText())
                .accessibilityLabel("\(title): \(GameCopy.dots(number))")
                .accessibilityIdentifier(identifier)
                // The dots are hidden from VoiceOver, so their action sits on the number.
                .countAction(identifier) { groupPlan(isLeft: isLeft) }
                .popsWhenCounted(identifier)

            CountedFrame(identifier, tap: .always, plan: { groupPlan(isLeft: isLeft) }) { light in
                BeadGroup(count: number, tint: tint, diameter: 17, maxColumns: session.level.dotColumns, lighting: light)
                    .frame(
                        minHeight: BeadGroup.height(forCount: session.total - 1, diameter: 17, maxColumns: session.level.dotColumns),
                        alignment: .top
                    )
            }
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 22))
    }

    private func setLeft(_ value: Int) {
        guard value != session.left else { return }
        let before = session
        withAnimation(Motion.quick(reduceMotion)) {
            session.setLeft(value)
        }
        // One note per step of the slider, like a notch on a scale; a fast drag is thinned out.
        GameFeedback.step(SessionTones.splitStep(before: before, after: session), voiceEnabled: voice, stage: stage)
    }

    private func adjust(_ change: (inout SplitSession) -> Void) {
        let before = session
        withAnimation(Motion.quick(reduceMotion)) {
            change(&session)
        }
        TouchFeedback.light()
        GameFeedback.step(SessionTones.splitStep(before: before, after: session), voiceEnabled: voice, stage: stage)
        // The amount lives in another element, so VoiceOver users hear the result here.
        VoiceOverAnnouncer.announce(session.spokenState)
    }

    private func readPromptAloud() {
        NorwegianVoice.shared.say(session.prompt, enabled: true, deferToVoiceOver: false)
    }

    private func speakPromptIfEnabled() {
        NorwegianVoice.shared.say(session.prompt, enabled: voice)
    }

    private func check() {
        let outcome = withAnimation(Motion.spring(reduceMotion)) {
            session.check()
        }
        if outcome == .solved {
            solvedTotal += 1
        }
        challenge?.report(outcome)
        GameFeedback.react(
            to: outcome,
            feedback: session.feedback,
            voiceEnabled: voice,
            tones: outcome == .solved ? SessionTones.splitSolved(session) : nil,
            stage: stage
        )
    }

    private func startNewPuzzle() {
        withAnimation(Motion.quick(reduceMotion)) {
            session = SplitSession(level: fixedLevel ?? .stored())
        }
        speakPromptIfEnabled()
    }
}

// MARK: - Tallverkstedet

struct WorkshopView: View {
    @AppStorage(StorageKey.learningLevel) private var storedLevel = LearningLevel.fallback.rawValue
    @AppStorage(StorageKey.speakNorwegian) private var voice = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.gardenStage) private var stage

    @State private var session = WorkshopSession(level: .stored())
    /// The width of the longer of the two button labels under the sum, at the reader's text size.
    @ScaledMetric(relativeTo: .title3) private var speakLabelWidth: CGFloat = 236

    var body: some View {
        GameScaffold(
            title: "Tallverkstedet",
            subtitle: "Utforsk tall på din egen måte. Det finnes ingen feil svar.",
            tint: GardenStyle.blue,
            creature: .hedgehog,
            // A tiny, reward-free nod when the biggest total is reached; it sniffs on every change.
            mood: session.total == session.maximum ? .happy : .idle,
            progress: Double(session.total) / Double(max(session.maximum, 1)),
            rewardFree: true
        ) {
            // Two columns where they fit (every full-screen iPad), stacked at compact widths.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 18) {
                    workshopGroups
                }
                .frame(minWidth: 2 * (BeadGroup.width(forCount: session.dotColumns, diameter: 18, maxColumns: session.dotColumns) + 48) + 18)
                VStack(spacing: 18) {
                    workshopGroups
                }
            }

            WhitePanel {
                VStack(spacing: 16) {
                    Text("Sammen blir det")
                        .font(.garden(.title3, weight: .semibold))
                        .foregroundStyle(GardenStyle.muted)

                    Text(session.equation)
                        .font(.display(45))
                        .foregroundStyle(GardenStyle.ink)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                        .accessibilityLabel(session.spokenEquation)
                        .accessibilityIdentifier("workshop.equation")

                    CountedFrame("workshop.total", tap: .always, plan: { SessionTones.given(workshop: session, part: 2) }) { light in
                        BeadGroup(
                            segments: [
                                .init(count: session.first, tint: GardenStyle.teal),
                                .init(count: session.second, tint: GardenStyle.orange),
                            ],
                            diameter: 18,
                            maxColumns: session.dotColumns,
                            lighting: light
                        )
                        .frame(
                            minHeight: BeadGroup.height(forCount: session.maximum, diameter: 18, maxColumns: session.dotColumns),
                            alignment: .top
                        )
                    }
                }
                .frame(maxWidth: .infinity)
            }

            // One row where it fits, so the second button takes no height of its own at regular widths. The two
            // share the row equally, so it fits only when the longer label has room in its half.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    speakButton
                    playButton
                }
                .frame(minWidth: 2 * (speakLabelWidth + 24) + 14)
                VStack(spacing: 12) {
                    speakButton
                    playButton
                }
            }

            Text(GameCopy.workshopInstruction(maximum: session.maximum))
                .font(.garden(.subheadline))
                .foregroundStyle(GardenStyle.muted)
                .padding(.horizontal, 4)
                .accessibilityIdentifier("workshop.instruction")
        }
        .onAppear {
            applyStoredLevel()
            NorwegianVoice.shared.say(GameCopy.workshopPrompt, enabled: voice)
        }
        .onChange(of: storedLevel, applyStoredLevel)
    }

    private var speakButton: some View {
        BigActionButton(
            label: "Les opp regnestykket",
            symbol: "speaker.wave.2.fill",
            tint: GardenStyle.blue,
            identifier: "workshop.speak",
            hint: "Leser regnestykket høyt på norsk"
        ) {
            // Explicit request from the child: speaks even when automatic feedback is off
            // and even while VoiceOver is running.
            NorwegianVoice.shared.say(session.spokenEquation, enabled: true, deferToVoiceOver: false)
        }
    }

    /// Counts the whole sum on the total frame, the two numbers in two voices. With sound off the dots count
    /// themselves in silence. A tool like the reading beside it: nothing is celebrated afterwards.
    private var playButton: some View {
        BigActionButton(
            label: "Spill regnestykket",
            symbol: "music.note",
            tint: GardenStyle.blue,
            identifier: "workshop.play",
            hint: "Spiller regnestykket som toner"
        ) {
            stage?.counter.run(SessionTones.workshopSum(session), start: .now, soundOn: voice, automatic: false)
        }
    }

    @ViewBuilder
    private var workshopGroups: some View {
        WorkshopGroup(
            name: "Første tall",
            spokenName: "det første tallet",
            number: session.first,
            largestNumber: session.maximum - 1,
            columns: session.dotColumns,
            tint: GardenStyle.teal,
            canDecrease: session.canDecreaseFirst,
            canIncrease: session.canIncrease,
            identifierPrefix: "workshop.first",
            plan: { SessionTones.given(workshop: session, part: 0) },
            onDecrease: { change { $0.decreaseFirst() } },
            onIncrease: { change { $0.increaseFirst() } }
        )

        WorkshopGroup(
            name: "Andre tall",
            spokenName: "det andre tallet",
            number: session.second,
            largestNumber: session.maximum - 1,
            columns: session.dotColumns,
            tint: GardenStyle.orange,
            canDecrease: session.canDecreaseSecond,
            canIncrease: session.canIncrease,
            identifierPrefix: "workshop.second",
            plan: { SessionTones.given(workshop: session, part: 1) },
            onDecrease: { change { $0.decreaseSecond() } },
            onIncrease: { change { $0.increaseSecond() } }
        )
    }

    private func change(_ mutation: (inout WorkshopSession) -> Void) {
        let before = session
        withAnimation(Motion.quick(reduceMotion)) {
            mutation(&session)
        }
        TouchFeedback.light()
        GameFeedback.step(SessionTones.workshopStep(before: before, after: session), voiceEnabled: voice, stage: stage)
        VoiceOverAnnouncer.announce(session.spokenEquation)
    }

    private func applyStoredLevel() {
        let maximum = LearningLevel.resolve(storedLevel).maximum
        if maximum != session.maximum {
            session.updateMaximum(maximum)
        }
    }
}

private struct WorkshopGroup: View {
    let name: String
    /// Definite form for spoken sentences: "fra det første tallet".
    let spokenName: String
    let number: Int
    /// Largest amount this group can show at the current level; reserves stable space.
    let largestNumber: Int
    let columns: Int
    let tint: Color
    let canDecrease: Bool
    let canIncrease: Bool
    /// Names the group's elements for the tests and is also the track its dots are counted on.
    let identifierPrefix: String
    /// What a tap on the dots counts: this group.
    let plan: () -> TonePlan
    let onDecrease: () -> Void
    let onIncrease: () -> Void

    var body: some View {
        WhitePanel {
            VStack(spacing: 14) {
                Text(name)
                    .font(.garden(.body, weight: .bold))
                    .foregroundStyle(GardenStyle.muted)
                    .accessibilityHidden(true)

                // One VoiceOver element per amount: "Første tall: 3 prikker".
                Text("\(number)")
                    .font(.display(56))
                    .foregroundStyle(tint)
                    .contentTransition(.numericText())
                    .accessibilityLabel("\(name): \(GameCopy.dots(number))")
                    .accessibilityIdentifier("\(identifierPrefix).value")
                    // The dots are hidden from VoiceOver, so their action sits on the number.
                    .countAction(identifierPrefix, plan: plan)

                CountedFrame(identifierPrefix, tap: .always, plan: plan) { light in
                    BeadGroup(count: number, tint: tint, diameter: 18, maxColumns: columns, lighting: light)
                        .frame(minHeight: BeadGroup.height(forCount: largestNumber, diameter: 18, maxColumns: columns), alignment: .top)
                }
                .accessibilityHidden(true)

                HStack(spacing: 15) {
                    StepButton(
                        symbol: "minus",
                        tint: tint,
                        isEnabled: canDecrease,
                        accessibilityLabel: "Ta bort én fra \(spokenName)",
                        identifier: "\(identifierPrefix).decrease",
                        action: onDecrease
                    )
                    StepButton(
                        symbol: "plus",
                        tint: tint,
                        isEnabled: canIncrease,
                        accessibilityLabel: "Legg til én på \(spokenName)",
                        identifier: "\(identifierPrefix).increase",
                        action: onIncrease
                    )
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Counted numerals

private extension View {
    /// Lets a numeral pop once when a count on `track` has come to its end.
    ///
    /// A numeral that names the solution passes `isActive` only while its puzzle is solved: a tap on the given
    /// dots counts on the same track and must not point at a number the child has yet to find.
    func popsWhenCounted(_ track: String, isActive: Bool = true) -> some View {
        modifier(CountedNumeral(track: track, isActive: isActive))
    }
}

private struct CountedNumeral: ViewModifier {
    let track: String
    let isActive: Bool
    @Environment(\.gardenStage) private var stage

    func body(content: Content) -> some View {
        if let stage {
            PoppingNumeral(counter: stage.counter, track: track, isActive: isActive, numeral: content)
        } else {
            content
        }
    }
}

/// The part that watches the count, so that a step draws the numeral again and nothing around it.
private struct PoppingNumeral<Numeral: View>: View {
    @ObservedObject var counter: CountAlong
    let track: String
    let isActive: Bool
    let numeral: Numeral
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var size: CGFloat = 1

    var body: some View {
        numeral
            .scaleEffect(isActive ? size : 1)
            // The number of counts that have ended on the track: it only rises.
            .onChange(of: counter.pops[track]) { pop() }
    }

    /// Up in 0.07 s and back on the pop spring. When calm nothing swells.
    private func pop() {
        let calm = reduceMotion || GardenStage.isFrozen
        guard isActive, !calm else { return }
        withAnimation(.easeOut(duration: 0.07)) {
            size = 1.15
        } completion: {
            withAnimation(Feel.pop(calm)) { size = 1 }
        }
    }
}
