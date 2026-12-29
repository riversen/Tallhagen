import AVFoundation
import UIKit

// The garden's music and count notes on the cue player's audio engine (version 14): two buses and
// their players, the stems started on one sample, volume ramps, ducking under speech and the
// audio lifecycle. A plain class used on the main thread, like `SoundCuePlayer`.

/// What became of a tone plan that was handed to the music.
enum ToneResult: Equatable {
    case played(token: Int)                // accepted: it will sound, unless a newer plan or a cancel drops it first
    case thinned                           // a step note inside the slider's gate: nothing sounds, and that is not a failure
    case unavailable                       // cannot sound: the caller plays the cue of version 13
}

/// Plays the looping bed, the count notes and the guides' phrases, and keeps all of them behind the voice.
///
/// The nodes hang on the cue player's engine and leave its four voices alone: five stem players and two
/// phrase players feed a music bus, three tone players feed a tone bus, and both buses feed the main mixer.
/// The music bus is the one handle for everything that silences music (speech, the switches, VoiceOver,
/// another app's audio, leaving the app, sleep); a stem's own volume only carries the mix of the place.
///
/// Three rules hold everywhere in this file. A player that may be sounding is faded before it is stopped,
/// because a stop cuts the wave where it stands, and that is a click. Nothing is rendered on the main thread
/// except a short tone plan. And every failure is silent: the bed or the note is left out, `play` answers
/// `.unavailable` so that its caller plays the cue of version 13, and the next `refresh()` tries again.
///
/// Not a main actor, because `GameFeedback.react` is a plain static function. Call everything on the main
/// thread; notifications and rendered buffers that arrive elsewhere hop to the main queue first.
final class GardenMusic: NSObject, @unchecked Sendable {
    static let shared = GardenMusic()

    // Levers. All are plain statics so one line turns a layer off.

    /// False: no node attached, nothing rendered: the audio of version 13 exactly.
    static var isEnabled = true
    /// False: a step that is followed by a sentence keeps the tick.
    static var strumBeforeSpeech = true
    /// True takes the music to silence under speech instead of far back, for a device on which the synthesizer
    /// disturbs a sounding engine. Either way the bed never starts before the voice is idle.
    static var pausesBedForSpeech = false
    static var usesBeatGrid = false        // reserved: not built in version 14

    /// Whether the music is switched on in Settings; an absent value means on.
    static func isMusicOn(in defaults: UserDefaults = .standard) -> Bool {
        guard defaults.object(forKey: StorageKey.musicOn) != nil else { return true }
        return defaults.bool(forKey: StorageKey.musicOn)
    }

    // MARK: State

    /// The nodes made for one engine. A node belongs to the engine it was attached to, so every attach makes a new set.
    private struct Graph {
        let musicBus: AVAudioMixerNode
        let toneBus: AVAudioMixerNode
        let stems: [AVAudioPlayerNode]            // by StemRole.rawValue
        let phrases: VoicePool
        let tones: VoicePool
    }

    /// Where the five stems stand.
    private enum Bed {
        case off                                  // the players are stopped
        case starting                             // the start is under way: the bus is going to 0 or is there
        case playing                              // the loops are scheduled: they run, or they are paused with the engine
        case leaving                              // the bus is going to 0; then the players stop
    }

    /// A tone plan that was accepted and does not sound yet: it is being mixed, or every tone player is still fading.
    private struct PendingPlan {
        let token: Int
        var buffer: AVAudioPCMBuffer?
        let started: ((Date?) -> Void)?
    }

    /// A phrase that was accepted and does not sound yet: it is being rendered, or both phrase players are still fading.
    private struct PendingPhrase {
        let token: Int
        let phrase: GuidePhrase
        var buffer: AVAudioPCMBuffer?
    }

    /// How long each fade takes, in seconds.
    private enum FadeTime {
        static let bedIn = 1.2                    // the stems after a start from their first bar
        static let bedBack = 0.8                  // loops that ran on in silence, or go on after a pause of the engine
        static let bedOut = 0.4                   // VoiceOver, the music switch, another app's audio, a lost route, memory
        static let leadSwap = 0.35                // before another place's lead is loaded
        static let beforeStart = 0.08             // so that a stop never meets a sounding player
        static let soundOff = 0.08
        static let leavingApp = 0.25
        static let asleep = 4.0
        static let mix = 0.5                      // a stem's volume on its way to another mix
        static let underPhrase = 0.15             // the same when a guide's phrase begins: lead and answer step aside quickly
        static let tones = 0.06
    }

    /// Every buffer of the music and the count notes, and every player's connection: 22,050 Hz mono. A buffer in
    /// another format than its player's connection cannot be scheduled, so both come from this one value.
    private let format = AVAudioFormat(standardFormatWithSampleRate: GardenScale.sampleRate, channels: 1)
    /// Stems alone; a lead takes long enough that no note may wait behind it.
    private let renderQueue = DispatchQueue(label: "tallhagen.music.render", qos: .utility)
    /// The tone bank, long tone plans and phrases.
    private let tonesQueue = DispatchQueue(label: "tallhagen.tones.mix", qos: .userInitiated)

    private weak var engine: AVAudioEngine?
    private var graph: Graph?
    private var configurationObserver: NSObjectProtocol?
    #if DEBUG
    private weak var tappedMixer: AVAudioMixerNode?
    #endif
    private var isStarted = false

    // What the bed depends on, beside the two stored switches and VoiceOver.
    private var place: MusicPlace?
    private var appActive = true
    private var routeOpen = true
    private var memoryOK = true
    private var awake = true
    private var otherAudioPlays = false
    // Set by the hosted unit tests alone; a release build has nothing that could set it.
    #if DEBUG
    private var isTesting = false
    #else
    private let isTesting = false
    #endif

    // The bed.
    private var bed = Bed.off
    /// Rises whenever a start or a leave that is under way is overtaken, so that its later steps do nothing.
    private var bedGeneration = 0
    private var leaveEnds = Date.distantPast
    /// A leave that nothing may call back: the loops cannot be trusted any more, or everything was silenced.
    private var leaveMustFinish = false
    /// True from `engineWillPause()` until the engine is seen running again: an engine that stands still without
    /// it was stopped by the system.
    private var pausedByApp = false
    private var leadSong = GardenSong.home
    private var sharedStems: [StemRole: AVAudioPCMBuffer] = [:]
    private var loadedLead: (song: GardenSong, buffer: AVAudioPCMBuffer)?
    private var isRenderingShared = false
    private var renderingLead: GardenSong?
    private let leadGeneration = Generation()
    /// Rises when the music's buffers are released, so that a render that was under way is not installed afterwards.
    private var bufferEpoch = 0
    private var stemLevels = [Float](repeating: 0, count: StemRole.allCases.count)
    private var stemTarget = [Float](repeating: 0, count: StemRole.allCases.count)
    private let mixFade = Fade()
    private var resting = false
    private var dozing = false
    private var lastActivity = Date()
    private var bedClock: Timer?
    /// Names the loops as they were last scheduled, so that the end of an older set is told from the end of this one.
    private var loopToken = 0
    private var plannedPass = 0
    private var lastLeadPosition = AVAudioFramePosition.min
    private var stalledTicks = 0

    // The music bus: its volume is always presence x duck.
    private var presence: Float = 0               // 0 is out, 1 is in
    private var presenceTarget: Float = 0
    private let presenceFade = Fade()
    private var duck: Float = 1                   // 1, or far back under speech
    private var isDucked = false
    private var duckGeneration = 0
    private let duckFade = Fade()
    private var voiceWasAudible = false
    private var voiceWasIdle = true

    // Tones.
    private var bank: ToneBank?
    private var isRenderingBank = false
    private var toneGate = ToneGate()
    private var lastToneToken = 0
    private var pendingPlan: PendingPlan?
    private let toneBusFade = Fade()

    // Phrases.
    private var phraseCache: [GuidePhrase: AVAudioPCMBuffer] = [:]
    private var phraseOrder: [GuidePhrase] = []   // least recently used first
    private var renderingPhrases: Set<GuidePhrase> = []
    /// Phrases whose render came back empty; they are not asked for again until the music's buffers are released.
    private var emptyPhrases: Set<GuidePhrase> = []
    private var wantedGuide: GardenSong?
    private var lastPhraseToken = 0
    private var pendingPhrase: PendingPhrase?
    private var phraseListeners: [Int: (Int) -> Void] = [:]
    private var phraseSounding = false
    private var phraseGeneration = 0

