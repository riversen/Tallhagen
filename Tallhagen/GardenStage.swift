import SwiftUI

// The stage of the singing garden (version 14): the one funnel through which a solved task is
// celebrated, the one overlay that draws the grass puff, the wave and the breeze, and the
// environment value that hands the window's stage to every screen. Each window has its own stage.

/// What the stage knows about the screen that holds it: its guide, whether it is free of rewards and its map task.
struct StageContext { var guide: GardenCreature?; var rewardFree = false; weak var host: ChallengeHost? }

/// The one particle effect that may be on screen at a time.
enum StageEffect: Equatable {
    case puff(id: Int, kind: PuffKind)                   // a solve: 1.1 s in the grass
    case wave(id: Int)                                   // a finished island on the map: 3.0 s in the grass
    case breeze(id: Int, seconds: Double)                // the completion card: the sky above the card
}

private extension StageEffect {
    /// How long a solve's puff and an island's wave are drawn, in seconds. `PuffField` moves their pieces for the
    /// same times.
    static let puffSeconds = 1.1, waveSeconds = 3.0

    /// How long the effect is on stage, in seconds; afterwards the overlay's clock is removed.
    var seconds: Double {
        switch self {
        case .puff: return Self.puffSeconds
        case .wave: return Self.waveSeconds
        case .breeze(_, let seconds): return seconds
        }
    }

    /// The seed of the effect's pieces: its number, so that no two effects in a row look alike.
    var seed: UInt64 {
        switch self {
        case .puff(let id, _), .wave(let id), .breeze(let id, _): return UInt64(truncatingIfNeeded: id)
        }
    }
}

/// What plays: observed only by guides and footer flowers, so that a note re-renders nothing else.
final class StageBand: ObservableObject {
    @Published var playingGuide: GardenCreature?         // set only for cells and tunes the stage starts, never for a toy tap
    @Published var guideNote = 0
    /// A new value for every nod. Its six lowest bits name the footer flowers that nod, flower 0 in the lowest bit.
    @Published var footerNod = 0

    /// The footer has three flowers in each corner, numbered 0 to 5.
    fileprivate static let footerFlowers = 6
}

/// The window's stage: owns the count-along, follows the task for the music and starts every celebration.
/// One per window, created by HomeView; used on the main thread.
///
/// Nothing here knows of a wrong answer: the stage hears of a refusal or a mistake only through `noteOutcome`,
/// which leaves its phase unchanged, so no celebration and no music can react to one.
final class GardenStage: ObservableObject {
    static let isFrozen = GardenStillness.isRequested(arguments: ProcessInfo.processInfo.arguments,
                                                      environment: ProcessInfo.processInfo.environment)
    static let showsProbe = ProcessInfo.processInfo.arguments.contains("-stageProbe")
    static var effectsEnabled = true                     // lever: false creates no particle effect at all
    static var cellsEnabled = true                       // lever: false plays no guide phrase after a solve or on a tap
    static var flowerChimes = false                      // reserved: not built in version 14

    let counter = CountAlong()
    let band = StageBand()
    private(set) var context = StageContext()
    private(set) var phase = TaskPhase.fresh             // not published: only the music follows it
    private(set) var epoch = 0                           // rises with every claim
    var cardTop: CGFloat?                                // global y of the completion card's top edge
    @Published private(set) var effect: StageEffect?
    @Published private(set) var solveToken = 0
    /// Only filled under -stageProbe: "puff", "count", "stop", "done", "cell", "breeze", "home", "replay".
    @Published private(set) var history: [String] = []

    /// When the effect on stage began: the overlay draws its pieces for the time that has passed since.
    fileprivate private(set) var effectStart = Date()
    private var effectCount = 0
    /// Takes the effect off the stage when it is over, which removes the overlay's clock.
    private var effectEnd: Task<Void, Never>?

