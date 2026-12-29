import SwiftUI
import AVFoundation
import UIKit

// Design tokens, the activity catalog, persistence keys, speech, sound cues, haptics and motion helpers.
// Keep voice handling in one place; use only Apple APIs available on iPadOS.

enum GardenStyle {
    static let paper = Color(red: 0.973, green: 0.970, blue: 0.941)
    static let ink = Color(red: 0.143, green: 0.203, blue: 0.251)
    // Tints are dark enough for small text on white and paper (WCAG AA, at least 4.5:1),
    // except orange (4.1:1), which is reserved for large numerals, icons and fills.
    static let muted = Color(red: 0.33, green: 0.39, blue: 0.41)
    static let teal = Color(red: 0.0, green: 0.48, blue: 0.44)
    static let orange = Color(red: 0.80, green: 0.36, blue: 0.14)
    static let purple = Color(red: 0.47, green: 0.34, blue: 0.74)
    static let blue = Color(red: 0.17, green: 0.45, blue: 0.72)
    static let yellow = Color(red: 0.980, green: 0.772, blue: 0.322)
    static let lightLine = Color(red: 0.861, green: 0.891, blue: 0.868)
}

extension Font {
    /// Child-facing sentences and labels. Follows Dynamic Type in the app's rounded style.
    static func garden(_ style: Font.TextStyle, weight: Font.Weight = .medium) -> Font {
        .system(style, design: .rounded, weight: weight)
    }

    /// Big numerals and display headings that keep a fixed size so quantities stay countable
    /// next to their dots. Pair with `minimumScaleFactor` where space is tight.
    static func display(_ size: CGFloat, weight: Font.Weight = .heavy) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

/// Where the hosted privacy policy lives: GitHub Pages, from `docs/privacy.html` in the public
/// repository riversen/Tallhagen (the text of `AppStore/privacy-policy/index.html` with the date
/// and contact filled in). Settings shows it as plain text, never as a link, because the app
/// opens nothing outside itself. `Tools/release.sh` refuses to archive unless it is an https
/// address, since App Review Guideline 5.1.1(i) wants the policy reachable in the app.
enum PrivacyPolicy {
    static let address = "https://riversen.github.io/Tallhagen/privacy.html"
}

/// UserDefaults keys. Do not rename them: children would lose their level and solved count.
enum StorageKey {
    static let learningLevel = "learningLevel"
    static let speakNorwegian = "speakNorwegian"
    static let solvedTotal = "solvedTotal"
    /// Version 8: stars per map node as "nodeID=stars,…" (see `MapProgress`). Unlocks are derived
    /// from it, so no second key exists; Settings resets it separately from `solvedTotal`.
    static let islandStars = "islandStars"
    /// Version 14: whether the garden's music plays, under the sound switch. A setting, not progress, so
    /// nothing resets it; an absent value means on.
    static let musicOn = "musicOn"
}

extension LearningLevel {
    /// The level saved on this iPad, or the fallback when nothing valid is stored.
    static func stored(in defaults: UserDefaults = .standard) -> LearningLevel {
        resolve(defaults.integer(forKey: StorageKey.learningLevel))
    }
}

enum GameKind: String, CaseIterable, Identifiable, Hashable {
    case build, pair, split, workshop

    var id: String { rawValue }

    var title: String {
        switch self {
        case .build: return "Bygg tallet"
        case .pair: return "Finn tallvennen"
        case .split: return "Del opp"
        case .workshop: return "Tallverkstedet"
        }
    }

    var subtitle: String {
        switch self {
        case .build: return "Legg sammen brikker til riktig tall"
        case .pair: return "Hvilket tall mangler?"
        case .split: return "Finn to deler av samme tall"
        case .workshop: return "Utforsk tall helt fritt"
        }
    }

    var tint: Color {
        switch self {
        case .build: return GardenStyle.teal
        case .pair: return GardenStyle.orange
        case .split: return GardenStyle.purple
        case .workshop: return GardenStyle.blue
        }
    }

    /// Stable identifier for UI tests.
    var accessibilityIdentifier: String { "home.game.\(rawValue)" }
}

struct BouncyButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1.0)
            .opacity(configuration.isPressed ? 0.9 : 1.0)
            .animation(Motion.quick(reduceMotion), value: configuration.isPressed)
    }
}

/// Brief, purposeful animations that step aside when Reduce Motion is on.
///
/// Every spatial animation in the app (springs, scale, hops, swaying scenery, symbol effects)
/// is gated through these helpers or through an explicit Reduce Motion branch. The single
/// permitted exception is a 0.4 s opacity-only crossfade of creature eyes, highlights and
/// halos in GardenCreatures.swift: the HIG asks for motion to be replaced by a fade, not for
/// a state change to appear with no transition at all.
enum Motion {
    static func spring(_ reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82)
    }

    static func quick(_ reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.2)
    }
}