    // MARK: From the cue player

    /// Observers, the gate handler and the first render; from the end of `SoundCuePlayer.prepare()`.
    func start() {
        guard GardenMusic.isEnabled, !isStarted else { return }
        isStarted = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(appWillResignActive),
                           name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(appDidBecomeActive),
                           name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(memoryRanLow),
                           name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        center.addObserver(self, selector: #selector(voiceOverChanged),
                           name: UIAccessibility.voiceOverStatusDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(sessionWasInterrupted(_:)),
                           name: AVAudioSession.interruptionNotification, object: nil)
        center.addObserver(self, selector: #selector(routeChanged(_:)),
                           name: AVAudioSession.routeChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(otherAudioChanged(_:)),
                           name: AVAudioSession.silenceSecondaryAudioHintNotification, object: nil)
        otherAudioPlays = AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint
        NorwegianVoice.shared.addGateHandler { [weak self] in self?.speechGateMoved() }
        renderWhatIsMissing(switchInputs())
    }

    /// From `SoundCuePlayer.install` before `engine.prepare()`, and after a rebuild; makes new nodes every time.
    func attach(to engine: AVAudioEngine) {
        guard GardenMusic.isEnabled, let format,
              let busFormat = AVAudioFormat(standardFormatWithSampleRate: SoundRecipes.sampleRate, channels: 1) else { return }
        let isFirst = graph == nil
        discardGraph(keptEngine: engine)
        let musicBus = AVAudioMixerNode()
        let toneBus = AVAudioMixerNode()
        let main = engine.mainMixerNode
        // The two inputs of the main mixer are found by looking, and each bus gets its players before the next
        // bus is connected. Asked for its next free input, the main mixer does not count a bus that has no
        // player yet, so once an earlier set had been detached the second bus took the input of the first.
        let free = (0..<main.numberOfInputs).filter { engine.inputConnectionPoint(for: main, inputBus: $0) == nil }
        func players(_ count: Int, into bus: AVAudioMixerNode) -> [AVAudioPlayerNode] {
            (0..<count).map { _ in
                let player = AVAudioPlayerNode()
                engine.attach(player)
                engine.connect(player, to: bus, format: format)
                return player
            }
        }
        // Towards the main mixer in the cue player's own format; the mixer converts the rate of the players.
        engine.attach(musicBus)
        engine.connect(musicBus, to: main, fromBus: 0, toBus: free.first ?? main.nextAvailableInputBus, format: busFormat)
        let stems = players(StemRole.allCases.count, into: musicBus)
        let silence = Self.buffer(from: [Float](repeating: 0, count: Int(Self.restoreSilence * format.sampleRate)),
                                  format: format)
        let phrases = VoicePool(players: players(2, into: musicBus), silence: silence)
        engine.attach(toneBus)
        engine.connect(toneBus, to: main, fromBus: 0, toBus: free.dropFirst().first ?? main.nextAvailableInputBus,
                       format: busFormat)
        let tones = VoicePool(players: players(3, into: toneBus), silence: silence)
        musicBus.outputVolume = 0
        phrases.onFree = { [weak self] in self?.startPendingPhrase() }
        tones.onFree = { [weak self] in self?.startPendingPlan() }
        self.engine = engine
        graph = Graph(musicBus: musicBus, toneBus: toneBus, stems: stems, phrases: phrases, tones: tones)
        // Posted on a queue of the engine's own.
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            DispatchQueue.main.async { self?.configurationChanged() }
        }
        // A place that was entered before the nodes existed is acted on now. After a rebuild nothing restarts by
        // itself: the next place, tone or cue brings the bed back.
        if isFirst {
            DispatchQueue.main.async { self.refresh() }
        }
    }

    /// The bed is audible, or a tone or phrase is sounding.
    var holdsEngineAwake: Bool {
        guard let graph else { return false }
        switch bed {
        case .starting, .leaving:
            return true
        case .playing:
            if presenceTarget > 0 || presence > 0 { return true }
        case .off:
            break
        }
        return pendingPlan != nil || pendingPhrase != nil || graph.tones.isSounding || graph.phrases.isSounding
    }

    /// From `SoundCuePlayer.pauseEngine`, before it pauses.
    func engineWillPause() {
        guard let graph else { return }
        // An engine that already stands still, and not by a pause of the app's, was stopped by the system. Its
        // loops are gone; taken for paused ones they would come back silent.
        if engine?.isRunning == false, !pausedByApp { engineWasStopped() }
        stopBedClock()
        setPresence(0)
        switch bed {
        case .starting:
            abortStart()
        case .leaving:
            // It was on its way out, and the engine stops rendering in a moment: it must not resume later.
            bedGeneration += 1
            graph.stems.forEach { $0.stop() }
            bed = .off
            leaveMustFinish = false
        case .playing, .off:
            break                                 // a paused loop goes on when the engine starts again
        }
        // A plan or a phrase that the pause cuts must not go on when the engine next starts.
        dropPendingPlan()
        toneBusFade.cancel()
        graph.tones.stopAll()
        graph.toneBus.outputVolume = 1
        endPendingPhrase()
        graph.phrases.stopAll()
        followPhrases()
        pausedByApp = true
    }

    /// From `SoundCuePlayer.play` and from the gate handler: the child is here.
    func noteActivity() {
        lastActivity = Date()
        guard GardenMusic.isEnabled, graph != nil else { return }
        awake = true
        dozing = false
        // A look at everything, which costs next to nothing while all is as it should be: a bed that sleeps or
        // has thinned comes back, and so does one that stands still after an earlier failure or on an engine
        // that somebody else has started again.
        refresh()
    }

    // MARK: The bed

    /// Re-evaluates `MusicSwitch.bedWanted` and acts on it.
    func refresh() {
        refresh(leavingOver: FadeTime.bedOut)
    }

    /// The last call wins, also between two windows.
    func enter(_ place: MusicPlace) {
        guard GardenMusic.isEnabled else { return }
        if place != self.place {
            routeOpen = true                      // a lost route silences the bed only until the child moves on
            lastActivity = Date()
            awake = true
            dozing = false
        }
        self.place = place
        leadSong = MixTable.lead(for: place, current: leadSong)
        refresh()
    }

    /// Compares what is wanted with what is playing and takes the next step towards it. Every handler and every
    /// step that finishes later ends here, so the state of the engine decides and not the order of notifications.
    private func refresh(leavingOver seconds: TimeInterval) {
        guard GardenMusic.isEnabled, let engine, graph != nil else { return }
        if engine.isRunning {
            pausedByApp = false
        } else if !pausedByApp {
            engineWasStopped()
        }
        let inputs = switchInputs()
        renderWhatIsMissing(inputs)
        let musicAllowed = musicMaySound(inputs)
        if MusicSwitch.bedWanted(inputs) {
            bringBedIn(engine)
        } else {
            // With only the app's inactivity in the way the loops are kept for the return.
            var whileActive = inputs
            whileActive.appActive = true
            takeBedOut(over: seconds, keepingLoops: MusicSwitch.bedWanted(whileActive), musicAllowed: musicAllowed)
        }
        if !musicAllowed {
            quietPhrases()
            if bed == .off, !inputs.musicOn || !inputs.memoryOK { releaseMusicBuffers() }
        }
    }

    private func bringBedIn(_ engine: AVAudioEngine) {
        let leadIsLoaded = loadedLead?.song == leadSong
        switch bed {
        case .off:
            // Until the stems can start (they are being rendered, or somebody speaks) the bus is open for phrases.
            // The finished render and the speech gate both call `refresh()`.
            guard stemBuffers() != nil, NorwegianVoice.shared.isIdle else {
                openBus()
                return
            }
            beginStart(engine)
        case .starting:
            if leadIsLoaded {
                moveMix(over: 0)
            } else {
                // Another place's lead was entered while this start was under way. Nothing renders a lead during
                // a start, so the look is taken again now that the bed is off: it asks for the lead and opens
                // the bus.
                abortStart()
                refresh()
            }
        case .playing:
            guard leadIsLoaded else {
                beginLeave(over: FadeTime.leadSwap)  // another place's lead: out, load, and in again from the first bar
                return
            }
            guard startEngine() else { return }   // paused by the app: the loops go on, still in step
            if presenceTarget != 1 { fadePresence(to: 1, over: FadeTime.bedBack) }
            moveMix(over: FadeTime.mix)
            startBedClock()
        case .leaving:
            // Called back, unless it leaves for another lead or has to finish.
            guard leadIsLoaded, !leaveMustFinish, engine.isRunning else { return }
            bedGeneration += 1
            bed = .playing
            fadePresence(to: 1, over: FadeTime.bedBack)
            moveMix(over: FadeTime.mix)
            startBedClock()
        }
    }

    private func takeBedOut(over seconds: TimeInterval, keepingLoops: Bool, musicAllowed: Bool) {
        switch bed {
        case .starting:
            abortStart()
            if musicAllowed { openBus() } else { closeBus(over: seconds) }
        case .off:
            if musicAllowed { openBus() } else { closeBus(over: seconds) }
        case .playing:
            stopBedClock()
            if !keepingLoops {
                beginLeave(over: seconds)
            } else if presenceTarget != 0 {
                fadePresence(to: 0, over: seconds) { [weak self] in self?.refresh() }
            }
        case .leaving:
            beginLeave(over: seconds)             // only ever sooner
        }
    }

    /// The start of the stems: the engine, the bus to 0, then all five from their first frame on one sample.
    private func beginStart(_ engine: AVAudioEngine) {
        let wasRunning = engine.isRunning
        guard startEngine() else { return }
        bedGeneration += 1
        let generation = bedGeneration
        bed = .starting
        if wasRunning, presence > 0, graph?.phrases.isSounding == true {
            // The stems are stopped, but a phrase is sounding on the bus: it goes down in steps, not at once.
            fadePresence(to: 0, over: FadeTime.beforeStart) { [weak self] in self?.scheduleStems(generation) }
        } else {
            setPresence(0)
            scheduleStems(generation)
        }
    }

    private func scheduleStems(_ generation: Int) {
        guard bed == .starting, generation == bedGeneration, let graph else { return }
        // Asked again, because the bus took a moment: nothing starts under a sentence or on a standing engine.
        guard engine?.isRunning == true, NorwegianVoice.shared.isIdle, let buffers = stemBuffers() else {
            abortStart()
            refresh()
            return
        }
        mixFade.cancel()
        let mix = currentMix()
        loopToken += 1
        let token = loopToken
        for role in StemRole.allCases {
            let player = graph.stems[role.rawValue]
            player.stop()
            player.volume = Self.playerVolume(mix[role])
            stemLevels[role.rawValue] = mix[role]
        }
        for (role, buffer) in buffers {
            // A looping buffer's handler is not called when the loop wraps or the engine pauses, only when the
            // loop is lost. It arrives on a thread of the engine's.
            graph.stems[role.rawValue].scheduleBuffer(buffer, at: nil, options: .loops,
                                                      completionCallbackType: .dataPlayedBack) { [weak self] _ in
                DispatchQueue.main.async { self?.loopWasLost(token) }
            }
        }
        stemTarget = stemLevels
        startStems(generation, attempt: 0)
    }

    private func startStems(_ generation: Int, attempt: Int) {
        guard bed == .starting, generation == bedGeneration, let graph else { return }
        guard engine?.isRunning == true else {
            abortStart()
            refresh()
            return
        }
        // An engine that has just started has not rendered yet, and until then there is no time to start at.
        guard let now = graph.stems[0].lastRenderTime, now.isSampleTimeValid else {
            if attempt < 5 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    self?.startStems(generation, attempt: attempt + 1)
                }
            } else {
                abortStart()                      // until the next refresh
            }
            return
        }
        // One sample time for all five, a tenth of a second ahead: the loops stay aligned for as long as they run.
        let start = AVAudioTime(sampleTime: now.sampleTime + AVAudioFramePosition(0.1 * now.sampleRate),
                                atRate: now.sampleRate)
        Self.playedRoles.forEach { graph.stems[$0.rawValue].play(at: start) }
        bed = .playing
        resting = false
        plannedPass = 0
        lastLeadPosition = .min
        stalledTicks = 0
        fadePresence(to: 1, over: FadeTime.bedIn)
        startBedClock()
    }

    private func abortStart() {
        guard bed == .starting else { return }
        bedGeneration += 1
        graph?.stems.forEach { $0.stop() }        // not sounding: they have not started, or the bus is at 0
        bed = .off
    }

    /// Takes the bed out: the bus to 0, then the players stop. Called again while leaving, it only makes the leave sooner.
    private func beginLeave(over seconds: TimeInterval, mustFinish: Bool = false) {
        let ends = Date().addingTimeInterval(seconds)
        if bed == .leaving {
            leaveMustFinish = leaveMustFinish || mustFinish
            guard ends < leaveEnds else { return }
        } else {
            leaveMustFinish = mustFinish
        }
        bed = .leaving
        leaveEnds = ends
        bedGeneration += 1
        let generation = bedGeneration
        stopBedClock()
        fadePresence(to: 0, over: seconds) { [weak self] in self?.finishLeave(generation) }
    }

    private func finishLeave(_ generation: Int) {
        guard bed == .leaving, generation == bedGeneration, let graph else { return }
        graph.stems.forEach { $0.stop() }
        bed = .off
        leaveMustFinish = false
        refresh()
    }

    /// A stem's loop has ended. This class stops the players only on its way to `off`, and it schedules new
    /// loops under a new token. So a loop that ends while the bed still counts as playing was lost with an
    /// engine that the system stopped or reset, whether or not anything announced it. Such a player goes on
    /// saying that it plays, and its time runs on, but it is silent until it is stopped and scheduled again:
    /// the bed goes out (the fade is for the case that something of it is still heard) and starts from scratch.
    private func loopWasLost(_ token: Int) {
        guard token == loopToken, bed == .playing || bed == .leaving else { return }
        beginLeave(over: FadeTime.beforeStart, mustFinish: true)
    }

    /// The engine stands still and this class did not see it paused: the system stopped it (an interruption, a
    /// change of the audio hardware). A looping player stays silent after that although it still says that it
    /// plays, so nothing is kept and whatever is wanted starts from scratch.
    private func engineWasStopped() {
        guard let graph else { return }
        if bed != .off {
            bedGeneration += 1
            stopBedClock()
            graph.stems.forEach { $0.stop() }
            bed = .off
            leaveMustFinish = false
            setPresence(0)
        }
        dropPendingPlan()
        toneBusFade.cancel()
        graph.tones.stopAll()
        graph.toneBus.outputVolume = 1
        endPendingPhrase()
        graph.phrases.stopAll()
        followPhrases()
    }

    /// Starts the engine if it does not run, and arms the cue player's idle pause for an engine that was started here.
    private func startEngine() -> Bool {
        guard let engine else { return false }
        if engine.isRunning {
            pausedByApp = false
            return true
        }
        if !pausedByApp { engineWasStopped() }
        do { try engine.start() } catch { return false }
        pausedByApp = false
        SoundCuePlayer.shared.schedulePause()
        return true
    }

    // MARK: The mix of the place

    private func currentMix() -> StemMix {
        guard let place else { return StemMix(volume: [Float](repeating: 0, count: StemRole.allCases.count)) }
        return MixTable.mix(for: place, resting: resting, dozing: dozing, phrase: phraseSounding)
    }

    /// Moves every stem's volume to the mix of the place along a smoothstep. Nothing is rescheduled.
    private func moveMix(over seconds: TimeInterval) {
        guard let graph, bed != .off else { return }
        let mix = currentMix()
        let target = StemRole.allCases.map { mix[$0] }
        guard target != stemTarget else { return }
        stemTarget = target
        let from = stemLevels
        let step: (Double) -> Void = { [weak self] progress in
            guard let self else { return }
            let eased = Self.smoothstep(progress)
            for index in target.indices {
                let level = progress >= 1 ? target[index] : from[index] + (target[index] - from[index]) * eased
                self.stemLevels[index] = level
                graph.stems[index].volume = Self.playerVolume(level)
            }
        }
        if seconds > 0, presence > 0, engine?.isRunning == true {
            mixFade.run(over: seconds, step: step)
        } else {
            mixFade.cancel()
            step(1)
        }
    }

    /// Follows the lead through its passes and the child's activity. It exists only while the bed is audible, so
    /// nothing counts down while the garden is silent.
    private func startBedClock() {
        guard bedClock == nil else { return }
        let clock = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.bedClockTicked() }
        RunLoop.main.add(clock, forMode: .common)
        bedClock = clock
    }

    private func stopBedClock() {
        bedClock?.invalidate()
        bedClock = nil
    }

    private func bedClockTicked() {
        // The voice reports every move of its gate. Should one report not come, the bed would stay far back
        // until the next sentence had ended: the clock looks for itself, so that costs a second at the most.
        speechGateMoved()
        guard bed == .playing, presenceTarget > 0, let engine, let graph else {
            stopBedClock()
            return
        }
        guard engine.isRunning else {
            refresh()                             // stopped by the system
            return
        }
        // Without a cue, a tone, a sentence or a change of place the bed thins after three minutes and goes to
        // sleep after six, so that the engine can rest.
        let idle = Date().timeIntervalSince(lastActivity)
        if idle >= Self.sleepAfter {
            awake = false
            refresh(leavingOver: FadeTime.asleep)
            return
        }
        if idle >= Self.dozeAfter, !dozing {
            dozing = true
            moveMix(over: FadeTime.mix)
        }
        // Where the lead really is, on the player's own timeline: it keeps counting under speech, and it does
        // not advance when the loops were lost without notice.
        let leadPlayer = graph.stems[StemRole.lead.rawValue]
        guard let nodeTime = leadPlayer.lastRenderTime, let time = leadPlayer.playerTime(forNodeTime: nodeTime),
              time.sampleTime > lastLeadPosition else {
            stalledTicks += 1
            if stalledTicks >= 2 {
                stalledTicks = 0
                beginLeave(over: FadeTime.beforeStart, mustFinish: true)
            }
            return
        }
        stalledTicks = 0
        lastLeadPosition = time.sampleTime
        let passFrames = Double(StemRole.lead.frames) * time.sampleRate / GardenScale.sampleRate
        guard time.sampleTime >= 0, passFrames > 0, time.sampleRate > 0 else { return }
        let position = Double(time.sampleTime)
        let pass = Int(position / passFrames)
        let untilNext = (Double(pass + 1) * passFrames - position) / time.sampleRate
        if untilNext <= 1.5 {
            // The pass that is about to begin: every fifth one rests. The move is centred on the lead's first bar.
            guard plannedPass != pass + 1 else { return }
            plannedPass = pass + 1
            let rests = Self.isRestingPass(pass + 1)
            guard rests != resting else { return }
            let generation = bedGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, untilNext - FadeTime.mix / 2)) { [weak self] in
                guard let self, self.bedGeneration == generation, self.bed == .playing else { return }
                self.resting = rests
                self.moveMix(over: FadeTime.mix)
            }
        } else if plannedPass <= pass, Self.isRestingPass(pass) != resting {
            resting = Self.isRestingPass(pass)    // after a pause the pass is read again, not remembered
            moveMix(over: FadeTime.mix)
        }
    }

    // MARK: The music bus

    private func applyBus() {
        graph?.musicBus.outputVolume = presence * duck
    }

    private func setPresence(_ level: Float) {
        presenceFade.cancel()
        presence = level
        presenceTarget = level
        applyBus()
    }

    /// Opens the bus while no stem plays, so that a guide's phrase can sound before the bed has started.
    private func openBus() {
        guard presenceTarget != 1 else { return }
        if graph?.phrases.isSounding == true {
            fadePresence(to: 1, over: FadeTime.beforeStart)
        } else {
            setPresence(1)
        }
    }

    /// Closes the bus while no stem plays: a phrase that still sounds goes out with it.
    private func closeBus(over seconds: TimeInterval) {
        guard presenceTarget != 0 || presence != 0 else { return }
        if graph?.phrases.isSounding == true {
            if presenceTarget != 0 { fadePresence(to: 0, over: seconds) { [weak self] in self?.refresh() } }
        } else {
            setPresence(0)
        }
    }

    /// Moves the bus in or out along a smoothstep. `done` is called on a later turn of the main queue, when the
    /// bus has arrived; whoever passes it checks there that the step is still wanted, because another move may
    /// have come in between. A mixer only ramps while it renders, so with a standing engine the bus is simply set.
    private func fadePresence(to target: Float, over seconds: TimeInterval, then done: (() -> Void)? = nil) {
        presenceTarget = target
        let from = presence
        guard seconds > 0, from != target, engine?.isRunning == true else {
            presenceFade.cancel()
            presence = target
            applyBus()
            if let done { DispatchQueue.main.async(execute: done) }
            return
        }
        presenceFade.run(over: seconds, step: { [weak self] progress in
            guard let self else { return }
            self.presence = progress >= 1 ? target : from + (target - from) * Self.smoothstep(progress)
            self.applyBus()
        }, done: done)
    }

    /// Runs after every event of the speech gate and at each of its deadlines.
    private func speechGateMoved() {
        let voice = NorwegianVoice.shared
        let ducked = voice.bedDucked, audible = voice.voiceAudible, idle = voice.isIdle
        if ducked != isDucked {
            isDucked = ducked
            if ducked { duckMusic() } else { releaseMusic() }
        }
        if audible, !voiceWasAudible { quietTonesForVoice() }
        voiceWasAudible = audible
        let becameIdle = idle && !voiceWasIdle
        voiceWasIdle = idle
        if !idle {
            noteActivity()                        // a sentence is a sign of life too
        } else if becameIdle {
            refresh()                             // stems that waited for the voice start now
        }
    }

    /// Two plain assignments, 60 ms apart, and no timer: a sentence is often requested in the same moment in
    /// which a screen is pushed.
    private func duckMusic() {
        duckFade.cancel()
        duckGeneration += 1
        let generation = duckGeneration
        let floor = GardenMusic.pausesBedForSpeech ? 0 : Ducking.duckedGain
        duck = min(duck, max(floor, Ducking.firstStep))
        applyBus()
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.duckStepGap) { [weak self] in
            guard let self, self.duckGeneration == generation else { return }
            self.duck = min(self.duck, floor)
            self.applyBus()
        }
    }

    private func releaseMusic() {
        duckGeneration += 1
        let from = duck
        // With nothing sounding on the bus there is nothing to bring back: stems that waited for the voice start
        // in this same moment and fade in over their own time.
        let isHeard = bed == .playing || bed == .leaving || graph?.phrases.isSounding == true
        guard from < 1, isHeard, presence > 0, engine?.isRunning == true else {
            duckFade.cancel()
            duck = 1
            applyBus()
            return
        }
        duckFade.run(over: Ducking.releaseSeconds, step: { [weak self] progress in
            guard let self else { return }
            let level = GardenMusic.pausesBedForSpeech ? Self.smoothstep(progress) : Ducking.release(progress)
            self.duck = max(from, min(1, level))
            self.applyBus()
        })
    }

    // MARK: Tones

    /// Plays a plan's notes. `started` is called once on the main queue for a plan that was accepted: with the date at
    /// which the start of the plan is heard (offset 0, where the first note stands unless the plan begins with a
    /// rest), or with nil when a newer plan or a cancel dropped it before that.
    @discardableResult
    func play(_ plan: TonePlan, automatic: Bool, started: ((Date?) -> Void)? = nil) -> ToneResult {
        guard let bank, let format, plan.eventCount > 0, tonesMaySound(automatic: automatic), startEngine() else {
            return .unavailable
        }
        var plan = plan
        if plan.isStep {
            // The slider: a note too soon after the last one is left out, and that is not a failure.
            switch toneGate.verdict(at: Date().timeIntervalSinceReferenceDate) {
            case .thin: return .thinned
            case .short: plan = plan.shortened
            case .ring: break
            }
        }
        // A short plan is mixed here and now; a long one on the tones queue, so that the main thread stays free.
        let mixesAtOnce = plan.eventCount <= Self.eventsMixedAtOnce
        var buffer: AVAudioPCMBuffer?
        if mixesAtOnce {
            buffer = Self.buffer(from: plan.mixed(with: bank), format: format)
            if buffer == nil { return .unavailable }
        }
        noteActivity()
        dropPendingPlan()                         // a newer plan drops one that has not started
        lastToneToken += 1
        let token = lastToneToken
        pendingPlan = PendingPlan(token: token, buffer: buffer, started: started)
        if mixesAtOnce {
            startPendingPlan()
        } else {
            tonesQueue.async { [plan] in
                let mixed = Self.buffer(from: plan.mixed(with: bank), format: format)
                DispatchQueue.main.async { self.planWasMixed(token, mixed) }
            }
        }
        return .played(token: token)
    }

    /// Fades that plan if it is the sounding or the pending one; otherwise nothing.
    func cancelTones(_ token: Int) {
        if pendingPlan?.token == token {
            dropPendingPlan()
        } else {
            graph?.tones.fade(token: token)
        }
    }

    /// The sound switch, leaving the app.
    func cancelAllTones() {
        silenceTones(over: FadeTime.tones)
    }

    private func tonesMaySound(automatic: Bool) -> Bool {
        guard GardenMusic.isEnabled, graph != nil, appActive else { return false }
        guard isTesting || (SoundCuePlayer.isSoundOn() && !GardenStage.isFrozen) else { return false }
        // The numbers never talk over the voice, and under VoiceOver, whose speech cannot be observed, a note
        // sounds only on an explicit request.
        if NorwegianVoice.shared.voiceAudible { return false }
        if automatic, UIAccessibility.isVoiceOverRunning { return false }
        return true
    }

    private func planWasMixed(_ token: Int, _ buffer: AVAudioPCMBuffer?) {
        guard pendingPlan?.token == token else { return }      // dropped while it was mixed, and answered then
        guard let buffer else {
            dropPendingPlan()
            return
        }
        pendingPlan?.buffer = buffer
        startPendingPlan()
    }

    /// Schedules the pending plan as soon as a tone player is silent, and reports its start in that moment, so
    /// that lights never run ahead of their notes however long the mix took.
    private func startPendingPlan() {
        guard let pending = pendingPlan, let buffer = pending.buffer, let graph, !toneBusFade.isRunning else { return }
        guard tonesMaySound(automatic: false), startEngine() else {
            dropPendingPlan()
            return
        }
        let delay = Self.heardAfter()
        guard graph.tones.start(buffer, token: pending.token, heardAfter: delay) != nil else { return }
        pendingPlan = nil
        SoundCuePlayer.shared.schedulePause()
        let heard = Date().addingTimeInterval(delay)
        if let started = pending.started {
            DispatchQueue.main.async { started(heard) }
        }
    }

    private func dropPendingPlan() {
        guard let pending = pendingPlan else { return }
        pendingPlan = nil
        if let started = pending.started {
            DispatchQueue.main.async { started(nil) }
        }
    }

    /// All tones out through their bus, then the players stop and the bus is back at 1 for the next note.
    private func silenceTones(over seconds: TimeInterval) {
        dropPendingPlan()
        guard let graph else { return }
        let bus = graph.toneBus
        guard graph.tones.isSounding, engine?.isRunning == true else {
            toneBusFade.cancel()
            graph.tones.stopAll()
            bus.outputVolume = 1
            return
        }
        let from = bus.outputVolume
        toneBusFade.run(over: seconds, step: { bus.outputVolume = from * Float(1 - $0) }, done: { [weak self] in
            graph.tones.stopAll()
            bus.outputVolume = 1
            self?.startPendingPlan()
        })
    }

    /// The voice becomes audible: a plan that sounds is faded, unless it is nearly over.
    private func quietTonesForVoice() {
        dropPendingPlan()
        graph?.tones.fadeAll(sparing: Self.spared)
    }

    // MARK: Phrases

    /// Renders that guide's four cells and tune into the phrase cache.
    func prepare(guide song: GardenSong) {
        guard GardenMusic.isEnabled else { return }
        wantedGuide = song
        renderGuidePhrases(switchInputs())
    }

    /// A token, or nil when it cannot sound. `onNote` reports each note onset on the main queue, with the note's index
    /// in the phrase's `onsets`, counted from 0.
    func playPhrase(_ phrase: GuidePhrase, onNote: @escaping (Int) -> Void) -> Int? {
        // A phrase without notes does not exist (the home song has none).
        guard graph != nil, !phrase.onsets.isEmpty, musicMaySound(switchInputs()), startEngine() else { return nil }
        noteActivity()
        endPendingPhrase()
        lastPhraseToken += 1
        let token = lastPhraseToken
        phraseListeners[token] = onNote
        let buffer = cachedPhrase(phrase)
        pendingPhrase = PendingPhrase(token: token, phrase: phrase, buffer: buffer)
        if buffer == nil {
            renderPhrase(phrase)                  // another guide's cell: rendered by itself
        } else {
            startPendingPhrase()
        }
        // A phrase that does not sound a quarter of a second after it was asked for stays silent this once. Its
        // notes are reported all the same, so that whatever moves with them keeps its timetable.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.phraseWait) { [weak self] in
            guard let self, self.pendingPhrase?.token == token else { return }
            self.endPendingPhrase()
        }
        return token
    }

    func cancelPhrase(_ token: Int) {
        phraseListeners[token] = nil
        if pendingPhrase?.token == token { pendingPhrase = nil }
        graph?.phrases.fade(token: token)
        followPhrases()
    }

    /// Whether music may be heard at all: everything the bed asks for except a place and a recent sign of life,
    /// which a phrase brings itself.
    private func musicMaySound(_ inputs: MusicSwitch.Inputs) -> Bool {
        var inputs = inputs
        inputs.placeEntered = true
        inputs.awake = true
        return MusicSwitch.bedWanted(inputs)
    }

    private func startPendingPhrase() {
        guard let pending = pendingPhrase, let buffer = pending.buffer, let graph else { return }
        guard musicMaySound(switchInputs()), startEngine() else {
            endPendingPhrase()
            return
        }
        let delay = Self.heardAfter()
        guard let quietFrom = graph.phrases.start(buffer, token: pending.token, heardAfter: delay) else { return }
        pendingPhrase = nil
        SoundCuePlayer.shared.schedulePause()
        reportNotes(of: pending.phrase, token: pending.token, after: delay)
        // Lead and answer step aside while the phrase sounds, and return when it has rung out.
        phraseGeneration += 1
        let generation = phraseGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + quietFrom.timeIntervalSinceNow + 0.02) { [weak self] in
            guard let self, self.phraseGeneration == generation else { return }
            self.followPhrases()
        }
        followPhrases()
    }

    /// Gives up the phrase that waits; its notes are reported in silence.
    private func endPendingPhrase() {
        guard let pending = pendingPhrase else { return }
        pendingPhrase = nil
        reportNotes(of: pending.phrase, token: pending.token, after: 0)
    }

    /// Reports each note of a phrase at its onset, `delay` seconds from now. Timers and not delayed blocks on
    /// the main queue: a queue may deliver a block late by a tenth of its delay, and the last notes of a tune,
    /// more than five seconds away, would then be reported a quarter of a second after they sound.
    private func reportNotes(of phrase: GuidePhrase, token: Int, after delay: TimeInterval) {
        let onsets = phrase.onsets
        let start = Date().addingTimeInterval(delay)
        for (index, onset) in onsets.enumerated() {
            Self.onMainRunLoop(at: start.addingTimeInterval(onset)) { [weak self] in
                self?.phraseListeners[token]?(index)
            }
        }
        Self.onMainRunLoop(at: start.addingTimeInterval((onsets.last ?? 0) + 1)) { [weak self] in
            self?.phraseListeners[token] = nil
        }
    }

    /// Runs `work` once on the main thread at `date`, on a later turn also when the date has come already. In the
    /// common modes, so that it is not held back while a finger drags a slider.
    private static func onMainRunLoop(at date: Date, _ work: @escaping () -> Void) {
        let timer = Timer(fire: date, interval: 0, repeats: false) { _ in work() }
        RunLoop.main.add(timer, forMode: .common)
    }

    /// Moves the stems to the mix that leaves room for a phrase, or back.
    private func followPhrases() {
        let sounding = graph?.phrases.liveToken != nil
        guard sounding != phraseSounding else { return }
        phraseSounding = sounding
        moveMix(over: sounding ? FadeTime.underPhrase : FadeTime.mix)
    }

    /// Music may not be heard: a phrase that waits is given up, and the players stop once the bus has taken them out.
    private func quietPhrases() {
        endPendingPhrase()
        guard let graph, presence == 0 || engine?.isRunning != true else { return }
        graph.phrases.stopAll()
        followPhrases()
    }

    private func cachedPhrase(_ phrase: GuidePhrase) -> AVAudioPCMBuffer? {
        guard let buffer = phraseCache[phrase] else { return nil }
        phraseOrder.removeAll { $0 == phrase }
        phraseOrder.append(phrase)
        return buffer
    }

    /// Keeps a rendered phrase, and lets go of the phrases that were used longest ago once the budget is passed.
    private func cache(_ buffer: AVAudioPCMBuffer, for phrase: GuidePhrase) {
        phraseCache[phrase] = buffer
        phraseOrder.removeAll { $0 == phrase }
        phraseOrder.append(phrase)
        var bytes = phraseCache.values.reduce(0) { $0 + Int($1.frameLength) * MemoryLayout<Float>.size }
        while bytes > Self.phraseBudget, phraseOrder.count > 1 {
            let oldest = phraseOrder.removeFirst()
            if let dropped = phraseCache.removeValue(forKey: oldest) {
                bytes -= Int(dropped.frameLength) * MemoryLayout<Float>.size
            }
        }
    }

    // MARK: Silence

    /// Sound switched off.
    func silenceAll() {
        guard let graph else { return }
        silenceTones(over: FadeTime.tones)
        endPendingPhrase()
        graph.phrases.fadeAll()
        followPhrases()
        switch bed {
        case .starting: abortStart()
        case .playing, .leaving: beginLeave(over: FadeTime.soundOff, mustFinish: true)
        case .off: break
        }
        refresh(leavingOver: FadeTime.soundOff)
    }

    // MARK: Rendering

    private func switchInputs() -> MusicSwitch.Inputs {
        MusicSwitch.Inputs(soundOn: isTesting || SoundCuePlayer.isSoundOn(),
                           musicOn: isTesting || GardenMusic.isMusicOn(),
                           voiceOverOff: !UIAccessibility.isVoiceOverRunning,
                           otherAudioSilent: !otherAudioPlays,
                           appActive: appActive,
                           routeOpen: routeOpen,
                           awake: awake,
                           memoryOK: memoryOK,
                           notFrozen: isTesting || !GardenStage.isFrozen,
                           enabled: GardenMusic.isEnabled,
                           placeEntered: place != nil)
    }

    /// With sound off or the process frozen nothing is rendered; switching sound on later runs the same steps then.
    private func renderWhatIsMissing(_ inputs: MusicSwitch.Inputs) {
        guard inputs.enabled, inputs.soundOn, inputs.notFrozen else { return }
        renderBank()
        guard inputs.musicOn, inputs.memoryOK else { return }
        renderGuidePhrases(inputs)
        if MusicSwitch.bedWanted(inputs) { renderStems() }
    }

    /// The one bank of count notes, rendered once. It is immutable, so the tones queue and the main thread may
    /// read it at the same time.
    private func renderBank() {
        guard bank == nil, !isRenderingBank else { return }
        isRenderingBank = true
        tonesQueue.async {
            let rendered = ToneBank.render()
            DispatchQueue.main.async {
                self.bank = rendered
                self.isRenderingBank = false
            }
        }
    }

    /// The four shared stems, then the lead of the wanted place. The loaded lead is let go before the new one is
    /// rendered, so that memory never holds two.
    private func renderStems() {
        guard let format else { return }
        let missing = Self.sharedRoles.filter { sharedStems[$0] == nil }
        if !missing.isEmpty, !isRenderingShared {
            isRenderingShared = true
            let epoch = bufferEpoch
            renderQueue.async {
                var rendered: [StemRole: AVAudioPCMBuffer] = [:]
                for role in missing {
                    rendered[role] = Self.stemBuffer(role, lead: .home, format: format)
                }
                let made = rendered
                DispatchQueue.main.async {
                    self.isRenderingShared = false
                    if epoch == self.bufferEpoch {
                        self.sharedStems.merge(made) { _, new in new }
                    }
                    // A buffer that could not be made is tried again by a later refresh, not in a loop from here.
                    if made.count == missing.count { self.refresh() }
                }
            }
        }
        guard bed == .off, loadedLead?.song != leadSong else { return }
        loadedLead = nil
        guard renderingLead != leadSong else { return }
        let song = leadSong
        renderingLead = song
        let generation = leadGeneration.advance()
        renderQueue.async {
            // A lead for a place the child has already left is not rendered, or is released here, before the
            // next render starts.
            guard self.leadGeneration.isCurrent(generation) else { return }
            let buffer = Self.stemBuffer(.lead, lead: song, format: format)
            guard self.leadGeneration.isCurrent(generation) else { return }
            DispatchQueue.main.async {
                guard self.leadGeneration.isCurrent(generation) else { return }
                self.renderingLead = nil
                guard let buffer else { return }  // could not be made: a later refresh tries again
                self.loadedLead = (song, buffer)
                self.refresh()
            }
        }
    }

    /// The buffer of every stem that plays in the wanted place, or nil while one is missing.
    private func stemBuffers() -> [(role: StemRole, buffer: AVAudioPCMBuffer)]? {
        guard let loadedLead, loadedLead.song == leadSong else { return nil }
        var buffers: [(role: StemRole, buffer: AVAudioPCMBuffer)] = []
        for role in Self.playedRoles {
            guard let buffer = role == .lead ? loadedLead.buffer : sharedStems[role] else { return nil }
            buffers.append((role, buffer))
        }
        return buffers
    }

    /// The stems and the phrases are let go (the music switch, a memory warning); the cues and the tone bank stay.
    private func releaseMusicBuffers() {
        guard !sharedStems.isEmpty || loadedLead != nil || renderingLead != nil || isRenderingShared
                || !phraseCache.isEmpty || !renderingPhrases.isEmpty || !emptyPhrases.isEmpty else { return }
        bufferEpoch += 1
        _ = leadGeneration.advance()
        renderingLead = nil
        sharedStems = [:]
        loadedLead = nil
        phraseCache = [:]
        phraseOrder = []
        emptyPhrases = []
    }

    private func renderGuidePhrases(_ inputs: MusicSwitch.Inputs) {
        // The home song has no cells: no guide lives there.
        guard let song = wantedGuide, song != .home, phrasesMayBeRendered(inputs) else { return }
        let phrases = (1...4).map { GuidePhrase.cell(song, index: $0) } + [.tune(song)]
        for phrase in phrases where cachedPhrase(phrase) == nil {
            renderPhrase(phrase)
        }
    }

    private func phrasesMayBeRendered(_ inputs: MusicSwitch.Inputs) -> Bool {
        inputs.enabled && inputs.soundOn && inputs.musicOn && inputs.notFrozen && inputs.memoryOK
    }

    private func renderPhrase(_ phrase: GuidePhrase) {
        guard let format, !renderingPhrases.contains(phrase), !emptyPhrases.contains(phrase),
              phrasesMayBeRendered(switchInputs()) else { return }
        renderingPhrases.insert(phrase)
        let epoch = bufferEpoch
        tonesQueue.async {
            let buffer = Self.buffer(from: phrase.rendered(), format: format)
            DispatchQueue.main.async {
                self.renderingPhrases.remove(phrase)
                guard epoch == self.bufferEpoch else { return }
                guard let buffer else {
                    self.emptyPhrases.insert(phrase)
                    return
                }
                self.cache(buffer, for: phrase)
                if self.pendingPhrase?.phrase == phrase, self.pendingPhrase?.buffer == nil {
                    self.pendingPhrase?.buffer = buffer
                    self.startPendingPhrase()
                }
            }
        }
    }

    /// Renders a stem straight into a buffer of exactly its length, at `stemHeadroom` times its level.
    private static func stemBuffer(_ role: StemRole, lead: GardenSong, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let frames = role.frames
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let channel = buffer.floatChannelData?[0] else { return nil }
        let samples = UnsafeMutableBufferPointer(start: channel, count: frames)
        StemRenderer.render(role, lead: lead, into: samples)
        var index = 0
        while index < frames {
            samples[index] *= stemHeadroom
            index += 1
        }
        buffer.frameLength = AVAudioFrameCount(frames)
        return buffer
    }

    private static func buffer(from samples: [Float], format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return nil }
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress { channel.update(from: base, count: samples.count) }
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        return buffer
    }

    // MARK: Lifecycle

    /// Control Center, the app switcher, a call's banner: music and tones fade before a pause can cut them.
    @objc private func appWillResignActive() {
        onMain {
            self.appActive = false
            self.silenceTones(over: FadeTime.leavingApp)
            self.refresh(leavingOver: FadeTime.leavingApp)
        }
    }

    /// Also the safety net for an interruption whose end never arrives.
    @objc private func appDidBecomeActive() {
        onMain {
            self.appActive = true
            self.routeOpen = true
            self.memoryOK = true
            self.awake = true
            self.dozing = false
            self.lastActivity = Date()
            self.otherAudioPlays = AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint
            self.refresh()
        }
    }

    @objc private func memoryRanLow() {
        onMain {
            self.memoryOK = false
            self.refresh()
        }
    }

    @objc private func voiceOverChanged() {
        onMain { self.refresh() }
    }

    @objc private func sessionWasInterrupted(_ notification: Notification) {
        let type = (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
            .flatMap(AVAudioSession.InterruptionType.init)
        onMain {
            switch type {
            case .began:
                // Only what the engine itself shows counts: while it still runs, nothing is touched.
                if self.engine?.isRunning == false { self.engineWasStopped() }
            case .ended:
                if self.appActive { self.refresh() }
            default:
                break
            }
        }
    }

    /// Headphones pulled out: the bed must not go on from the speaker.
    @objc private func routeChanged(_ notification: Notification) {
        let reason = (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
            .flatMap(AVAudioSession.RouteChangeReason.init)
        guard reason == .oldDeviceUnavailable else { return }
        onMain {
            self.routeOpen = false
            self.refresh()
        }
    }

    /// Another app's audio begins or ends: the bed stays out of its way.
    @objc private func otherAudioChanged(_ notification: Notification) {
        let type = (notification.userInfo?[AVAudioSessionSilenceSecondaryAudioHintTypeKey] as? UInt)
            .flatMap(AVAudioSession.SilenceSecondaryAudioHintType.init)
        onMain {
            self.otherAudioPlays = type == .begin
            self.refresh()
        }
    }

    /// The audio hardware changed and the engine has stopped, or is about to: the loops cannot be trusted.
    private func configurationChanged() {
        guard let engine, graph != nil else { return }
        if !engine.isRunning {
            engineWasStopped()
        } else if bed == .starting {
            abortStart()
        } else if bed == .playing || bed == .leaving {
            beginLeave(over: FadeTime.beforeStart, mustFinish: true)
        }
        refresh()
    }

    /// Lets go of the nodes of an earlier attach. They are taken out of their engine only when it is the one
    /// that is being attached to again; the nodes of an engine that was replaced go with it.
    private func discardGraph(keptEngine: AVAudioEngine) {
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        configurationObserver = nil
        [presenceFade, duckFade, mixFade, toneBusFade].forEach { $0.cancel() }
        stopBedClock()
        dropPendingPlan()
        endPendingPhrase()
        if let graph {
            let players = graph.stems + graph.phrases.players + graph.tones.players
            graph.phrases.stopAll()
            graph.tones.stopAll()
            if engine === keptEngine {
                players.forEach { $0.stop() }
                (players + [graph.musicBus, graph.toneBus]).forEach { keptEngine.detach($0) }
            }
        }
        graph = nil
        bedGeneration += 1
        bed = .off
        leaveMustFinish = false
        presence = 0
        presenceTarget = 0
        duck = isDucked ? (GardenMusic.pausesBedForSpeech ? 0 : Ducking.duckedGain) : 1
        phraseSounding = false
        pausedByApp = false
    }

    private func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    // MARK: Figures

    /// The stems that are rendered and played; the lead is always one of them. If the smallest iPads run short
    /// of memory, the airy layer can be taken out here: 2.88 MB less, and its player never starts.
    private static let playedRoles = StemRole.allCases
    /// The stems that every place shares: all but the lead.
    private static let sharedRoles = playedRoles.filter { $0 != .lead }
    /// A plan of at most this many events is mixed on the main thread.
    private static let eventsMixedAtOnce = 40
    /// A plan that has less than this left when the voice begins plays out.
    private static let spared = 0.25
    /// How long a phrase that had to be rendered first may take to sound.
    private static let phraseWait = 0.25
    /// The silence a faded player plays while the mixer takes its volume back up, in seconds.
    private static let restoreSilence = 0.04
    private static let phraseBudget = 1_500_000
    private static let duckStepGap = 0.06
    private static let dozeAfter = 180.0
    private static let sleepAfter = 360.0
    /// A stem is stored at twice its level and played at half the volume, so that a mix value above 1 (the pad
    /// can be raised to 1.7) still lies inside the range of 0 to 1 that a mixer's volume is documented for.
    private static let stemHeadroom: Float = 2

    private static func playerVolume(_ mixLevel: Float) -> Float {
        min(1, max(0, mixLevel / stemHeadroom))
    }

    /// Every fifth pass of the lead, counted from 0, lets lead and answer rest.
    private static func isRestingPass(_ pass: Int) -> Bool {
        pass % 5 == 4
    }

    /// From scheduling a buffer to hearing its first sample: the engine's own delay and the route's latency,
    /// capped, so that lights and notes also meet on wireless headphones.
    private static func heardAfter() -> TimeInterval {
        0.05 + min(AVAudioSession.sharedInstance().outputLatency, 0.3)
    }

    private static func smoothstep(_ progress: Double) -> Float {
        let x = min(1, max(0, progress))
        return Float(x * x * (3 - 2 * x))
    }

    // MARK: For the hosted unit tests only

    // Compiled into debug builds alone. The app calls none of it, and a release build holds neither the override
    // of the two sound switches nor the tap on its own output.
    #if DEBUG

    /// Renders the bank and the snail's phrases; until `endTesting()` the frozen state and the two stored switches count
    /// as on.
    func prepareForTesting(completion: @escaping (Bool) -> Void) {
        guard GardenMusic.isEnabled else {
            completion(false)
            return
        }
        isTesting = true
        place = nil                               // the bed plays only when a test starts it
        prepare(guide: .snail)
        renderWhatIsMissing(switchInputs())
        refresh()
        let phrases = (1...4).map { GuidePhrase.cell(.snail, index: $0) } + [.tune(.snail)]
        waitForTesting(until: Date().addingTimeInterval(20), completion: completion) { [weak self] in
            guard let self else { return false }
            return self.graph != nil && self.bank != nil && phrases.allSatisfy { self.phraseCache[$0] != nil }
        }
    }

    /// Enters `place` and reports true when its stems play at their full level, or false when they cannot start.
    func startBedForTesting(_ place: MusicPlace, completion: @escaping (Bool) -> Void) {
        guard GardenMusic.isEnabled, isTesting else {
            completion(false)
            return
        }
        enter(place)
        waitForTesting(until: Date().addingTimeInterval(30), completion: completion) { [weak self] in
            guard let self else { return false }
            return self.bed == .playing && self.presence == 1 && !self.mixFade.isRunning && self.engine?.isRunning == true
        }
    }

    /// The volume of the music bus as the mixer has it now, the duck under speech included.
    var musicBusVolumeForTesting: Float { graph?.musicBus.outputVolume ?? 0 }

    /// Where the music bus is headed apart from the duck: 1 while music may be heard (also before the stems have
    /// started, so that a phrase can sound), 0 while it may not.
    var musicBusTargetForTesting: Float { presenceTarget }

    /// Reports, on the main queue, the level and the largest step from one sample to the next of everything that
    /// leaves the main mixer. False when there is no engine or a tap is already installed.
    func installLevelTap(_ handler: @escaping (_ rms: Float, _ largestStep: Float, _ sampleRate: Double) -> Void) -> Bool {
        guard GardenMusic.isEnabled, let engine, graph != nil, tappedMixer == nil else { return false }
        let mixer = engine.mainMixerNode
        let meter = LevelMeter()
        mixer.installTap(onBus: 0, bufferSize: 1_024, format: nil) { buffer, _ in
            guard let level = meter.measure(buffer) else { return }
            let sampleRate = buffer.format.sampleRate
            DispatchQueue.main.async { handler(level.rms, level.largestStep, sampleRate) }
        }
        tappedMixer = mixer
        return true
    }

    func removeLevelTap() {
        tappedMixer?.removeTap(onBus: 0)
        tappedMixer = nil
    }

    /// `silenceAll()`, the override off.
    func endTesting() {
        silenceAll()
        isTesting = false
        refresh(leavingOver: FadeTime.soundOff)
    }

    private func waitForTesting(until deadline: Date, completion: @escaping (Bool) -> Void,
                                isReady: @escaping () -> Bool) {
        if isReady() {
            completion(true)
        } else if !isTesting || Date() >= deadline {
            completion(false)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self else { return completion(false) }
                self.waitForTesting(until: deadline, completion: completion, isReady: isReady)
            }
        }
    }
    #endif
}