    /// Rises whenever the stage lets go of what it had planned, so that work which comes back late knows that
    /// it is stale.
    private var moment = 0
    /// What waits for the voice to finish: the cell of a solve without a count-along, or the tune on the card.
    private var waiting: Waiting?
    private var waitClock: Task<Void, Never>?
    /// The cell that follows a finished count-along by a sixteenth.
    private var followUp: Task<Void, Never>?
    /// The timetable of the cell or tune on stage: its notes when it cannot sound, and its end.
    private var phraseClock: Task<Void, Never>?
    /// The engine's token of the stage's last cell or tune. It is kept when the timetable has ended: a cell rings
    /// on for a moment and the tune's chord for two seconds, and whatever resets the stage then must still fade it.
    private var phraseToken: Int?
    /// The cell of a toy tap, which sounds without a timetable: the trick is its motion.
    private var tapPhraseToken: Int?
    private var nods = 0
    /// How often each guide has been tapped: the rotation of its tricks and cells, kept in memory only.
    private var taps: [GardenCreature: Int] = [:]
    private var lastTap = Date.distantPast
    private var gateHandler = 0
    /// Since when the voice has been idle, as far as the stage has seen it; nil while it is busy.
    private var voiceIdleSince: Date? = .distantPast

    /// Something that waits until a moment has come and the voice is idle, and what to do then. `then` hears
    /// false when the voice was still busy at `giveUp`.
    private struct Waiting {
        let notBefore: Date
        let giveUp: Date
        let then: (_ idle: Bool) -> Void
    }

    /// A toy tap closer than this to the last one is ignored, in seconds.
    private static let tapGate = 0.6
    /// How long a solve's cell waits for the voice, in seconds: as long as a count-along does.
    private static let cellPatience = 12.0
    /// How long the card's tune waits for the voice, in seconds: the card's sentences are the longest in the app.
    private static let tunePatience = 30.0
    /// How often the stage looks at the voice for itself while something waits, in seconds.
    private static let lookEvery = 0.25
    /// A timer may wake a moment before its date by the wall clock; this much early still counts as on time.
    private static let earliness = 0.005

    init() {
        counter.onEvent = { [weak self] event in self?.record(event) }
        gateHandler = NorwegianVoice.shared.addGateHandler { [weak self] in self?.lookAtVoice() }
    }

    deinit {
        effectEnd?.cancel()
        waitClock?.cancel()
        followUp?.cancel()
        phraseClock?.cancel()
        // The voice keeps its handlers on the main thread.
        let handler = gateHandler
        if Thread.isMainThread {
            NorwegianVoice.shared.removeGateHandler(handler)
        } else {
            DispatchQueue.main.async { NorwegianVoice.shared.removeGateHandler(handler) }
        }
    }

    // Ownership: the screen that appears takes the stage; the screen that disappears lets go only if nobody else has taken it.

    /// A screen without a task appears: reset(), no context, a new epoch.
    func claim() -> Int {
        reset()
        context = StageContext()
        phase = .fresh
        epoch += 1
        return epoch
    }

    /// GameScaffold appears: claim(), then the context, the phase, the music place, the guide's phrases.
    func beginTask(_ context: StageContext) -> Int {
        let epoch = claim()
        self.context = context
        phase = startPhase
        enterTaskPlace()
        if let guide = context.guide {
            GardenMusic.shared.prepare(guide: guide.song)
        }
        return epoch
    }

    /// The scaffold's mood left .happy: reset(), the phase back to its start, the music place.
    func newPuzzle(ifEpoch: Int) {
        guard ifEpoch == epoch else { return }
        reset()
        phase = startPhase
        enterTaskPlace()
    }

    /// A screen disappears: nothing when the epoch is no longer the current one.
    func reset(ifEpoch: Int) {
        guard ifEpoch == epoch else { return }
        reset()
    }

    /// Count-along (cancelAll), flourish, phrase, effect, band, pending work.
    func reset() {
        counter.cancelAll()
        dropPlans()
        effectEnd?.cancel()
        effectEnd = nil
        if effect != nil { effect = nil }
    }

    // The funnel: called by GameFeedback only.

    /// phase = TaskPhase.after(outcome, from: phase); enters .task(phase, leaves:).
    /// A screen that is free of rewards stays at the phase it began with.
    func noteOutcome(_ outcome: AnswerOutcome) {
        guard !context.rewardFree else { return }
        let next = TaskPhase.after(outcome, from: phase)
        guard next != phase else { return }
        phase = next
        enterTaskPlace()
    }

