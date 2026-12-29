import SwiftUI

// Talløyene: running one map node as a challenge. The host counts solved tasks and mistakes
// while an ordinary activity view plays its puzzles at the node's fixed range; `GameScaffold`
// swaps its title row for the minimal status strip below, and the completion card stores the
// stars under `StorageKey.islandStars`. Everything here is SwiftUI glue: the rules live in
// MathLogic.swift (`ChallengeRules`, `MapProgress`, `IslandMap`) and the state machine in
// GameSessions.swift (`ChallengeRun`).

/// Shared by the challenge screen and the activity it hosts. Activity views report every
/// `AnswerOutcome` here; the screen and the status strip observe the run.
final class ChallengeHost: ObservableObject {
    let node: MapNode
    @Published private(set) var run: ChallengeRun

    init(node: MapNode) {
        self.node = node
        self.run = ChallengeRun(taskCount: node.taskCount)
    }

    func report(_ outcome: AnswerOutcome) {
        guard !run.isComplete else { return }
        run.record(outcome)
    }

    func restart() {
        run = ChallengeRun(taskCount: node.taskCount)
    }
}

private struct ChallengeHostKey: EnvironmentKey {
    static let defaultValue: ChallengeHost? = nil
}

extension EnvironmentValues {
    /// Set while an activity plays inside a map node; nil on the free-play screens.
    var challengeHost: ChallengeHost? {
        get { self[ChallengeHostKey.self] }
        set { self[ChallengeHostKey.self] = newValue }
    }
}

extension MapGuide {
    /// The drawn guide that hosts the island.
    var creature: GardenCreature {
        switch self {
        case .snail: return .snail
        case .butterfly: return .butterfly
        case .bee: return .bee
        case .hedgehog: return .hedgehog
        }
    }
}

extension MapActivity {
    /// The activity's colour on the map, in the status strip and on the completion card.
    var tint: Color {
        switch self {
        case .build: return GardenStyle.teal
        case .pair: return GardenStyle.orange
        case .split: return GardenStyle.purple
        case .barBuild, .barSplit: return GardenStyle.blue
        case .placeValue: return GardenStyle.soil
        case .balance: return GardenStyle.tealDeep
        }
    }

    /// The free-play game whose icon the node carries, if the activity is one of the four.
    var gameKind: GameKind? {
        switch self {
        case .build: return .build
        case .pair: return .pair
        case .split: return .split
        case .barBuild, .barSplit, .placeValue, .balance: return nil
        }
    }
}

/// One map node on screen: the activity at the node's range, the run counted by the host,
/// and the completion card with the stars once every task is solved.
struct ChallengePlayView: View {
    let node: MapNode
    @StateObject private var host: ChallengeHost
    @AppStorage(StorageKey.islandStars) private var storedStars = ""
    @AppStorage(StorageKey.speakNorwegian) private var voice = true
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The window's stage, which plays the card's ceremony. Without one the card simply appears.
    @Environment(\.gardenStage) private var stage
    @State private var showingCompletion = false
    /// Changes on "Spill igjen" so the activity view starts over.
    @State private var attempt = 0
    /// The short wait before the card; cancelled when the child leaves or plays again.
    @State private var completionTask: Task<Void, Never>?
    /// How long `finish()` waited before the card, in seconds: the card's star cues keep clear of the chime by it.
    @State private var cardDelay = 1.1
    /// The title of the island that this run finished for the first time; nil after any other run.
    @State private var finishedIsland: String?

    init(node: MapNode) {
        self.node = node
        _host = StateObject(wrappedValue: ChallengeHost(node: node))
    }

    /// The island's guide, who hosts the card and plays its tune.
    private var guide: GardenCreature {
        (IslandMap.standard.island(containing: node)?.guide ?? .snail).creature
    }

    var body: some View {
        ZStack {
            activity
                .id(attempt)
                .environment(\.challengeHost, host)
                // Once the last task is solved nothing below starts a fifth one while the
                // card is on its way.
                .allowsHitTesting(!host.run.isComplete)
                .accessibilityHidden(showingCompletion)
            if showingCompletion {
                ChallengeCompletionCard(
                    stars: host.run.stars,
                    guide: guide,
                    tint: node.activity.tint,
                    island: finishedIsland,
                    cardDelay: cardDelay,
                    toMap: {
                        NorwegianVoice.shared.stop()
                        dismiss()
                    },
                    again: playAgain
                )
                // The dimming layer only fades; the white card brings its own drop.
                .transition(.opacity)
                .zIndex(1)
            }
        }
        .onChange(of: host.run.isComplete) { _, complete in
            if complete { finish() }
        }
        .onDisappear {
            completionTask?.cancel()
            completionTask = nil
        }
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
    }