/// The one place that reacts to both stored sound values, whichever control changed them.
enum SoundSwitch {
    static func changed() {
        if SoundCuePlayer.isSoundOn() {
            // Renders what is missing; with the music switched off it takes the bed and the phrases out and
            // lets go of their buffers.
            GardenMusic.shared.refresh()
        } else {
            // Speech and a cue that is still sounding stop at once, the tones and the music a moment later.
            NorwegianVoice.shared.stop()
            SoundCuePlayer.shared.stopAll()
            GardenMusic.shared.silenceAll()
        }
    }
}

/// A fade as plain volume assignments on the main thread, 20 ms apart. The mixer smooths each assignment over
/// about as long, so no step is heard and no code runs on the audio thread.
private final class Fade {
    private var timer: Timer?
    private var startedAt = Date()
    private var steps = 1
    private var taken = 0
    private var hasArrived = false
    private var step: ((Double) -> Void)?
    private var done: (() -> Void)?

    var isRunning: Bool { timer != nil }

    /// Calls `step` with the progress (above 0, at most 1) at once and then every 20 ms, and `done` one tick
    /// after the last value, when the mixer has arrived there too. A new run or `cancel()` drops both.
    func run(over seconds: TimeInterval, step: @escaping (Double) -> Void, done: (() -> Void)? = nil) {
        cancel()
        steps = max(1, Int((seconds / Self.interval).rounded()))
        startedAt = Date()
        taken = 0
        hasArrived = false
        self.step = step
        self.done = done
        // In the common modes, so that a fade also runs while a finger drags a slider.
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        step = nil
        done = nil
    }