/// What the voice chooser knows about one installed voice. Plain values, so the choice can be
/// tested without real AVFoundation voices.
struct VoiceCandidate: Equatable {
    let identifier: String
    /// BCP 47 tag as the system reports it, for example `nb-NO`.
    let language: String
    /// 1 = default (compact), 2 = enhanced, 3 = premium.
    let quality: Int
    /// False for Personal Voice and novelty voices, which never read to a child.
    let isUsable: Bool
}

/// On-device Norwegian speech. Uses the best Norwegian voice installed on the iPad: Bokmål
/// (`nb`) before any other Norwegian tag, then Premium over Enhanced over the compact default,
/// re-checked whenever the installed voices change (for example after a download in
/// Settings › Accessibility › Read & Speak › Voices). Siri's voices are not available to
/// apps. If no Norwegian voice is installed, the system default voice reads the phrase (and
/// may mispronounce it). Automatic speech steps aside while VoiceOver runs, because VoiceOver
/// already reads the same text through its announcements. The Les opp oppgaven and Les opp
/// regnestykket buttons speak anyway (`deferToVoiceOver: false`); `narrate`, behind Les opp
/// valgene and the map's Les opp, stays silent under VoiceOver, which reads menus itself.
///
/// Menus use `narrate`: an intro sentence followed by one phrase per choice. While a choice
/// is being spoken, `narratedItem` holds its identifier so the matching card can glow.
///
/// Since version 14 the voice also tells the rest of the app when it speaks (`isIdle`, `voiceAudible`,
/// `bedDucked` and the gate handlers), so that the garden's music and the count notes keep out of its
/// way, and it judges whether the synthesizer can be believed (`health`): one that has given up must
/// not hold the garden silent. Call everything on the main thread.
///
/// The installed voices are looked through off the main thread, because a system that has just been started
/// can take many seconds to list them, and the app would stand still for as long. Speech that is asked for
/// before the first answer is kept and asked for again when the answer is in; until then the synthesizer is
/// left alone.
final class NorwegianVoice: NSObject, ObservableObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    static let shared = NorwegianVoice()
    private let synthesizer = AVSpeechSynthesizer()

    /// Identifier of the menu choice being spoken right now, or nil between choices and when idle.
    @Published private(set) var narratedItem: String?
    /// The menu choice that a queued utterance names, by the utterance's serial number.
    private var narrationItems: [Int: String] = [:]

    /// When speech is queued, audible or just over (version 14), so that the music and the count notes
    /// can keep out of the voice's way. Not published: the menus observe this object, and a sentence
    /// that starts or ends must not re-evaluate them.
    private(set) var gate = SpeechGate()
    private var gateHandlers: [(id: Int, handler: () -> Void)] = []
    private var lastGateHandlerID = 0

    /// Whether the synthesizer can be believed when it claims to speak. One that has given up or hangs
    /// goes on claiming it, and the gate would hold the music back and refuse every count note for as
    /// long: the voice reports here what it hands over and what comes back, and frees the gate in the
    /// turn in which this judgement turns failing. Not published, for the gate's reason.
    private(set) var health = VoiceHealth()
    /// Every utterance that the health waits for, with its serial number. The object itself is kept: while
    /// it is here no other utterance can have its `ObjectIdentifier`, so what the synthesizer reports of
    /// one utterance is never taken for another's.
    private var handed: [ObjectIdentifier: (utterance: AVSpeechUtterance, id: Int)] = [:]
    private var lastUtteranceID = 0
    /// When the synthesizer is next asked whether it still speaks; nil while the gate holds no speech.
    private var pollDue: Double?
    /// The next date at which one of the gate's three answers changes by the clock alone, as it stood at the
    /// end of the last turn; nil when none lies ahead. It is kept from turn to turn and not asked for anew,
    /// because the gate only names dates that are still to come: a turn that ended just after such a date,
    /// before the timer had fired for it, would otherwise make the handlers miss it.
    private var deadlineDue: Double?
    /// The one timer of the gate and the health, armed for whatever comes due first.
    private var gateWork: DispatchWorkItem?
    /// True when the gate was told something in this turn: the handlers are called once, at the end of the turn.
    private var handlersDue = false
    /// Changes whenever the stop that an interruption notice has put off is no longer wanted: the synthesizer
    /// has been stopped in the meantime, a sentence that waits for the voice was asked for after the notice, or
    /// a later notice has put off a stop of its own.
    private var silenceGeneration = 0

    /// What the last search among the installed voices found; nil before the first answer, and also when the
    /// system has no Norwegian voice to give.
    private var cachedVoice: AVSpeechSynthesisVoice?
    /// False until the first search has answered, true for good afterwards. While it is false the synthesizer
    /// is neither told nor asked anything: it holds nothing, and any question to it could wait for the same
    /// slow start of the speech framework that the search waits for.
    private var voiceIsKnown = false
    /// True while a search runs. There is never more than one.
    private var searchRuns = false
    /// True when the installed voices changed while a search was running: its answer may be out of date, so
    /// one more search follows it.
    private var searchAgain = false
    /// The speech that was asked for before the voice was known, in order. Each entry makes its call again.
    private var held: [() -> Void] = []

    /// The best installed Norwegian voice as far as it is known. Reading it never asks the system.
    private var voice: AVSpeechSynthesisVoice? { cachedVoice }

    private override init() {
        super.init()
        synthesizer.delegate = self
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(availableVoicesDidChange),
            name: AVSpeechSynthesizer.availableVoicesDidChangeNotification,
            object: nil
        )
        // Nobody watches a sentence while the app is away or while other audio has interrupted it: the
        // voice stops itself there, so that nothing waits for a synthesizer that the system holds back,
        // and no sentence goes on after a return. Not when the app merely resigns active: Control Centre
        // or a banner must not cut a sentence.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appDidEnterBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(audioSessionWasInterrupted(_:)),
            name: AVAudioSession.interruptionNotification,
            object: nil
        )
        findVoice()
    }

    @objc private func availableVoicesDidChange() {
        onMain { self.findVoice() }
    }

    @objc private func appDidEnterBackground() {
        onMain { self.stop() }
    }

    @objc private func audioSessionWasInterrupted(_ notification: Notification) {
        let type = (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
            .flatMap(AVAudioSession.InterruptionType.init)
        guard type == .began else { return }
        onMain {
            // The speech framework handles the same notice on threads of its own, and a stop that reached the
            // synthesizer in this turn has locked those threads for good (seen on iPadOS 26.5: the synthesizer
            // then took no further sentence, and whoever asked it anything waited for ever). So the voice lets
            // go of what it waits for at once, which frees the gate, and silences the synthesizer a moment later.
            // Only if nothing else has stopped it by then (a sentence that is asked for after the notice stops
            // the old one itself, and is not this stop's to cut) and no later notice has come in between.
            self.halt(sparingSynthesizer: true)
            self.endTurn()
            self.silenceGeneration += 1
            let generation = self.silenceGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.silenceAfterInterruption) {
                if self.silenceGeneration == generation { self.stop() }
            }
        }
    }

    /// The voice's state belongs to the main thread: a notification that arrives elsewhere hops there first.
    private func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    /// True while the app is in the background. Nothing is handed to the synthesizer then: a sentence that is
    /// asked for after the app was left (a stone's completion sentence comes a second after its last task)
    /// would wait there for as long as the app is away, hold the gate, and count against the voice at the
    /// return. Such a sentence is never spoken; the screen shows it.
    private var appIsInBackground: Bool { UIApplication.shared.applicationState == .background }

    // MARK: Voice choice

    /// Picks the best Norwegian voice among `candidates`: Bokmål (`nb`) before any other
    /// Norwegian tag (`nn`, `no`), then the highest quality. Nil when none is installed.
    static func bestNorwegianVoice(among candidates: [VoiceCandidate]) -> VoiceCandidate? {
        candidates
            .filter { $0.isUsable && isNorwegian($0.language) }
            .max { lhs, rhs in
                (isBokmal(lhs.language) ? 1 : 0, lhs.quality) < (isBokmal(rhs.language) ? 1 : 0, rhs.quality)
            }
    }

    static func isNorwegian(_ language: String) -> Bool {
        let tag = language.lowercased()
        return tag.hasPrefix("nb") || tag.hasPrefix("nn") || tag.hasPrefix("no")
    }

    static func isBokmal(_ language: String) -> Bool {
        language.lowercased().hasPrefix("nb")
    }

    /// Looks for the best installed voice off the main thread and brings the answer back to it. The voice in
    /// use stays in use until then.
    private func findVoice() {
        guard !searchRuns else {
            searchAgain = true
            return
        }
        searchRuns = true
        DispatchQueue.global(qos: .userInitiated).async {
            let found = Self.installedNorwegianVoice()
            DispatchQueue.main.async { self.searchEnded(with: found) }
        }
    }

    /// Takes the answer of a search. The first one also releases the speech that waited for it: every call is
    /// made again as if its caller made it now, so what forbids speech is judged by the present state of the
    /// app, and a delay counts from now.
    private func searchEnded(with found: AVSpeechSynthesisVoice?) {
        cachedVoice = found
        searchRuns = false
        if searchAgain {
            searchAgain = false
            findVoice()
        }
        guard !voiceIsKnown else { return }
        voiceIsKnown = true
        // Emptied first: the first of these calls stops the voice like any other, and a stop empties the list.
        let requests = held
        held.removeAll()
        for request in requests { request() }
    }

    /// Keeps speech that was asked for before the voice is known. Like a sentence in the synthesizer's own queue
    /// it waits until it is spoken, replaced or stopped. The gate hears nothing of it: nobody knows when it will
    /// sound, so the music and the count notes play meanwhile.
    private func keep(replacing: Bool, _ request: @escaping () -> Void) {
        if replacing {
            held.removeAll()
            // As when `say` stops the synthesizer: a stop that an earlier interruption notice has put off is not
            // meant for this request.
            silenceGeneration += 1
        }
        held.append(request)
    }

    /// Asks the system for its list of voices, which can take many seconds: never call it on the main thread.
    private static func installedNorwegianVoice() -> AVSpeechSynthesisVoice? {
        let installed = AVSpeechSynthesisVoice.speechVoices()
        let candidates = installed.map { voice in
            VoiceCandidate(
                identifier: voice.identifier,
                language: voice.language,
                quality: qualityRank(voice.quality),
                isUsable: voice.voiceTraits.isDisjoint(with: [.isPersonalVoice, .isNoveltyVoice])
            )
        }
        if let best = bestNorwegianVoice(among: candidates),
           let voice = installed.first(where: { $0.identifier == best.identifier }) {
            return voice
        }
        return AVSpeechSynthesisVoice(language: "nb-NO")
    }

    private static func qualityRank(_ quality: AVSpeechSynthesisVoiceQuality) -> Int {
        switch quality {
        case .premium: return 3
        case .enhanced: return 2
        case .default: return 1
        @unknown default: return 0
        }
    }

    private func makeUtterance(_ phrase: String) -> AVSpeechUtterance {
        let utterance = AVSpeechUtterance(string: phrase)
        utterance.voice = voice
        utterance.rate = 0.48
        return utterance
    }

    /// Speaks `phrase` in place of whatever is being said. `delay` holds the sentence back for that many
    /// seconds, so that the notes of a step can sound before it.
    func say(_ phrase: String, enabled: Bool, deferToVoiceOver: Bool = true, after delay: TimeInterval = 0) {
        guard enabled, !phrase.isEmpty else { return }
        if deferToVoiceOver, UIAccessibility.isVoiceOverRunning { return }
        guard !appIsInBackground else { return }
        guard voiceIsKnown else {
            keep(replacing: true) {
                self.say(phrase, enabled: enabled, deferToVoiceOver: deferToVoiceOver, after: delay)
            }
            return
        }
        halt()
        let utterance = makeUtterance(phrase)
        if delay > 0 { utterance.preUtteranceDelay = delay }
        speak(utterance)
        endTurn()
    }

    /// Speaks after whatever is being said now instead of cutting it off: the completion
    /// sentence of a map node follows the last task's success sentence. Skipped like `say`.
    func sayAfterCurrent(_ phrase: String, enabled: Bool) {
        guard enabled, !phrase.isEmpty, !UIAccessibility.isVoiceOverRunning, !appIsInBackground else { return }
        guard voiceIsKnown else {
            keep(replacing: false) { self.sayAfterCurrent(phrase, enabled: enabled) }
            return
        }
        speak(makeUtterance(phrase))
        endTurn()
    }

    /// Reads a menu aloud: `intro` first, then every choice. Skipped when speech is off or
    /// VoiceOver is running (VoiceOver reads menus itself). `delay` holds back whatever is spoken
    /// first: the intro, or the first choice when there is no intro.
    func narrate(intro: String?, items: [(id: String, phrase: String)], enabled: Bool,
                 after delay: TimeInterval = 0) {
        guard enabled, !items.isEmpty, !UIAccessibility.isVoiceOverRunning, !appIsInBackground else { return }
        guard voiceIsKnown else {
            keep(replacing: true) { self.narrate(intro: intro, items: items, enabled: enabled, after: delay) }
            return
        }
        halt()
        var pendingDelay = max(0, delay)
        if let intro, !intro.isEmpty {
            let utterance = makeUtterance(intro)
            if pendingDelay > 0 { utterance.preUtteranceDelay = pendingDelay }
            pendingDelay = 0
            speak(utterance)
        }
        for item in items {
            let utterance = makeUtterance(item.phrase)
            utterance.preUtteranceDelay = max(0.2, pendingDelay)
            pendingDelay = 0
            speak(utterance, item: item.id)
        }
        endTurn()
    }

    /// Stops everything, including a running narration.
    func stop() {
        halt()
        endTurn()
    }

    // MARK: Speech gate

    /// True when no speech is queued or running and the short hold after the last sentence is over.
    var isIdle: Bool { gate.isIdle(at: Date().timeIntervalSinceReferenceDate) }

    /// True while speech is queued or running, from just before it becomes audible: no count note starts now.
    var voiceAudible: Bool { gate.voiceAudible(at: Date().timeIntervalSinceReferenceDate) }

    /// True while the music stays far back: from shortly before speech becomes audible until shortly after it.
    var bedDucked: Bool { gate.bedDucked(at: Date().timeIntervalSinceReferenceDate) }

    /// Registers `handler` to hear of every change of the gate and returns the identifier that removes it
    /// again. Call on the main thread; a handler looks at the three answers above and decides for itself.
    /// It is called on the main thread, after every event of the gate and whenever one of the three answers
    /// changes by the clock. A handler never speaks and never stops the voice: it is called from inside
    /// `say`, `narrate` and `stop`.
    @discardableResult
    func addGateHandler(_ handler: @escaping () -> Void) -> Int {
        lastGateHandlerID += 1
        gateHandlers.append((id: lastGateHandlerID, handler: handler))
        return lastGateHandlerID
    }

    func removeGateHandler(_ id: Int) {
        gateHandlers.removeAll { $0.id == id }
    }

    // MARK: Driving the gate and the health

    // Every way in (`say`, `sayAfterCurrent`, `narrate`, `stop`, what the synthesizer reports, the timer) is
    // one turn: it changes the voice's own state first and ends with `endTurn()`, which calls the handlers.
    // So no handler runs between a stop and the sentence that replaces what was stopped, or in the middle of
    // a narration that is being queued.

    /// The synthesizer is asked whether it still speaks this long after a sentence took the gate, and again
    /// and again while it says so: an end that is never reported must not leave the music ducked.
    private static let pollEvery = 8.0
    /// And this long after every end that it does report.
    private static let pollAfterEnd = 0.25
    /// The timer wakes this long after its date, so that the date has passed when the handlers look.
    private static let wakeMargin = 0.002
    /// The synthesizer is stopped this long after an audio interruption began, not in the turn of its notice.
    private static let silenceAfterInterruption = 0.25

    private var clock: Double { Date().timeIntervalSinceReferenceDate }

    /// Stops the synthesizer and forgets what was queued or kept, without calling a handler. The health hears of the
    /// stop before the synthesizer does, so whatever the synthesizer answers finds nothing waiting and is not
    /// taken for a failure. `sparingSynthesizer` forgets and frees the gate without a word to the synthesizer:
    /// for the turn of an interruption notice, in which it must not be touched.
    private func halt(sparingSynthesizer: Bool = false) {
        tell(.stopAsked, sparingSynthesizer: sparingSynthesizer)
        if !sparingSynthesizer { silenceSynthesizer() }
        held.removeAll()
        narrationItems.removeAll()
        if narratedItem != nil { narratedItem = nil }
        sendGate(.stop)
    }

    /// Stops the synthesizer at once. A stop that was put off after an interruption notice is then not wanted.
    /// Before the voice is known the synthesizer holds nothing and is not touched.
    private func silenceSynthesizer() {
        silenceGeneration += 1
        guard voiceIsKnown else { return }
        synthesizer.stopSpeaking(at: .immediate)
    }

    /// Hands `utterance` to the synthesizer. The health hears of it first, under a serial number that is
    /// never given twice. The gate hears of it only when it is the one utterance that waits and the voice is
    /// well: an utterance that is queued behind another has its delay from the end of the one before it, not
    /// from now, and the gate is held for it already. While the voice counts as failing a sentence is handed
    /// over all the same, because a voice that has recovered must be heard, but it does not take the gate.
    private func speak(_ utterance: AVSpeechUtterance, item: String? = nil) {
        lastUtteranceID += 1
        let id = lastUtteranceID
        handed[ObjectIdentifier(utterance)] = (utterance, id)
        tell(.handedOver(id: id, characters: utterance.speechString.count, delay: utterance.preUtteranceDelay))
        // Noted after the health was told: a turn to failing in that call clears the old choices, not this one.
        if let item { narrationItems[id] = item }
        if !health.isFailing, health.outstanding == 1, let delay = health.headDelay {
            sendGate(.request(delay: delay))
        }
        synthesizer.speak(utterance)
    }

    /// Reports one event to the health and acts in this turn if its judgement turns. Failing: the synthesizer
    /// has given up or hangs, so it is stopped, nothing of it is waited for any longer and the gate is freed.
    /// Well again: what is still queued behind the sentence that proved it is spoken by a voice that works,
    /// and takes the gate like any speech.
    private func tell(_ event: VoiceHealth.Event, sparingSynthesizer: Bool = false) {
        let turn = health.handle(event, at: clock)
        // The utterance objects are let go with their numbers, so only the few that the health waits for are kept.
        handed = handed.filter { health.waits($0.value.id) }
        switch turn {
        case .steady:
            break
        case .failed:
            if !sparingSynthesizer { silenceSynthesizer() }
            narrationItems.removeAll()
            if narratedItem != nil { narratedItem = nil }
            sendGate(.stop)
        case .recovered:
            if let delay = health.headDelay { sendGate(.request(delay: delay)) }
        }
    }

    /// Reports one event to the gate. The handlers hear of it at the end of the turn.
    private func sendGate(_ event: SpeechGate.Event) {
        let now = clock
        gate.handle(event, at: now)
        if case .request = event { pollDue = now + Self.pollEvery }
        if gate.startsAt == nil { pollDue = nil }
        handlersDue = true
    }

    /// Ends a turn: the handlers are called once if the gate was told anything in this turn or one of its
    /// deadlines has come (among them the end of the hold, when the voice is idle again and whatever waited
    /// for it starts), and the timer is armed for whatever comes due next. The handlers are called from a
    /// copy of their list, because a count-along that waited for the voice removes its own handler from
    /// inside the call.
    private func endTurn() {
        let now = clock
        if let due = deadlineDue, now >= due { handlersDue = true }
        if handlersDue {
            handlersDue = false
            let handlers = gateHandlers
            for entry in handlers { entry.handler() }
        }
        // Counted from before the handlers ran, so that a deadline which came while they looked is the next one.
        deadlineDue = gate.nextDeadline(after: now)
        armGateWork()
    }

    /// One timer for the three things that come due by the clock: the question to the synthesizer, the gate's
    /// next deadline and the end of the budget of the sentence that the health waits for. A date that has
    /// passed already is waited for no longer than the margin, so arming the timer again never loses one.
    private func armGateWork() {
        gateWork?.cancel()
        gateWork = nil
        guard let due = [pollDue, deadlineDue, health.nextLook].compactMap({ $0 }).min() else { return }
        let work = DispatchWorkItem { [weak self] in self?.gateWorkFired() }
        gateWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, due - clock) + Self.wakeMargin, execute: work)
    }

    /// The timer's turn: a look at the clock for the health, the question to the synthesizer if it is due,
    /// and, at the end of the turn, the handlers if one of the gate's deadlines has come.
    private func gateWorkFired() {
        gateWork = nil
        tell(.look)
        let now = clock
        if let due = pollDue, now >= due {
            // The synthesizer does not claim to speak in the pause between two queued sentences, or before a
            // sentence that is held back: while the health waits for an utterance, the voice is not done, and
            // the synthesizer is not even asked. Its answer waits for the speech framework's own threads, and
            // if those have locked each other the main thread would wait with them for good: so it is asked
            // only when nothing waits, which is a moment after it reported an end by itself.
            let speaking = health.outstanding > 0 || synthesizer.isSpeaking
            gate.handle(.poll(isSpeaking: speaking), at: now)
            // Still speaking: asked again later. Silent, but so soon after the start that the gate does not
            // believe it yet: asked again when that settle time is over, not eight seconds later.
            pollDue = gate.startsAt.map { speaking ? now + Self.pollEvery : max(now, $0 + SpeechGate.settle) }
            handlersDue = true
        }
        endTurn()
    }

    // MARK: AVSpeechSynthesizerDelegate

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            // Only for an utterance that still waits: the late start of one that was stopped lights no card.
            guard let id = self.handed[ObjectIdentifier(utterance)]?.id else { return }
            // The health hears of the start first. A start proves nothing about the voice by itself (a
            // synthesizer that cannot speak reports one too), but a sentence that never starts is a sign.
            self.tell(.started(id: id))
            self.narratedItem = self.narrationItems[id]
            self.endTurn()
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        narrationEnded(utterance, finished: true)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        narrationEnded(utterance, finished: false)
    }

    private func narrationEnded(_ utterance: AVSpeechUtterance, finished: Bool) {
        DispatchQueue.main.async {
            if self.narratedItem != nil { self.narratedItem = nil }
            // An utterance that is no longer kept was stopped or settled: the health has forgotten it as well,
            // and what the synthesizer reports of it says nothing about the voice.
            if let id = self.handed[ObjectIdentifier(utterance)]?.id {
                self.narrationItems[id] = nil
                self.tell(finished ? .finished(id: id) : .cancelled(id: id))
            }
            if self.gate.startsAt != nil {
                self.pollDue = min(self.pollDue ?? .infinity, self.clock + Self.pollAfterEnd)
            }
            self.endTurn()
        }
    }
}