    /// The one entry point of a task's celebration. At once: the objects' own celebration (`solveToken`), the grass
    /// puff, two nodding footer flowers and the flourish of the solution's plan. When the voice has finished: the
    /// count-along of the solution and, a sixteenth after it, one cell of the guide's tune. Nothing of it on a
    /// screen that is free of rewards or when the process is frozen, and after a map task's last solve only what
    /// happens at once, because the completion card follows.
    func solved(tones: TonePlan?, soundOn: Bool) {
        guard !context.rewardFree, !Self.isFrozen else { return }
        counter.cancel()
        dropPlans()
        // The call site has stored the new total already.
        let solvedTotal = UserDefaults.standard.integer(forKey: StorageKey.solvedTotal)
        solveToken += 1
        show { .puff(id: $0, kind: CelebrationPicker.kind(forSolved: solvedTotal)) }
        record("puff")
        nod(flowers: 0, 3)
        if let tones {
            counter.flourish(for: tones)
        }
        guard context.host?.run.isComplete != true else { return }

        let now = Date()
        let moment = self.moment
        let leaves = context.host?.run.solved
        // A plan without a step counts nothing: the guide then answers as it does where there is no plan.
        if let tones, !tones.steps.isEmpty, CountAlong.autoPlay {
            counter.run(tones, start: .afterSpeech(notBefore: now.addingTimeInterval(Juice.solved)),
                        soundOn: soundOn, automatic: true) { [weak self] finished in
                guard finished, let self, self.moment == moment else { return }
                self.followUp = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(NumberTones.sixteenth))
                    guard !Task.isCancelled, let self, self.moment == moment else { return }
                    self.answer(countAlongSeconds: tones.duration, leaves: leaves, solvedTotal: solvedTotal, soundOn: soundOn)
                }
            }
        } else if Self.cellsEnabled {
            wait(notBefore: now.addingTimeInterval(Juice.solved), patience: Self.cellPatience) { [weak self] idle in
                guard idle else { return }
                self?.answer(countAlongSeconds: nil, leaves: leaves, solvedTotal: solvedTotal, soundOn: soundOn)
            }
        }
    }

    // Other moments.

    /// The completion card has appeared: the breeze in the sky above it (which replaces what is left of the puff)
    /// and the card's music place; when the card's sentences have ended, the guide's whole tune with its final
    /// chord, and after the chord the ending. Nothing of it when the process is frozen.
    func cardAppeared(guide: GardenCreature, islandFinished: Bool, soundOn: Bool) {
        guard !Self.isFrozen else { return }
        dropPlans()
        show { .breeze(id: $0, seconds: islandFinished ? Juice.islandFinished : Juice.cardFinished) }
        record("breeze")
        GardenMusic.shared.enter(.card)
        wait(notBefore: Date().addingTimeInterval(Juice.solved), patience: Self.tunePatience) { [weak self] idle in
            guard let self else { return }
            if idle, Self.cellsEnabled {
                self.perform(.tune(guide.song), by: guide, soundOn: soundOn) {
                    GardenMusic.shared.enter(.ending)
                }
            } else {
                GardenMusic.shared.enter(.ending)
            }
        }
    }

    /// The map's replay: the grass wave. Nothing while a task holds the stage: the map's call can arrive in the
    /// half second after a tapped stone's task has appeared, and nothing decorative moves while a task is open.
    /// Sets the effect also when the process is frozen: nothing is drawn then, and the map, which makes no replay
    /// when frozen, never calls this.
    func islandBloomed() {
        guard context.guide == nil, context.host == nil, !context.rewardFree else { return }
        show { .wave(id: $0) }
    }

    /// The trick to play, as its index in `GuideTrick.tricks(for:)`; nil inside the 0.6 s gate.
    /// The guide also plays the next cell of its tune, but without a bob: the trick is the motion. While a cell
    /// or a tune of the stage's own is playing, the tap gets its trick alone, so that it cannot cut the tune short.
    func guideTapped(_ creature: GardenCreature, soundOn: Bool) -> Int? {
        let now = Date()
        let sinceLastTap = now.timeIntervalSince(lastTap)
        // A clock that was set back must not lock the toys.
        guard sinceLastTap >= Self.tapGate || sinceLastTap < 0 else { return nil }
        lastTap = now
        let tap = taps[creature, default: 0]
        taps[creature] = tap + 1
        if soundOn, Self.cellsEnabled, !Self.isFrozen, band.playingGuide == nil {
            tapPhraseToken = GardenMusic.shared.playPhrase(GuidePhrase.forTap(song: creature.song, tap: tap)) { _ in }
        }
        return CelebrationPicker.rotation(tap, of: GuideTrick.tricks(for: creature).count)
    }

    /// The probe: "home" when a homecoming starts, "replay" for the map.
    func note(_ event: String) {
        record(event)
    }

    // MARK: The music's place

    private var startPhase: TaskPhase { context.rewardFree ? .working : .fresh }

    /// Tells the music where the task stands. In a map task every solved task is a leaf, which adds a layer.
    private func enterTaskPlace() {
        GardenMusic.shared.enter(.task(phase, leaves: context.host?.run.solved ?? 0))
    }

    // MARK: The particle effect

    /// Puts an effect on stage in place of the one that is there, and takes it off again when it is over.
    private func show(_ make: (Int) -> StageEffect) {
        effectCount += 1
        let effect = make(effectCount)
        effectStart = Date()
        self.effect = effect
        effectEnd?.cancel()
        effectEnd = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(effect.seconds))
            guard !Task.isCancelled, let self, self.effect == effect else { return }
            self.effect = nil
        }
    }

    // MARK: Cells and the tune

    /// The guide's answer to a solve: one cell of its tune, or nothing when the count-along before it was long,
    /// the card follows, the screen has no guide or the lever is off.
    private func answer(countAlongSeconds: Double?, leaves: Int?, solvedTotal: Int, soundOn: Bool) {
        guard Self.cellsEnabled, let guide = context.guide,
              let cell = GuidePhrase.afterSolve(song: guide.song, leaves: leaves, solvedTotal: solvedTotal,
                                                countAlongSeconds: countAlongSeconds) else { return }
        record("cell")
        perform(cell, by: guide, soundOn: soundOn)
    }

    /// Plays a cell or the tune as the stage's own: the band names the guide, which bobs on each note while a
    /// footer flower nods. When the phrase cannot sound (sound or music off, VoiceOver, not rendered in time) the
    /// same timetable runs in silence.
    private func perform(_ phrase: GuidePhrase, by guide: GardenCreature, soundOn: Bool, then finish: (() -> Void)? = nil) {
        stopPhrases()
        let moment = self.moment
        let start = Date()
        band.playingGuide = guide
        if soundOn {
            phraseToken = GardenMusic.shared.playPhrase(phrase) { [weak self] note in
                guard let self, self.moment == moment else { return }
                self.noteSounded(note)
            }
        }
        let onsets = phrase.onsets
        let length: Double
        switch phrase {
        case .cell:
            length = phrase.writtenLength
        case .tune:
            // The tune's last onset is its final chord: an eighth later the chord has been rolled and rings.
            length = max(phrase.writtenLength, onsets.last ?? 0) + NumberTones.eighth
        }
        let silentOnsets = phraseToken == nil ? onsets : []
        phraseClock = Task { @MainActor [weak self] in
            for (note, onset) in silentOnsets.enumerated() where onset <= length {
                await Self.sleep(until: start.addingTimeInterval(onset))
                guard !Task.isCancelled, let self, self.moment == moment else { return }
                self.noteSounded(note)
            }
            await Self.sleep(until: start.addingTimeInterval(length))
            guard !Task.isCancelled, let self, self.moment == moment else { return }
            self.band.playingGuide = nil
            finish?()
        }
    }

    /// One note of the stage's phrase: the guide bobs and footer flower n nods on note n.
    private func noteSounded(_ note: Int) {
        band.guideNote += 1
        nod(flowers: CelebrationPicker.rotation(note, of: StageBand.footerFlowers))
    }

    /// Lets footer flowers nod once: one new value of `band.footerNod` that names them all.
    private func nod(flowers: Int...) {
        nods += 1
        var value = nods << StageBand.footerFlowers
        for flower in flowers where (0..<StageBand.footerFlowers).contains(flower) {
            value |= 1 << flower
        }
        band.footerNod = value
    }

    /// Stops the stage's cell or tune and a toy tap's cell, also one that only rings on after its written end, and
    /// takes the guide's name off the band. A phrase that has rung out is not touched: the engine fades by token.
    private func stopPhrases() {
        phraseClock?.cancel()
        phraseClock = nil
        if let token = phraseToken {
            GardenMusic.shared.cancelPhrase(token)
            phraseToken = nil
        }
        if let token = tapPhraseToken {
            GardenMusic.shared.cancelPhrase(token)
            tapPhraseToken = nil
        }
        if band.playingGuide != nil { band.playingGuide = nil }
    }

    /// Lets go of everything that is planned or playing apart from the count-along and the effect: what waits for
    /// the voice, the cell after a count-along, the phrase and its timetable.
    private func dropPlans() {
        moment += 1
        waiting = nil
        waitClock?.cancel()
        waitClock = nil
        followUp?.cancel()
        followUp = nil
        stopPhrases()
    }

    // MARK: Waiting for the voice

    /// Calls `then` once `notBefore` has come, the voice is idle (nothing audible, nothing queued, the hold over)
    /// and the music has come back from under it. The voice's gate handler is the signal; from `notBefore` on the
    /// stage also looks four times a second, so that a call which never comes cannot leave a cell or a tune
    /// waiting for ever. After `patience` seconds `then` is called instead with what the voice is doing then.
    private func wait(notBefore: Date, patience: Double, then: @escaping (_ idle: Bool) -> Void) {
        waiting = Waiting(notBefore: notBefore, giveUp: Date().addingTimeInterval(patience), then: then)
        waitClock?.cancel()
        waitClock = Task { @MainActor [weak self] in
            await Self.sleep(until: notBefore)
            while !Task.isCancelled, let pause = self?.pauseBeforeNextLook() {
                try? await Task.sleep(for: .seconds(pause))
            }
        }
    }

    /// Looks at the voice for what is waiting. Nil when nothing waits any more; otherwise how long to sleep before
    /// the next look: a quarter of a second, or less when the music is back from under the voice sooner.
    private func pauseBeforeNextLook() -> Double? {
        lookAtVoice()
        guard waiting != nil else { return nil }
        guard let idleSince = voiceIdleSince else { return Self.lookEvery }
        let untilBack = idleSince.addingTimeInterval(Ducking.releaseSeconds).timeIntervalSinceNow
        return untilBack > 0 ? min(Self.lookEvery, max(0.01, untilBack)) : Self.lookEvery
    }

    /// The voice's gate has moved, or it is time to look: notes since when the voice has been idle, and lets what
    /// is waiting go ahead when its moment has come.
    private func lookAtVoice() {
        let now = Date()
        let idle = NorwegianVoice.shared.isIdle
        if !idle {
            voiceIdleSince = nil
        } else if voiceIdleSince == nil {
            voiceIdleSince = now
        }
        guard let waiting else { return }
        guard waiting.notBefore.timeIntervalSince(now) <= Self.earliness else { return }
        // What waits is a phrase, and a phrase plays on the music's bus, which returns from under the voice over
        // `Ducking.releaseSeconds`: a phrase that began with that return would lose its first notes. A time
        // before the voice fell idle means that the clock was set back, and holds nothing up.
        let musicIsBack = voiceIdleSince.map { idleSince in
            let since = now.timeIntervalSince(idleSince)
            return since >= Ducking.releaseSeconds - Self.earliness || since < 0
        } ?? false
        guard musicIsBack || now >= waiting.giveUp else { return }
        self.waiting = nil
        waitClock?.cancel()
        waitClock = nil
        waiting.then(idle)
    }

    /// Sleeps until `date`; returns at once when it has passed or the task is cancelled.
    private static func sleep(until date: Date) async {
        let seconds = date.timeIntervalSinceNow
        guard seconds > 0 else { return }
        try? await Task.sleep(for: .seconds(seconds))
    }

    // MARK: The probe

    private func record(_ event: String) {
        guard Self.showsProbe else { return }
        history.append(event)
    }
}