    private func tick() {
        if hasArrived {
            let done = self.done
            cancel()
            done?()
            return
        }
        // By the clock and not by counting ticks alone: a busy main thread makes the steps coarser, never the
        // fade longer. Every tick still takes at least one step, so a clock that is set back holds nothing up.
        let due = Int(Date().timeIntervalSince(startedAt) / Self.interval + 0.25) + 1
        taken = min(steps, max(taken + 1, due))
        hasArrived = taken == steps
        step?(Double(taken) / Double(steps))
    }

    private static let interval = 0.02
}

/// A few players that take one-shot buffers in turn, so that a new sound never cuts a sounding one: the new
/// sound starts on a silent player while the sounding one fades in three steps and is stopped once it is silent.
///
/// A player that was faded is not free at once. The mixer takes a player's volume up only while that player
/// renders, however long it was silent before, so a sound that started on a faded player would begin with that
/// ramp, about 25 ms long, and lose its attack. The faded player therefore plays a moment of silence first, with
/// its volume back at 1, and takes the next sound when the ramp is spent.
private final class VoicePool {
    private struct Voice {
        let player: AVAudioPlayerNode
        let fade = Fade()
        var token: Int?
        var startedAt = Date.distantPast
        var quietFrom = Date.distantPast          // when its buffer has played out, or when its fade ended
        var isFading = false                      // on its way out, or spending the volume ramp in silence
        /// Rises when the player begins to play its silence and when it is stopped, so that the end of a silence
        /// that was cut short frees nothing.
        var restores = 0