enum TouchFeedback {
    static func light() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    static func gentleWarning() {
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
    }
}

/// Plays the quiet sound cues of `SoundRecipes` (version 12; six of them since version 14): a paper
/// slide for a choice, a tick for a change that sounds no count notes, a soft knock for a refused
/// move, a chime for a solved task, a faint applause for a finished task on Talløyene and one bell
/// note for every star earned. iPads have no haptic engine, so these sounds are what makes
/// a tap feel answered there. They follow the switch of the automatic speech (the sound button
/// and «Les opp på norsk», key `speakNorwegian`): with sound off nothing plays.
///
/// The audio session is ambient, so the cues and the speech mix with other apps' audio instead
/// of stopping it, and they respect the iPad's silent mode. The cues are rendered off the main
/// thread at launch; the engine starts with the first cue and pauses after six quiet seconds
/// and in the background, and it is rebuilt if the iPad's media services restart. Call `play` on
/// the main thread.
///
/// Since version 14 the garden's music and count notes (`GardenMusic`) play on the same engine, on
/// players of their own, and start it themselves when it rests. The cue player tells the music when
/// the engine is built, used or about to pause, and asks it before the idle pause, which waits while
/// music sounds. The four cue voices and their path are as before.
final class SoundCuePlayer: NSObject, @unchecked Sendable {
    static let shared = SoundCuePlayer()