    @ViewBuilder
    private var activity: some View {
        switch node.activity {
        case .build(let level): BuildGameView(level: level)
        case .pair(let level): PairGameView(level: level)
        case .split(let level): SplitGameView(level: level)
        case .barBuild, .barSplit: BarGameView(activity: node.activity)
        case .placeValue(let task, let level): PlaceValueView(task: task, level: level)
        case .balance(let phase): BalanceView(phase: phase)
        }
    }

    /// Stores the stars at once (the best result is kept), then shows the card after the child
    /// has seen the last puzzle's success. The completion sentence waits for the success
    /// sentence to finish, and names the island when this node was the last one missing on it.
    /// The stage starts the card's breeze and music, and plays the guide's tune after the
    /// sentences. Nothing happens if the child has left the node in the meantime.
    private func finish() {
        var progress = MapProgress(serialized: storedStars)
        let before = progress
        progress.record(stars: host.run.stars, for: node)
        storedStars = progress.serialized
        let finished = MapStops.finishedIsland(by: node, before: before, after: progress, in: IslandMap.standard)
        finishedIsland = finished?.title
        let delay = reduceMotion ? 0.2 : 1.1
        cardDelay = delay
        completionTask?.cancel()
        completionTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            // A child who left by VoiceOver in the meantime is on the map, which has taken the stage
            // before this screen is told that it disappeared.
            guard !Task.isCancelled, host.run.isComplete, !showingCompletion,
                  stage == nil || stage?.context.host === host else { return }
            withAnimation(Motion.spring(reduceMotion)) {
                showingCompletion = true
            }
            stage?.cardAppeared(guide: guide, islandFinished: finished != nil, soundOn: voice)
            SoundCuePlayer.shared.play(.applause, enabled: voice)
            var sentence = GameCopy.challengeComplete + " " + GameCopy.challengeResult(stars: host.run.stars)
            if let finished {
                sentence += " " + GameCopy.islandComplete(title: finished.title)
            }
            VoiceOverAnnouncer.announce(sentence)
            NorwegianVoice.shared.sayAfterCurrent(sentence, enabled: voice)
        }
    }

    private func playAgain() {
        // First of all: the tune, its ringing chord and the breeze end with the card.
        stage?.reset()
        completionTask?.cancel()
        completionTask = nil
        NorwegianVoice.shared.stop()
        SoundCuePlayer.shared.play(.paper, enabled: voice)
        withAnimation(Motion.quick(reduceMotion)) {
            showingCompletion = false
        }
        host.restart()
        attempt += 1
    }
}

/// The minimal status strip of a challenge: back to the map, the node number, one leaf per
/// task (filled when solved), the activity name and the island's guide. Replaces the title
/// row of `GameScaffold` while a challenge runs. The sound button stays in the footer.
struct ChallengeStatusStrip: View {
    @ObservedObject var host: ChallengeHost
    let tint: Color
    let creature: GardenCreature?
    let mood: CreatureMood
    let progress: Double

    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var showsExtras: Bool {
        horizontalSizeClass == .regular && dynamicTypeSize < .xxLarge
    }

    /// The island's guide, as on the map and on the completion card; the activity's own
    /// creature only for a node outside the standard map.
    private var guide: GardenCreature? {
        IslandMap.standard.island(containing: host.node)?.guide.creature ?? creature
    }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                NorwegianVoice.shared.stop()
                SoundCuePlayer.shared.play(.paper)
                dismiss()
            } label: {
                Image(systemName: "arrow.left")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(GardenStyle.ink)
                    .frame(width: 56, height: 48)
                    .background(.white, in: Capsule())
                    .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
            }
            .buttonStyle(BouncyButtonStyle())
            .accessibilityLabel(GameCopy.challengeToMap)
            .accessibilityIdentifier("challenge.back")

            Text("\(host.node.number)")
                .font(.display(24))
                .monospacedDigit()
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(tint, in: Circle())
                .accessibilityLabel(GameCopy.mapNode(number: host.node.number, title: host.node.activity.title))
                .accessibilityIdentifier("challenge.node")

            HStack(spacing: 6) {
                ForEach(0..<host.run.taskCount, id: \.self) { index in
                    Image(systemName: index < host.run.solved ? "leaf.fill" : "leaf")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(index < host.run.solved ? tint : GardenStyle.muted.opacity(0.55))
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(.white, in: Capsule())
            .animation(Motion.quick(reduceMotion), value: host.run.solved)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(host.run.progressText)
            .accessibilityIdentifier("challenge.progress")

            if showsExtras {
                Text(host.node.activity.title)
                    .font(.garden(.subheadline, weight: .bold))
                    .foregroundStyle(GardenStyle.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .background(.white, in: Capsule())
                    .accessibilityHidden(true)
            }

            Spacer(minLength: 0)

            if showsExtras, let guide {
                // Through the wrapper the guide bobs on the notes of its cell after a solve. It is no
                // toy while a task runs, so it takes no touches.
                ToyCreature(creature: guide, mood: mood, size: 64)
                    .environment(\.creatureProgress, progress)
            }
        }
    }
}