        /// Whether its buffer still plays at `now`. A clock that was set back to before the start makes the
        /// voice silent, so that it never counts as sounding for longer than its buffer lasts.
        func hasSoundLeft(at now: Date) -> Bool {
            now < quietFrom && now >= startedAt
        }
    }

    private var voices: [Voice]
    /// What a faded player plays while the mixer takes its volume back up; in the players' format.
    private let silence: AVAudioPCMBuffer?

    /// Called when a player that was fading has been stopped and can take a buffer again.
    var onFree: (() -> Void)?

    init(players: [AVAudioPlayerNode], silence: AVAudioPCMBuffer?) {
        voices = players.map { Voice(player: $0) }
        self.silence = silence
    }

    var players: [AVAudioPlayerNode] { voices.map(\.player) }

    /// True while a player has sound left, a fading one included.
    var isSounding: Bool {
        let now = Date()
        return voices.contains { $0.isFading || $0.hasSoundLeft(at: now) }
    }

    /// The token of the sound that plays on and is not on its way out.
    var liveToken: Int? {
        let now = Date()
        return voices.first { !$0.isFading && $0.hasSoundLeft(at: now) }?.token
    }

    /// Starts `buffer` on the player that has been silent longest and fades whatever else sounds. Returns the
    /// date from which the player counts as silent again, or nil while every player still sounds or fades:
    /// `onFree` says when to ask again. The engine must be running.
    func start(_ buffer: AVAudioPCMBuffer, token: Int, heardAfter delay: TimeInterval) -> Date? {
        let now = Date()
        let silent = voices.indices.filter { !voices[$0].isFading && !voices[$0].hasSoundLeft(at: now) }
        guard let index = silent.min(by: { voices[$0].quietFrom < voices[$1].quietFrom }) else { return nil }
        for other in voices.indices where other != index {
            fade(other, at: now)
        }
        let player = voices[index].player
        player.stop()                             // it is silent; this clears what it played before
        player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        player.play()
        let length = Double(buffer.frameLength) / buffer.format.sampleRate
        let quietFrom = now.addingTimeInterval(delay + length + Self.margin)
        voices[index].token = token
        voices[index].startedAt = now
        voices[index].quietFrom = quietFrom
        return quietFrom
    }