/// The key behind `EnvironmentValues.gardenStage`.
private struct GardenStageKey: EnvironmentKey {
    static let defaultValue: GardenStage? = nil
}

extension EnvironmentValues {
    /// The window's stage. The default is nil: every feature is inert without it.
    var gardenStage: GardenStage? {
        get { self[GardenStageKey.self] }
        set { self[GardenStageKey.self] = newValue }
    }
}

/// The one overlay that draws the stage's particle effect; attached once per window, above the footer.
///
/// It takes no touches and is hidden from VoiceOver. While an effect is on stage it holds one clock and one canvas;
/// with no effect, when calm, in Low Power Mode or with the lever off it holds neither. Pieces are drawn only in
/// zones that hold no control: the two wings of the grass strip beside the sound capsule, and for the completion
/// card the band of sky above the card.
struct StageOverlay: View {
    @ObservedObject private var stage: GardenStage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    init(stage: GardenStage) {
        self.stage = stage
    }

    var body: some View {
        let calm = reduceMotion || GardenStage.isFrozen
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                if let effect = stage.effect, GardenStage.effectsEnabled, !calm,
                   !ProcessInfo.processInfo.isLowPowerModeEnabled {
                    let isPaused = scenePhase != .active
                    let field = Field(proxy)
                    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: isPaused)) { context in
                        Canvas { canvas, _ in
                            // A paused clock would leave its last picture standing: draw nothing instead.
                            guard !isPaused else { return }
                            let time = context.date.timeIntervalSince(stage.effectStart)
                            for piece in field.pieces(of: effect, after: time, cardTop: stage.cardTop) where piece.alpha > 0 {
                                Self.draw(piece, in: &canvas)
                            }
                        }
                    }
                    .accessibilityHidden(true)
                }
                if GardenStage.showsProbe {
                    probe
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .hiddenFromVoiceOver(unless: GardenStage.showsProbe)
    }

    /// The test-only element at the overlay's top leading corner: one point that carries the stage's history as
    /// its label. It lies on no control's centre, takes no touches and has no traits.
    private var probe: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(stage.history.joined(separator: " "))
            .accessibilityIdentifier("stage.probe")
    }

    /// The overlay's own measures: its size, the grass wings of the footer and where the window's top lies.
    private struct Field {
        let width, height: Double
        let grass: [StageZone]
        /// The overlay's top edge in the window's coordinates, in which the card reports its own.
        let top: Double

        init(_ proxy: GeometryProxy) {
            width = Double(proxy.size.width)
            height = Double(proxy.size.height)
            grass = PuffField.grassZones(width: width, height: height,
                                         bottomInset: Double(proxy.safeAreaInsets.bottom),
                                         footer: Double(GardenTuning.footerHeight))
            top = Double(proxy.frame(in: .global).minY)
        }

        /// The pieces of an effect `time` seconds after it began, in the overlay's own coordinates.
        func pieces(of effect: StageEffect, after time: Double, cardTop: CGFloat?) -> [PuffPiece] {
            switch effect {
            case .puff(_, let kind):
                return PuffField.pieces(kind, seed: effect.seed, zones: grass, at: time)
            case .wave:
                return PuffField.wave(seed: effect.seed, zones: grass, at: time)
            case .breeze(_, let seconds):
                let sky = PuffField.skyZone(width: width, height: height, cardTop: cardTop.map { Double($0) - top })
                if let sky {
                    return PuffField.breeze(seed: effect.seed, zone: sky, seconds: seconds, at: time)
                }
                // No sky above the card: the breeze is drawn as a wave in the grass, stretched to the breeze's length.
                guard seconds > 0 else { return [] }
                return PuffField.wave(seed: effect.seed, zones: grass, at: time * StageEffect.waveSeconds / seconds)
            }
        }
    }

    /// A petal: a capsule of 5 x 11 pt.
    private static let petal = Path(roundedRect: CGRect(x: -2.5, y: -5.5, width: 5, height: 11), cornerRadius: 2.5)
    /// A leaf: two arcs of 14 pt that meet in two points, 7 pt apart at the middle.
    private static let leaf: Path = {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: -7))
        path.addQuadCurve(to: CGPoint(x: 0, y: 7), control: CGPoint(x: 7, y: 0))
        path.addQuadCurve(to: CGPoint(x: 0, y: -7), control: CGPoint(x: -7, y: 0))
        path.closeSubpath()
        return path
    }()
    private static let leafRib: Path = {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: -4.5))
        path.addLine(to: CGPoint(x: 0, y: 4.5))
        return path
    }()
    /// The petal colours by `PuffPiece.colour`, and the green of a leaf.
    private static let colours: [Color] = [
        GardenStyle.petalPink, GardenStyle.sunGlow, GardenStyle.lilac, Color.white.opacity(0.95), GardenStyle.leaf,
    ]

    /// Draws one piece in the style of the garden's flowers: a petal with their faint ink outline, a leaf with
    /// their dark green outline and midrib. Never a disc, so nothing here can be taken for a counted dot.
    private static func draw(_ piece: PuffPiece, in context: inout GraphicsContext) {
        var layer = context
        layer.opacity = piece.alpha
        layer.translateBy(x: piece.x, y: piece.y)
        layer.rotate(by: .degrees(piece.turn))
        layer.scaleBy(x: piece.scale, y: piece.scale)
        let colour = colours[min(max(piece.colour, 0), colours.count - 1)]
        if piece.isLeaf {
            layer.fill(leaf, with: .color(colour))
            layer.stroke(leaf, with: .color(GardenStyle.leafDeep), lineWidth: 1)
            layer.stroke(leafRib, with: .color(GardenStyle.leafDeep.opacity(0.7)), lineWidth: 1)
        } else {
            layer.fill(petal, with: .color(colour))
            layer.stroke(petal, with: .color(GardenStyle.ink.opacity(0.14)), lineWidth: 1)
        }
    }
}