    private var engine = AVAudioEngine()
    private let format = AVAudioFormat(standardFormatWithSampleRate: SoundRecipes.sampleRate, channels: 1)
    private var players: [AVAudioPlayerNode] = []
    /// When each voice finishes its cue (system uptime), so a new cue takes a free voice and never
    /// cuts a chime short.
    private var busyUntil: [TimeInterval] = []
    private var buffers: [SoundCue: [AVAudioPCMBuffer]] = [:]
    private var lastVariant: [SoundCue: Int] = [:]
    private var gate = SoundCueGate()
    private var idlePause: DispatchWorkItem?
    private var isPrepared = false

    /// Sets the ambient audio session and renders the cues. Called once, at launch.
    func prepare() {
        guard !isPrepared else { return }
        isPrepared = true
        try? AVAudioSession.sharedInstance().setCategory(.ambient)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(pauseEngine),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(mediaServicesWereReset),
            name: AVAudioSession.mediaServicesWereResetNotification,
            object: nil
        )
        DispatchQueue.global(qos: .utility).async {
            var rendered: [SoundCue: [[Float]]] = [:]
            for cue in SoundCue.allCases {
                rendered[cue] = (0..<cue.variants).map { SoundRecipes.samples(for: cue, variant: $0) }
            }
            let result = rendered
            DispatchQueue.main.async { self.install(result) }
        }
        // The garden's music shares this engine and this launch: it registers its observers and its
        // handler on the voice's gate now, and renders the count notes off the main thread.
        GardenMusic.shared.start()
    }

    /// Plays `cue`, unless sound is off or the same cue sounded a moment ago. Pass `enabled`
    /// when the caller already holds the sound setting; otherwise the stored setting is read.
    func play(_ cue: SoundCue, enabled: Bool? = nil) {
        let soundOn = enabled ?? Self.isSoundOn()
        // A required-reason API (system boot time), declared in PrivacyInfo.xcprivacy with reason
        // 35F9.1: it only measures the time between two cues inside the app.
        let now = ProcessInfo.processInfo.systemUptime
        guard let variants = buffers[cue], !variants.isEmpty, !players.isEmpty,
              gate.allows(cue, soundOn: soundOn, at: now) else { return }
        if !engine.isRunning {
            do { try engine.start() } catch { return }
        }
        // A random variant, never the same one twice in a row. The tick's variants are tones of the garden's
        // scale, and a tick stands for a change that is not a quantity: in random order a series of ticks
        // forms no tune and cannot be taken for a count, which runs up the scale.
        var variant = Int.random(in: 0..<variants.count)
        if variants.count > 1, variant == lastVariant[cue] { variant = (variant + 1) % variants.count }
        lastVariant[cue] = variant
        let buffer = variants[variant]
        // A free voice if there is one; otherwise the one that finishes first.
        let index = busyUntil.firstIndex { $0 <= now }
            ?? busyUntil.indices.min { busyUntil[$0] < busyUntil[$1] } ?? 0
        busyUntil[index] = now + Double(buffer.frameLength) / buffer.format.sampleRate
        let player = players[index]
        player.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
        if !player.isPlaying { player.play() }
        schedulePause()
        // A cue is a sign that the child is here, and the engine runs again: music that rested comes back.
        GardenMusic.shared.noteActivity()
    }

    /// Silences a cue that is still sounding (the chime or the applause) when sound is turned off.
    func stopAll() {
        guard engine.isRunning else { return }
        players.forEach { $0.stop() }
        busyUntil = busyUntil.map { _ in 0 }
    }

    /// The stored sound setting, shared with the sound button and «Les opp på norsk»; on by default.
    static func isSoundOn(in defaults: UserDefaults = .standard) -> Bool {
        guard defaults.object(forKey: StorageKey.speakNorwegian) != nil else { return true }
        return defaults.bool(forKey: StorageKey.speakNorwegian)
    }

    private func install(_ rendered: [SoundCue: [[Float]]]) {
        guard let format, players.isEmpty else { return }
        for (cue, variants) in rendered {
            buffers[cue] = variants.compactMap { Self.buffer(from: $0, format: format) }
        }
        attachPlayers()
        // The music hangs its own players on the engine before it is prepared.
        GardenMusic.shared.attach(to: engine)
        // Allocate the render resources now, so the first cue only has to start the hardware.
        engine.prepare()
    }

    /// Four voices, so a tick can sound while a chime is still ringing.
    private func attachPlayers() {
        guard let format else { return }
        for _ in 0..<4 {
            let player = AVAudioPlayerNode()
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            players.append(player)
            busyUntil.append(0)
        }
    }

    private static func buffer(from samples: [Float], format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return nil }
        for (index, sample) in samples.enumerated() {
            channel[index] = sample
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        return buffer
    }

    /// Pauses the engine after six quiet seconds, so no audio hardware stays busy while the child
    /// thinks; the next sound starts it again. While the garden's music holds the engine awake (its bed
    /// is audible, or a count note or a guide's phrase sounds) the pause is put off by six seconds more.
    /// The music calls this too, whenever it has started the engine or a sound of its own, so a pause is
    /// armed for as long as the engine runs.
    func schedulePause() {
        idlePause?.cancel()
        let work = DispatchWorkItem { [weak self] in
            if GardenMusic.shared.holdsEngineAwake { self?.schedulePause() } else { self?.pauseEngine() }
        }
        idlePause = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }

    @objc private func pauseEngine() {
        // The music hears of it first, on both ways here (the idle pause and the move to the background): it
        // silences its bus and stops its own players, and it knows by this call that the app paused the engine.
        GardenMusic.shared.engineWillPause()
        idlePause?.cancel()
        idlePause = nil
        // A cue cut off by the background must not resume when the next cue starts the engine.
        players.forEach { $0.stop() }
        busyUntil = busyUntil.map { _ in 0 }
        if engine.isRunning { engine.pause() }
    }

    /// After the iPad's media services restart, the engine and its voices are gone and the session
    /// has lost its settings: set the category again and build a new engine. The buffers stay valid.
    @objc private func mediaServicesWereReset() {
        DispatchQueue.main.async {
            try? AVAudioSession.sharedInstance().setCategory(.ambient)
            self.idlePause?.cancel()
            self.idlePause = nil
            self.engine = AVAudioEngine()
            self.players = []
            self.busyUntil = []
            if !self.buffers.isEmpty { self.attachPlayers() }
            // New nodes on the new engine, also when no cue has been rendered yet. Nothing restarts by itself.
            GardenMusic.shared.attach(to: self.engine)
        }
    }
}