    /// Fades the sound with that token, unless it is over or already on its way out.
    func fade(token: Int) {
        let now = Date()
        for index in voices.indices where voices[index].token == token {
            fade(index, at: now)
        }
    }

    /// Fades everything that sounds. A sound with less than `remainder` seconds left plays out instead.
    func fadeAll(sparing remainder: TimeInterval = 0) {
        let now = Date()
        for index in voices.indices where voices[index].quietFrom.timeIntervalSince(now) - Self.margin >= remainder {
            fade(index, at: now)                  // does nothing for a voice that is silent or already fading
        }
    }

    /// Stops every player at once. Only for players that cannot be heard: the engine stands still or is about
    /// to, or their bus is at 0.
    func stopAll() {
        let now = Date()
        for index in voices.indices {
            voices[index].fade.cancel()
            voices[index].restores += 1
            voices[index].player.stop()
            voices[index].player.volume = 1
            voices[index].isFading = false
            voices[index].token = nil
            voices[index].quietFrom = min(voices[index].quietFrom, now)
        }
    }

    private func fade(_ index: Int, at now: Date) {
        guard !voices[index].isFading, voices[index].hasSoundLeft(at: now) else { return }
        voices[index].isFading = true
        let player = voices[index].player
        voices[index].fade.run(over: Self.fadeSeconds, step: { player.volume = Float(1 - $0) }, done: { [weak self] in
            player.stop()
            player.volume = 1
            self?.restore(index)
        })
    }