private extension View {
    /// Hides the view and everything in it from VoiceOver, unless the test-only probe inside it has to be read.
    /// The exception leaves the view as it is and never passes `false` to `accessibilityHidden`: that would
    /// show the canvas inside again, and an accessible canvas over the whole screen makes every control under
    /// it fail a UI test's hittable check while an effect runs (seen on iPadOS 26.5).
    @ViewBuilder
    func hiddenFromVoiceOver(unless isProbed: Bool) -> some View {
        if isProbed {
            self
        } else {
            accessibilityHidden(true)
        }
    }
}

extension GardenCreature {
    /// Whose cells and tune a guide plays: the snail's, the butterfly's, the bee's or the hedgehog's.
    var song: GardenSong {
        switch self {
        case .snail: return .snail
        case .butterfly: return .butterfly
        case .bee: return .bee
        case .hedgehog: return .hedgehog
        }
    }
}

extension View {
    /// A footer flower: 9 degrees about its base and back in 0.34 s.
    func footerNod(_ index: Int) -> some View {
        modifier(FooterNod(index: index))
    }

    /// The completion card tells the stage where its top edge is.
    func reportsCardTop() -> some View {
        modifier(CardTopReport())
    }
}

/// Lets a footer flower nod when the stage's band names it. Without a stage, and when calm, the flower is drawn as it is.
private struct FooterNod: ViewModifier {
    let index: Int
    @Environment(\.gardenStage) private var stage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if let stage, !(reduceMotion || GardenStage.isFrozen) {
            NoddingFlower(band: stage.band, index: index, flower: content)
        } else {
            content
        }
    }
}