/// Lets VoiceOver users hear feedback that appears on screen without moving focus.
/// High priority, so VoiceOver's own focus-change speech does not cut the sentence off.
enum VoiceOverAnnouncer {
    static func announce(_ text: String) {
        guard UIAccessibility.isVoiceOverRunning, !text.isEmpty else { return }
        var message = AttributedString(text)
        message.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(message).post()
    }
}

/// Shared reaction to an answer outcome: haptics, the notes of the step or a sound cue, VoiceOver
/// announcement and optional speech. The sounds and the speech follow the same sound setting (`voiceEnabled`).
/// Views still own the solved counter, so incrementing it stays visible at the call site.
///
/// Since version 14 this is also the one funnel to the window's stage: every outcome that is not ignored
/// ends a running count-along and is reported for the music's phase, and a solved task starts its
/// celebration there. The stage reads the stored solved total and the map task's run, so a view stores the
/// new total and reports the outcome to its challenge host before it calls `react`. `tones` are the notes
/// of a valid step, or of the solution when the task is solved.
enum GameFeedback {
    static func react(to outcome: AnswerOutcome, feedback: String?, voiceEnabled: Bool,
                      tones: TonePlan? = nil, stage: GardenStage? = nil) {
        guard outcome != .ignored else { return }
        stage?.counter.cancel()                 // a count-along never goes on counting a quantity that has just changed
        stage?.noteOutcome(outcome)             // the music's phase: only .progress and .solved move it
        var speechDelay = 0.0
        switch outcome {
        case .solved:
            TouchFeedback.success()
            SoundCuePlayer.shared.play(.chime, enabled: voiceEnabled)
            stage?.solved(tones: tones, soundOn: voiceEnabled)
        case .progress:
            TouchFeedback.light()
            var result = ToneResult.unavailable
            if let tones, voiceEnabled, feedback == nil || GardenMusic.strumBeforeSpeech {
                // What `say` would do a moment later, so that the notes do not meet a voice that is still
                // audible. Not while VoiceOver runs: `say` then returns before its own stop, and a reading
                // that was asked for with a read-aloud button must not be cut by the next valid step.
                if feedback != nil, !UIAccessibility.isVoiceOverRunning { NorwegianVoice.shared.stop() }
                result = GardenMusic.shared.play(tones, automatic: true)
                if case .played = result, feedback != nil {
                    speechDelay = min(Juice.speechGapCap, tones.span + 0.25)
                }
            }
            if result == .unavailable {
                SoundCuePlayer.shared.play(.tick, enabled: voiceEnabled)
            }
        case .rejected, .incorrect:
            TouchFeedback.gentleWarning()
            SoundCuePlayer.shared.play(.knock, enabled: voiceEnabled)
        case .ignored:
            return
        }
        guard let feedback else { return }
        VoiceOverAnnouncer.announce(feedback)
        NorwegianVoice.shared.say(feedback, enabled: voiceEnabled, after: speechDelay)
    }

    /// A step without a sentence (slider, steppers): the note, or the tick of version 13 when no note can sound.
    /// A thinned note (the slider's gate) is neither: nothing sounds and nothing is substituted.
    static func step(_ tones: TonePlan?, voiceEnabled: Bool, stage: GardenStage? = nil) {
        stage?.counter.cancel()
        stage?.noteOutcome(.progress)
        if let tones, voiceEnabled, GardenMusic.shared.play(tones, automatic: true) != .unavailable { return }
        SoundCuePlayer.shared.play(.tick, enabled: voiceEnabled)
    }
}