    /// The faded player is silent and its volume is set back to 1, but the mixer follows only while the player
    /// renders: it plays its moment of silence, and is free when the ramp is spent. Without a running engine
    /// nothing can be played, and the player is free at once.
    private func restore(_ index: Int) {
        let player = voices[index].player
        guard let silence, player.engine?.isRunning == true else { return faded(index) }
        voices[index].restores += 1
        let number = voices[index].restores
        player.scheduleBuffer(silence, at: nil, options: [], completionHandler: nil)
        player.play()
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.restoreSeconds) { [weak self] in
            guard let self, self.voices[index].restores == number else { return }
            self.faded(index)
        }
    }

    private func faded(_ index: Int) {
        voices[index].isFading = false
        voices[index].token = nil
        voices[index].quietFrom = Date()
        onFree?()
    }

    private static let fadeSeconds = 0.06
    /// How long a faded player is given for its silence before it takes the next sound: the silence itself and
    /// a little for the engine to begin it.
    private static let restoreSeconds = 0.045
    /// Added to a buffer's length before its player counts as silent: an engine that has just started is late.
    private static let margin = 0.1
}

/// A count that the main thread advances and a render queue reads, to learn that its work is no longer wanted.
private final class Generation: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func advance() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }

    func isCurrent(_ generation: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return value == generation
    }
}

#if DEBUG
/// Measures what a tap hands over: the level of a buffer and its largest step from one sample to the next, also
/// across the edge to the buffer before it. Used from the tap's thread alone.
private final class LevelMeter: @unchecked Sendable {
    private var last: [Float] = []

    func measure(_ buffer: AVAudioPCMBuffer) -> (rms: Float, largestStep: Float)? {
        let frames = Int(buffer.frameLength), channelCount = Int(buffer.format.channelCount)
        guard let channels = buffer.floatChannelData, frames > 0, channelCount > 0 else { return nil }
        if last.count != channelCount {
            last = (0..<channelCount).map { channels[$0][0] }
        }
        var squares: Float = 0, largest: Float = 0
        for channel in 0..<channelCount {
            let samples = channels[channel]
            var previous = last[channel]
            var index = 0
            while index < frames {
                let sample = samples[index]
                squares += sample * sample
                largest = max(largest, abs(sample - previous))
                previous = sample
                index += 1
            }
            last[channel] = previous
        }
        return (sqrt(squares / Float(frames * channelCount)), largest)
    }
}
#endif