/// Shown over the activity when every task of a node is solved: the island's guide, the
/// earned stars (popping in one by one unless Reduce Motion is on), the spoken summary, a line
/// for an island that is finished now, and the way back to the map or into the node again.
///
/// The card drops in, its guide turns happy a moment later and may be tapped for a trick (no
/// task runs any more), and it tells the stage where its top edge is, so that the breeze stays
/// in the sky above it. The layout is final from the first frame. The two buttons look ready from then on
/// too, but they take no touches for the first `touchHold` seconds.
struct ChallengeCompletionCard: View {
    let stars: Int
    let guide: GardenCreature
    let tint: Color
    /// The title of the island that this node finished, or nil.
    let island: String?
    /// How long after the last solve the card appeared, in seconds.
    let cardDelay: Double
    let toMap: () -> Void
    let again: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(StorageKey.speakNorwegian) private var voice = true
    /// The guide is created at rest and turns happy a moment later, because its hop or flight
    /// answers the change. In a frozen process nothing starts by itself: it is happy from the start.
    @State private var shownHappy = GardenStage.isFrozen
    /// The buttons come to stand where the next-task button stood a moment ago, and a child who taps there
    /// means that one: until this turns true a touch on them does nothing. Only touches are held back.
    /// VoiceOver finds the buttons and activates them at once.
    @State private var takesTouches = false
    /// How long the buttons take no touches, in seconds after the card appeared. The same with Reduce Motion,
    /// where the card comes even sooner after the solve.
    private static let touchHold = 1.0
    /// A screen whose safe height is below this has no room for the island's line in the full-sized card.
    private static let shortHeight: CGFloat = 760

    var body: some View {
        let calm = reduceMotion || GardenStage.isFrozen
        ZStack {
            // Dims and blocks the solved puzzle underneath.
            GardenStyle.ink.opacity(0.28)
                .ignoresSafeArea()
                .accessibilityHidden(true)

            GeometryReader { proxy in
                // Where the height is short (an iPad mini on its side) a card with an island's line would
                // end under the footer's grass: it is drawn tighter there, and clear of the footer.
                let isShort = island != nil && proxy.size.height < Self.shortHeight
                VStack(spacing: isShort ? 12 : 18) {
                    ToyCreature(creature: guide, mood: shownHappy ? .happy : .idle, size: isShort ? 64 : 96, toy: true)

                    Text(GameCopy.challengeComplete)
                        .font(.display(32))
                        .foregroundStyle(GardenStyle.ink)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.7)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("challenge.complete")

                    // When calm the stars are there at once, and their cues wait until the chime of the
                    // last solve has ended, 1.1 s after it.
                    CountedStars(
                        stars: stars,
                        soundOn: voice,
                        firstCue: calm ? max(0, 1.1 - cardDelay) : 0.25,
                        spacing: calm ? 0.17 : 0.22
                    )
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(GameCopy.stars(stars))

                    Text(GameCopy.challengeResult(stars: stars))
                        .font(.garden(.title3, weight: .semibold))
                        .foregroundStyle(GardenStyle.ink)
                        .accessibilityIdentifier("challenge.stars")

                    if let island {
                        Text(GameCopy.islandComplete(title: island))
                            .font(.garden(.title3, weight: .semibold))
                            .foregroundStyle(GardenStyle.ink)
                            .multilineTextAlignment(.center)
                            .minimumScaleFactor(0.7)
                            .accessibilityIdentifier("challenge.island")
                    }

                    BigActionButton(
                        label: GameCopy.challengeToMap,
                        symbol: "map.fill",
                        tint: tint,
                        identifier: "challenge.toMap",
                        hint: "Går tilbake til Talløyene",
                        sound: .paper,
                        action: toMap
                    )
                    .allowsHitTesting(takesTouches)

                    SecondaryActionButton(
                        label: GameCopy.challengeAgain,
                        symbol: "arrow.counterclockwise",
                        tint: tint,
                        identifier: "challenge.again",
                        action: again
                    )
                    .allowsHitTesting(takesTouches)
                }
                .padding(30)
                .frame(maxWidth: 440)
                .background(.white, in: RoundedRectangle(cornerRadius: 32))
                .overlay {
                    RoundedRectangle(cornerRadius: 32)
                        .strokeBorder(GardenStyle.lightLine, lineWidth: 1.2)
                }
                .cardDropIn()
                // Outside the drop, which only moves the drawing: the edge is the one the card comes to rest at.
                .reportsCardTop()
                .padding(isShort ? 8 : 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, isShort ? GardenTuning.footerHeight : 0)
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(0.15))
            guard !Task.isCancelled else { return }
            shownHappy = true
            try? await Task.sleep(for: .seconds(Self.touchHold - 0.15))
            guard !Task.isCancelled else { return }
            takesTouches = true
        }
    }
}