/// One footer flower that watches the band. Only the flowers and the guides observe the band, so a note of a
/// phrase re-renders nothing else.
private struct NoddingFlower<Flower: View>: View {
    @ObservedObject var band: StageBand
    let index: Int
    let flower: Flower
    @State private var nods = 0

    var body: some View {
        flower
            .keyframeAnimator(initialValue: 0.0, trigger: nods) { flower, degrees in
                flower.rotationEffect(.degrees(degrees), anchor: .bottom)
            } keyframes: { _ in
                KeyframeTrack {
                    CubicKeyframe(9.0, duration: 0.12)
                    CubicKeyframe(0.0, duration: 0.22)
                }
            }
            .onChange(of: band.footerNod) { _, nod in
                if nod & (1 << index) != 0 { nods += 1 }
            }
    }
}

/// Reports the top edge of the completion card to the window's stage, and withdraws it when the card goes.
private struct CardTopReport: ViewModifier {
    @Environment(\.gardenStage) private var stage
    /// The edge as it was last measured. A card that was covered and is shown again has not moved, so nothing
    /// measures it anew: it reports this value when it appears.
    @State private var measured: CGFloat?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.frame(in: .global).minY
            } action: { top in
                measured = top
                stage?.cardTop = top
            }
            .onAppear {
                if let measured { stage?.cardTop = measured }
            }
            .onDisappear { stage?.cardTop = nil }
    }
}
