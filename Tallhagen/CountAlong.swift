import SwiftUI

// The count-along (version 14): a quantity that counts itself. The lighting of a dot frame step
// by step, the ring round a completed ten, the frame that answers a tap with its own count and
// the runner that paces all of it with the count notes.
//
// Nothing here moves on its own. Every change on screen follows one published step, steps are
// one eighth (0.34 s) apart, and what paces them is a task that ends with its run: a count, a
// flourish or a wave leaves no clock and no animator behind.

/// How a dot frame is lit at one step of a count.
///
/// While `dims` is true the lighting is a count's: dots from `lit` on are still to be counted. A flourish and a
/// wave dim nothing and are read by their `pulse` alone; a wave's `lit` only says how far it has come.
struct BeadLighting: Equatable {
    var lit: Int                // dots below this index are counted
    var pulse: Range<Int>       // dots that swell now
    var beat: Int               // rises with every step; the value the implicit animation follows
    var rings: Set<Int>         // completed tens to ring
    var dims: Bool              // false for a flourish or a wave: nothing is dimmed
}

/// Runs counts, flourishes and waves and publishes their lighting by track.
/// One per window, owned by GardenStage; used on the main thread.
///
/// Three kinds of light share `lighting`, and each keeps to itself. A **count** dims its tracks and
/// lights them step by step with the plan's notes; there is one at a time. A **flourish** lets the
/// parts of a solved quantity swell in turn, without dimming and without sound. A **wave** pulses a
/// level card ten by ten while its name is read. Where two of them meet on one track the count is
/// shown, then the flourish, then the wave.
///
/// What a count publishes, in order: when it really starts (with notes: at the moment their start
/// is heard), every track of the plan is dimmed (`dims` true, `lit` at the track's `startLit`) and
/// the first step is lit in the same turn; every further step follows at its own time; one eighth
/// after the last step the count is over (`pops`, the event "done", the completion handler); 0.6 s
/// after the last step the dimming ends and the last chunk returns (`dims` false, an empty
/// `pulse`); 1.2 s after it the rings go, and when they have faded the entries are removed. A
/// flourish or a wave publishes one lighting per pulse, then one with an empty `pulse`, and is then
/// removed. A cancel removes everything at once.
final class CountAlong: ObservableObject {
    static var autoPlay = true                              // lever: false leaves only taps and requests

    @Published private(set) var lighting: [String: BeadLighting] = [:]   // by track id; empty when nothing runs
    @Published private(set) var pops: [String: Int] = [:]                // +1 when a track's last step has played
    private(set) var runningTracks: Set<String> = []        // the tracks of the count that is running

    /// When a count begins: when the voice has finished and not before a date, or at once.
    enum Start { case afterSpeech(notBefore: Date), now }

    /// Counts `plan` on its tracks, in place of whatever count was waiting, running or fading out.
    ///
    /// `.afterSpeech` waits for its date and for the voice to be idle, looks again whenever the speech
    /// gate moves, and gives up after twelve seconds; until then a flourish may go on. With `soundOn`
    /// the notes are handed to the music, and the lights wait for the moment the notes are heard,
    /// so they never run ahead of them; when the notes cannot sound, the count runs silently and at
    /// once. `completion` hears true one eighth after the last step, and false when the count was
    /// cancelled, replaced or dropped, or never began. A plan without steps, and an automatic count
    /// while `autoPlay` is off, does not begin.
    ///
    /// One request does not replace: a count that is asked for now (a tap on the dots, the action
    /// «Spill tallet») while the automatic count of a solve still waits for the voice on one of the
    /// same tracks. The waiting count is the answer: it begins as soon as the voice is idle, with its
    /// notes and with whatever follows it, and the request's `completion` hears false.
    func run(_ plan: TonePlan, start: Start, soundOn: Bool, automatic: Bool, completion: ((_ finished: Bool) -> Void)? = nil) {
        if case .now = start, !automatic, joinsWaitingCount(plan, soundOn: soundOn) {
            completion?(false)
            return
        }
        endCount()
        guard !plan.steps.isEmpty, Self.autoPlay || !automatic else {
            completion?(false)
            return
        }
        // The handler of the count that was just ended may have started one of its own.
        if count != nil { endCount() }
        serial += 1
        let id = serial
        let tracks = Set(plan.tracks.map(\.id)).union(plan.steps.map(\.track))
        count = Count(id: id, plan: plan, tracks: tracks, soundOn: soundOn, automatic: automatic, completion: completion)
        switch start {
        case .now:
            begin(id)
        case .afterSpeech(let notBefore):
            wait(id, notBefore: notBefore)
        }
    }

    /// A solve's object celebration: the segments of the plan's tracks that are not already lit (`startLit`) swell in turn,
    /// one eighth apart, at most three pulses (the third takes the rest); no dimming, no sound. Does nothing when calm.
    func flourish(for plan: TonePlan) {
        guard !Self.isCalm else { return }
        var parts: [(track: String, range: Range<Int>, total: Int)] = []
        for track in plan.tracks {
            let total = track.segments.reduce(0) { $0 + max(0, $1) }
            var start = 0
            for size in track.segments {
                let end = start + max(0, size)
                let from = max(start, track.startLit)
                if from < end { parts.append((track.id, from..<end, total)) }
                start = end
            }
        }
        var pulses: [Pulse] = []
        for (index, part) in parts.enumerated() {
            let slot = min(index, Self.flourishPulses - 1)
            if slot == pulses.count { pulses.append(Pulse(offset: Double(slot) * NumberTones.eighth)) }
            // Segments that share the last pulse lie side by side on their track, so one range holds them.
            let range = pulses[slot].marks[part.track].map { $0.range.lowerBound..<part.range.upperBound } ?? part.range
            pulses[slot].marks[part.track] = (lit: part.total, range: range)
        }
        perform(pulses, as: .flourish)
    }

    /// A silent plan (TonePlan.tensWave): always runs to its end. Each step lets its dots swell, one ten after the
    /// other; when calm the tens step up from a lighter tone instead. A wave belongs to its track: starting one where
    /// a wave is already running starts it again, and nothing but `cancelAll()` ends it early.
    func wave(_ plan: TonePlan) {
        var reached: [String: Int] = [:]
        let pulses = plan.steps.map { step -> Pulse in
            let lit = max(reached[step.track] ?? 0, step.pulse.upperBound)
            reached[step.track] = lit
            return Pulse(offset: step.offset, marks: [step.track: (lit: lit, range: step.pulse)])
        }
        perform(pulses, as: .wave)
    }

    /// A request for a count now meets the automatic count of a solve that still waits for the voice. If it
    /// is for one of that count's tracks, the waiting count is hurried instead of replaced: it no longer waits
    /// for its date, only for the voice, and because it has been asked for now, its notes sound like those of
    /// any count that was asked for. Replacing it would cost the child the counted notes and what follows them,
    /// since a count that begins under the voice has lights only. A request that would count nothing leaves the
    /// waiting count alone as well. True when the request is answered that way.
    private func joinsWaitingCount(_ plan: TonePlan, soundOn: Bool) -> Bool {
        guard var waiting = count, waiting.automatic, waiting.phase == .waiting else { return false }
        guard !plan.steps.isEmpty else { return true }
        let tracks = Set(plan.tracks.map(\.id)).union(plan.steps.map(\.track))
        guard !tracks.isDisjoint(with: waiting.tracks) else { return false }
        let now = Date()
        waiting.wasAskedFor = true
        waiting.soundOn = soundOn
        waiting.notBefore = waiting.notBefore.map { min($0, now) } ?? now
        count = waiting
        lookAgain(waiting.id)
        return true
    }

    /// True while a count waits for the voice. Right after a request for a count now this can only be the count
    /// that the request has hurried: any other has begun or was refused by then.
    var isWaiting: Bool { count?.phase == .waiting }

    /// Ends the running count and any flourish; not the chooser's waves. The lights are cleared in this turn, the
    /// count's own notes fade (never anybody else's) and its completion handler hears false. Nothing more is
    /// published for the count afterwards.
    func cancel() {
        let ended = takeCount()
        flourishes.end()
        publish()
        if let ended { report(ended) }
    }

    /// Also the waves: the stage is reset.
    func cancelAll() {
        let ended = takeCount()
        flourishes.end()
        waves.end()
        publish()
        if let ended { report(ended) }
    }

    var onEvent: ((String) -> Void)?                        // "count", "stop", "done": for the stage's probe

    deinit {
        countTask?.cancel()
        flourishes.end()
        waves.end()
        // The voice keeps its handlers on the main thread.
        if let gateHandler {
            if Thread.isMainThread {
                NorwegianVoice.shared.removeGateHandler(gateHandler)
            } else {
                DispatchQueue.main.async { NorwegianVoice.shared.removeGateHandler(gateHandler) }
            }
        }
    }

    // MARK: The count

    /// The one count this object holds, from the call of `run` until its last light has gone.
    private struct Count {
        /// `waiting` for the voice, `scheduled` with the music and waiting for its notes, `running` through its
        /// steps, `lingering` while the lights and the rings go out.
        enum Phase { case waiting, scheduled, running, lingering }

        let id: Int
        let plan: TonePlan
        let tracks: Set<String>
        var soundOn: Bool
        let automatic: Bool
        /// True once the child has asked for this count while it waited for the voice.
        var wasAskedFor = false
        var completion: ((Bool) -> Void)?
        var phase = Phase.waiting
        var notBefore: Date?
        /// What the music answered with: the notes of this count and of nothing else.
        var token: Int?
        /// The moment the start of the plan is heard (or, without notes, seen).
        var origin: Date?
        var next = 0
    }

    /// How long a count waits for the voice before it gives up, and how often it looks for itself meanwhile.
    private static let patience = 12.0, lookEvery = 0.25
    /// After the last step: when the dimming ends, when the rings go, and how long they take to fade.
    private static let lightsLinger = 0.6, ringsLinger = 1.2, fade = 0.4
    /// A timer may wake a moment before its date by the wall clock; this much early still counts as on time.
    private static let earliness = 0.005
    private static let flourishPulses = 3
    /// How long after a waiting count's date a flourish still leaves its last pulse to that count.
    private static let handoverGrace = 0.05

    /// Reduce Motion, or a frozen process: a flourish is motion and nothing else, so it is not shown at all.
    private static var isCalm: Bool { UIAccessibility.isReduceMotionEnabled || GardenStage.isFrozen }

    private var count: Count?
    private var countTask: Task<Void, Never>?
    private var gateHandler: Int?
    private var countLights: [String: BeadLighting] = [:]
    private var flourishes = Layer()
    private var waves = Layer()
    /// Identifies a count or a passage, so that a callback or a timer that arrives late finds out that it is late.
    private var serial = 0
    private var beat = 0

    /// Waits for the date and for the voice. The gate handler is this count's own and lives only as long as the wait:
    /// it starts the count in the turn in which the voice is reported idle. From the date on the wait also looks
    /// for itself a few times a second, so that one report that never arrives cannot cost the child the count.
    private func wait(_ id: Int, notBefore: Date) {
        let deadline = Date().addingTimeInterval(Self.patience)
        count?.notBefore = notBefore
        gateHandler = NorwegianVoice.shared.addGateHandler { [weak self] in self?.lookAgain(id) }
        countTask = Task { @MainActor [weak self] in
            await Self.sleep(until: min(notBefore, deadline))
            while !Task.isCancelled, Date() < deadline {
                self?.lookAgain(id)
                await Self.sleep(until: min(deadline, Date().addingTimeInterval(Self.lookEvery)))
            }
            guard !Task.isCancelled else { return }
            self?.giveUp(id)
        }
        lookAgain(id)
    }

    private func lookAgain(_ id: Int) {
        guard let count, count.id == id, count.phase == .waiting, let notBefore = count.notBefore,
              notBefore.timeIntervalSinceNow <= Self.earliness, NorwegianVoice.shared.isIdle else { return }
        begin(id)
    }

    private func giveUp(_ id: Int) {
        guard let count, count.id == id, count.phase == .waiting else { return }
        endCount()
    }

    /// The count leaves its wait: it takes its tracks, ends every flourish and asks for its notes.
    private func begin(_ id: Int) {
        guard var count, count.id == id, count.phase == .waiting else { return }
        stopCountTimers()
        count.phase = .scheduled
        self.count = count
        runningTracks = count.tracks
        flourishes.end()
        guard count.soundOn else { return startSteps(id, at: Date()) }
        let result = GardenMusic.shared.play(count.plan, automatic: count.automatic && !count.wasAskedFor) { [weak self] date in
            self?.notesScheduled(id, at: date)
        }
        // The music may have answered inside the call, and a dropped plan has ended the count by now.
        guard self.count?.id == id else { return }
        switch result {
        case .played(let token):
            self.count?.token = token
            // Until the notes are scheduled nothing is lit, but the flourish has gone.
            publish()
        case .thinned, .unavailable:
            startSteps(id, at: Date())
        }
    }

    private func notesScheduled(_ id: Int, at date: Date?) {
        // The notes have one start: once it is known, a second report changes nothing.
        guard let count, count.id == id, count.phase == .scheduled, count.origin == nil else { return }
        guard let date else {
            // A newer plan or a cancel dropped the notes before they were scheduled: no lights without them.
            endCount()
            return
        }
        // The notes are scheduled, and their start is heard at `date`: a moment later, and later still on
        // wireless headphones. The first light waits for that moment, as every further step waits for its own.
        guard date.timeIntervalSinceNow > Self.earliness else { return startSteps(id, at: date) }
        self.count?.origin = date
        countTask = Task { @MainActor [weak self] in
            await Self.sleep(until: date)
            guard !Task.isCancelled else { return }
            self?.startSteps(id, at: date)
        }
    }

    /// The count really starts: its tracks dim and the first step is lit in this turn, never earlier. Every further
    /// step is lit at its own time after `origin`, where the plan's notes are.
    private func startSteps(_ id: Int, at origin: Date) {
        guard var count, count.id == id, count.phase == .scheduled else { return }
        count.phase = .running
        count.origin = origin
        self.count = count
        beat += 1
        for track in count.plan.tracks {
            countLights[track.id] = BeadLighting(lit: track.startLit, pulse: 0..<0, beat: beat, rings: [], dims: true)
        }
        lightNextStep()
        countTask = Task { @MainActor [weak self] in
            while let date = self?.nextStepDate(id) {
                await Self.sleep(until: date)
                guard !Task.isCancelled else { return }
                self?.lightDueSteps(id)
            }
            guard let last = self?.lastStepDate(id) else { return }
            await Self.sleep(until: last.addingTimeInterval(NumberTones.eighth))
            guard !Task.isCancelled else { return }
            self?.finish(id)
            await Self.sleep(until: last.addingTimeInterval(Self.lightsLinger))
            guard !Task.isCancelled else { return }
            self?.rest(id)
            await Self.sleep(until: last.addingTimeInterval(Self.ringsLinger))
            guard !Task.isCancelled else { return }
            self?.dropRings(id)
            await Self.sleep(until: last.addingTimeInterval(Self.ringsLinger + Self.fade))
            guard !Task.isCancelled else { return }
            self?.clear(id)
        }
        publish()
        onEvent?("count")
    }

    private func nextStepDate(_ id: Int) -> Date? {
        guard let count, count.id == id, count.phase == .running, let origin = count.origin,
              count.next < count.plan.steps.count else { return nil }
        return origin.addingTimeInterval(count.plan.steps[count.next].offset)
    }

    private func lastStepDate(_ id: Int) -> Date? {
        guard let count, count.id == id, count.phase == .running, let origin = count.origin,
              let last = count.plan.steps.last else { return nil }
        return origin.addingTimeInterval(last.offset)
    }

    /// Lights the step whose time has come. After a stall (a busy main thread, a suspended app) the steps that
    /// are due as well follow in this same turn, each published in its order: the screen changes once and the
    /// lights are back with their notes.
    private func lightDueSteps(_ id: Int) {
        guard let count, count.id == id, count.phase == .running else { return }
        let now = Date()
        repeat {
            lightNextStep()
            publish()
        } while nextStepDate(id).map { $0 <= now } ?? false
    }

    /// Moves the count on by one step: its chunk swells and is counted, the chunk before returns, a completed ten
    /// gets its ring, and a track whose last step has had its eighth is reported in `pops`.
    private func lightNextStep() {
        guard var count, count.next < count.plan.steps.count else { return }
        let steps = count.plan.steps
        let step = steps[count.next]
        beat += 1
        for (track, light) in countLights where track != step.track && !light.pulse.isEmpty {
            countLights[track]?.pulse = 0..<0
            countLights[track]?.beat = beat
        }
        var light = countLights[step.track] ?? BeadLighting(lit: 0, pulse: 0..<0, beat: beat, rings: [], dims: true)
        light.lit = step.lit
        light.pulse = step.pulse
        light.beat = beat
        if let ring = step.ring { light.rings.insert(ring) }
        countLights[step.track] = light
        if count.next > 0 {
            let previous = steps[count.next - 1].track
            if previous != step.track, !steps[count.next...].contains(where: { $0.track == previous }) {
                pops[previous, default: 0] += 1
            }
        }
        count.next += 1
        self.count = count
    }

    /// One eighth after the last step the count is over, although its lights linger: from here on a tap starts
    /// it again, and whoever waited for it may go on.
    private func finish(_ id: Int) {
        guard var count, count.id == id, count.phase == .running else { return }
        let completion = count.completion
        count.phase = .lingering
        count.completion = nil
        self.count = count
        runningTracks = []
        if let last = count.plan.steps.last { pops[last.track, default: 0] += 1 }
        onEvent?("done")
        completion?(true)
    }

    /// The dimming ends and the last chunk returns. The entries stay, so that this is a step like the others
    /// and the rings keep their frame.
    private func rest(_ id: Int) {
        guard let count, count.id == id, count.phase == .lingering else { return }
        beat += 1
        for track in countLights.keys {
            countLights[track]?.dims = false
            countLights[track]?.pulse = 0..<0
            countLights[track]?.beat = beat
        }
        publish()
    }

    /// The rings go while their tracks are still lit, which is what lets them fade: a ring whose lighting is
    /// taken away altogether disappears at once, as a cancel needs it.
    private func dropRings(_ id: Int) {
        guard let count, count.id == id, count.phase == .lingering else { return }
        for track in countLights.keys {
            countLights[track]?.rings = []
        }
        publish()
    }

    private func clear(_ id: Int) {
        guard let count, count.id == id, count.phase == .lingering else { return }
        self.count = nil
        countTask = nil
        countLights = [:]
        publish()
    }

    /// Ends the count, whatever its phase, and says so.
    private func endCount() {
        guard let ended = takeCount() else { return }
        publish()
        report(ended)
    }

    /// Lets go of the count and clears its lights, without publishing: the caller publishes once and then reports.
    private func takeCount() -> Count? {
        guard let count else { return nil }
        self.count = nil
        stopCountTimers()
        runningTracks = []
        countLights = [:]
        return count
    }

    /// Fades the notes of a count that has been let go, by its own token (so a plan that somebody else has started
    /// since is never cut; the last note may still ring while the lights linger), and tells whoever asked.
    private func report(_ ended: Count) {
        if let token = ended.token { GardenMusic.shared.cancelTones(token) }
        if ended.phase == .running { onEvent?("stop") }
        ended.completion?(false)
    }

    private func stopCountTimers() {
        countTask?.cancel()
        countTask = nil
        if let gateHandler { NorwegianVoice.shared.removeGateHandler(gateHandler) }
        gateHandler = nil
    }

    // MARK: Flourishes and waves

    private enum PassageKind { case flourish, wave }

    /// One pulse of a flourish or a wave: when it comes, and on each track which dots swell and how many count
    /// as reached.
    private struct Pulse {
        var offset: Double
        var marks: [String: (lit: Int, range: Range<Int>)] = [:]
    }

    /// A flourish or a wave on its way.
    private struct Passage {
        let tracks: Set<String>
        let pulses: [Pulse]
        let origin: Date
        var next = 0
        var task: Task<Void, Never>?
    }

    /// The lights of all flourishes, or of all waves, and what paces them. Two passages of one layer never
    /// share a track.
    private struct Layer {
        var lights: [String: BeadLighting] = [:]
        var passages: [Int: Passage] = [:]

        /// Ends every passage, or only those on one of `tracks`, and takes their lights away.
        mutating func end(on tracks: Set<String>? = nil) {
            for (id, passage) in passages {
                if let tracks, passage.tracks.isDisjoint(with: tracks) { continue }
                passage.task?.cancel()
                passage.tracks.forEach { lights[$0] = nil }
                passages[id] = nil
            }
        }
    }

    private func withLayer<Result>(_ kind: PassageKind, _ body: (inout Layer) -> Result) -> Result {
        switch kind {
        case .flourish: return body(&flourishes)
        case .wave: return body(&waves)
        }
    }

    /// Shows `pulses` in place of whatever passage of the same kind is on their tracks: the first in this turn,
    /// the others at their times, the last for one eighth (a flourish's last a little longer when a count is about
    /// to take over). Then the swollen dots return, and the entries are removed once they have settled.
    private func perform(_ pulses: [Pulse], as kind: PassageKind) {
        guard let last = pulses.last else { return }
        let tracks = Set(pulses.flatMap { $0.marks.keys })
        let origin = Date()
        let end = origin.addingTimeInterval(last.offset + NumberTones.eighth)
        serial += 1
        let id = serial
        withLayer(kind) { layer in
            layer.end(on: tracks)
            layer.passages[id] = Passage(tracks: tracks, pulses: pulses, origin: origin)
        }
        showDuePulses(id, kind)
        let task = Task { @MainActor [weak self] in
            while let date = self?.nextPulseDate(id, kind) {
                await Self.sleep(until: date)
                guard !Task.isCancelled else { return }
                self?.showDuePulses(id, kind)
            }
            await Self.sleep(until: end)
            guard !Task.isCancelled else { return }
            var settled = end
            if kind == .flourish, let handover = self?.handover(after: end) {
                await Self.sleep(until: handover)
                guard !Task.isCancelled else { return }
                settled = handover
            }
            self?.settle(id, kind)
            await Self.sleep(until: settled.addingTimeInterval(Self.fade))
            guard !Task.isCancelled else { return }
            self?.remove(id, kind)
        }
        withLayer(kind) { $0.passages[id]?.task = task }
    }

    /// A count that is about to begin takes a flourish's lights over itself. When it waits for nothing but a date
    /// that lies less than an eighth after the flourish's last pulse, that pulse stays until the count begins and
    /// ends the flourish, so the frame changes once and not twice within one eighth. The answer is a moment after
    /// the count's date: should the voice keep the count waiting after all, the pulse returns then.
    private func handover(after end: Date) -> Date? {
        guard let count, count.phase == .waiting, let notBefore = count.notBefore, NorwegianVoice.shared.isIdle,
              notBefore > end, notBefore.timeIntervalSince(end) < NumberTones.eighth else { return nil }
        return notBefore.addingTimeInterval(Self.handoverGrace)
    }

    private func nextPulseDate(_ id: Int, _ kind: PassageKind) -> Date? {
        withLayer(kind) { layer in
            guard let passage = layer.passages[id], passage.next < passage.pulses.count else { return nil }
            return passage.origin.addingTimeInterval(passage.pulses[passage.next].offset)
        }
    }

    /// Shows the pulse whose time has come and, after a stall, those that are due as well, each published in its
    /// order, so a wave of n steps always publishes n pulses.
    private func showDuePulses(_ id: Int, _ kind: PassageKind) {
        let now = Date()
        repeat {
            beat += 1
            let beat = self.beat
            let shown = withLayer(kind) { layer -> Bool in
                guard var passage = layer.passages[id], passage.next < passage.pulses.count else { return false }
                let pulse = passage.pulses[passage.next]
                for track in passage.tracks where pulse.marks[track] == nil && layer.lights[track]?.pulse.isEmpty == false {
                    layer.lights[track]?.pulse = 0..<0
                    layer.lights[track]?.beat = beat
                }
                for (track, mark) in pulse.marks {
                    layer.lights[track] = BeadLighting(lit: mark.lit, pulse: mark.range, beat: beat, rings: [], dims: false)
                }
                passage.next += 1
                layer.passages[id] = passage
                return true
            }
            guard shown else { return }
            publish()
        } while nextPulseDate(id, kind).map { $0 <= now } ?? false
    }

    /// The last pulse has had its eighth: what swelled returns. The entries stay for a moment, so that the return
    /// is a step like the others.
    private func settle(_ id: Int, _ kind: PassageKind) {
        beat += 1
        let beat = self.beat
        withLayer(kind) { layer in
            guard let passage = layer.passages[id] else { return }
            for track in passage.tracks where layer.lights[track]?.pulse.isEmpty == false {
                layer.lights[track]?.pulse = 0..<0
                layer.lights[track]?.beat = beat
            }
        }
        publish()
    }

    private func remove(_ id: Int, _ kind: PassageKind) {
        withLayer(kind) { layer in
            guard let passage = layer.passages[id] else { return }
            passage.tracks.forEach { layer.lights[$0] = nil }
            layer.passages[id] = nil
        }
        publish()
    }

    // MARK: Publishing and time

    /// The three kinds of light as one picture: a count is shown before a flourish, a flourish before a wave.
    /// Published only when the picture changed, so a cancel with nothing to cancel wakes no view.
    private func publish() {
        var merged = waves.lights
        merged.merge(flourishes.lights) { _, flourish in flourish }
        merged.merge(countLights) { _, count in count }
        if merged != lighting { lighting = merged }
    }

    /// Sleeps to a moment on the wall clock, which is the clock the notes' start is reported on. Returns at once
    /// when the moment has passed, and early when the task is cancelled: the caller asks which. The tolerance is
    /// stated, because the system's own would let a step come a few hundredths of a second after its note.
    private static func sleep(until date: Date) async {
        let wait = date.timeIntervalSinceNow
        if wait > 0 { try? await Task.sleep(for: .seconds(wait), tolerance: .milliseconds(5)) }
    }
}

/// A frame whose content is lit by the count of its track and which can count itself when tapped.
///
/// The frame finds the window's count-along through the stage in the environment; without a stage it draws its
/// content unlit and does nothing else. Only the frame is drawn again at a step, never the screen around it.
/// With the tap enabled the whole frame is one tap target: a tap on a track that is being counted stops the
/// count, any other tap counts `plan()` at once, and the frame offers the same count to VoiceOver as the action
/// «Spill tallet». A tap whose count has to wait for the voice is answered by the frame with one small pop of its
/// dots, or with a short dip of its opacity when calm. A frame that never takes a tap has none of this. Labels and
/// identifiers of the content are left alone.
struct CountedFrame<Content: View>: View {
    /// Whether a tap on the frame starts and stops its count.
    enum Tap { case never, always, when(Bool) }

    private let track: String
    private let tap: Tap
    private let plan: () -> TonePlan?
    private let content: (BeadLighting?) -> Content

    @Environment(\.gardenStage) private var stage

    init(_ track: String, tap: Tap = .never, plan: @escaping () -> TonePlan?,
         @ViewBuilder content: @escaping (BeadLighting?) -> Content) {
        self.track = track
        self.tap = tap
        self.plan = plan
        self.content = content
    }

    var body: some View {
        if let stage {
            LitContent(counter: stage.counter, track: track, taps: taps, plan: plan, content: content)
        } else {
            content(nil)
        }
    }

    /// Nil for a frame that never takes a tap: it gets no tap target at all.
    private var taps: Bool? {
        switch tap {
        case .never: return nil
        case .always: return true
        case .when(let isOn): return isOn
        }
    }
}

/// The part of a counted frame that watches the count-along, so that a step draws this view again and nothing above it.
private struct LitContent<Content: View>: View {
    @ObservedObject var counter: CountAlong
    let track: String
    let taps: Bool?
    let plan: () -> TonePlan?
    let content: (BeadLighting?) -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// True for the moment in which the frame answers a tap whose count still waits for the voice.
    @State private var isAnswering = false

    private var isCalm: Bool { reduceMotion || GardenStage.isFrozen }

    var body: some View {
        let lit = content(counter.lighting[track])
            .environment(\.isInCountedFrame, true)
            .environment(\.isPopping, isAnswering && !isCalm)
        if let taps {
            lit
                .opacity(isAnswering && isCalm ? 0.6 : 1)
                .contentShape(Rectangle())
                // A plain tap: it takes neither a scroll nor a drop away from what lies around the frame.
                .gesture(TapGesture().onEnded(toggle), including: taps ? .all : .subviews)
                .countAction(track, plan: taps ? plan : { nil })
        } else {
            lit
        }
    }

    private func toggle() {
        if counter.runningTracks.contains(track) {
            counter.cancel()
        } else if let plan = plan() {
            counter.run(plan, start: .now, soundOn: SoundCuePlayer.isSoundOn(), automatic: false)
            if counter.isWaiting { answer() }
        }
    }

    /// The tap has only hurried a count that waits for the voice, and nothing else on screen would change before
    /// the sentence has ended: the frame says at once that it was touched. All its dots swell where they
    /// stand and spring back, so a large frame never reaches the number beside it; when calm the frame's opacity
    /// dips and returns within 0.3 s. Without a sound, because the voice is speaking. The second of two quick taps
    /// leaves the answer that has just begun alone: starting it again would cut it off half way.
    private func answer() {
        guard !isAnswering else { return }
        let calm = isCalm
        withAnimation(.easeOut(duration: calm ? 0.08 : 0.07)) {
            isAnswering = true
        } completion: {
            withAnimation(calm ? .easeIn(duration: 0.17) : Feel.pop(calm)) { isAnswering = false }
        }
    }
}

extension View {
    /// Used inside BeadGroup.dot(at:), on filled dots only.
    ///
    /// A dot that is still to be counted is drawn at 0.30 and a dot of the chunk that is counted now swells
    /// (to 1.18 in a count, to 1.12 in a flourish or a wave). The swell follows the frame's one animation
    /// (`litFrame`); only the change of opacity is animated here, in 0.2 s. When calm nothing swells, and a wave,
    /// which has nothing else to show, steps its tens up from 0.6 instead. Under Increase Contrast and with Dim
    /// Flashing Lights on nothing dims: a counted dot gets a 2 pt ink ring.
    func litDot(_ index: Int, _ lighting: BeadLighting?) -> some View {
        modifier(LitDot(index: index, lighting: lighting))
    }

    /// Used on BeadGroup's stack: the one implicit animation.
    ///
    /// The frame reads Reduce Motion and the contrast settings once and hands them to its dots, so a dot frame
    /// needs no environment value of its own. Its animation follows the lighting's `beat`; a frame whose lighting
    /// is taken away returns in the same screen update, without animation.
    func litFrame(_ lighting: BeadLighting?) -> some View {
        modifier(LitFrame(lighting: lighting))
    }

    /// The VoiceOver action "Spill tallet".
    ///
    /// Offered while `plan` gives a plan that counts something and the window has a stage. It plays the count from
    /// its start, with its notes also while VoiceOver runs, because it is asked for; it never stops a count, so
    /// `track`, which names the frame the plan belongs to, is not needed to decide anything.
    func countAction(_ track: String, plan: @escaping () -> TonePlan?) -> some View {
        modifier(CountAction(plan: plan))
    }
}

/// The rings round the completed tens of a dot frame, drawn as an overlay so that the frame never changes size.
///
/// A ring is a mathematical mark: it says that these ten dots are one ten. It draws itself in 0.45 s when its ten
/// is complete, fades when the count is over and disappears at once when the count is cancelled or a new count
/// takes its place. When calm it fades in instead of drawing itself.
struct TenRings: View {
    private let lighting: BeadLighting?
    private let total: Int
    private let columns: Int
    private let diameter: CGFloat
    private let spacing: CGFloat
    private let tenGap: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(lighting: BeadLighting?, total: Int, columns: Int, diameter: CGFloat, spacing: CGFloat, tenGap: CGFloat) {
        self.lighting = lighting
        self.total = total
        self.columns = max(1, columns)
        self.diameter = diameter
        self.spacing = spacing
        self.tenGap = tenGap
    }

    var body: some View {
        let calm = reduceMotion || GardenStage.isFrozen
        ZStack(alignment: .topLeading) {
            ForEach(rings, id: \.self) { ten in
                TenRing(cornerRadius: diameter * 0.6, lineWidth: max(2, diameter * 0.12), calm: calm)
                    .frame(width: rowWidth + 2 * air, height: tenHeight + 2 * air)
                    .offset(x: -air, y: top(of: ten) - air)
                    .transition(calm ? .opacity : .asymmetric(insertion: .identity, removal: .opacity))
            }
        }
        .animation(fades(calm) ? .easeOut(duration: 0.4) : nil, value: rings)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Whether a ring that comes or goes now does so with the fade. Rings fade out when their count is over, and
    /// when calm they also fade in. While a count is running a ring only goes because a new count has taken the
    /// frame over: it then goes at once. A ring that was still fading would be taken back into use when the new
    /// count comes to that ten, and would fade in instead of drawing itself. Without a lighting nothing fades:
    /// a cancel clears the frame in one screen update.
    private func fades(_ calm: Bool) -> Bool {
        guard let lighting else { return false }
        return calm || !lighting.dims
    }

    /// The tens to ring, in order. A ten is ringed only when all of its dots are in the frame and its rows hold
    /// nothing else, which is true of rows of five and of ten.
    private var rings: [Int] {
        guard let lighting, 10 % columns == 0 else { return [] }
        return lighting.rings.filter { $0 >= 0 && ($0 + 1) * 10 <= total }.sorted()
    }

    private var rowsPerTen: Int { 10 / columns }
    /// The room between the dots and their ring.
    private var air: CGFloat { spacing * 0.5 }
    private var rowWidth: CGFloat { CGFloat(columns) * diameter + CGFloat(columns - 1) * spacing }
    private var tenHeight: CGFloat { CGFloat(rowsPerTen) * diameter + CGFloat(rowsPerTen - 1) * spacing }

    /// Where the first row of a ten begins: the rows above it, and one wider gap after every ten.
    private func top(of ten: Int) -> CGFloat {
        CGFloat(ten * rowsPerTen) * (diameter + spacing) + CGFloat(ten) * tenGap
    }
}

// MARK: - Private views

/// One ring. It draws itself once, when it appears; after that it only waits to be removed.
private struct TenRing: View {
    let cornerRadius: CGFloat
    let lineWidth: CGFloat
    let calm: Bool

    @State private var isDrawn = false

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .trim(from: 0, to: calm || isDrawn ? 1 : 0)
            .stroke(GardenStyle.ink.opacity(0.55), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            .animation(calm ? nil : .easeOut(duration: 0.45), value: isDrawn)
            .onAppear { isDrawn = true }
    }
}

/// What a lit frame tells its dots.
private struct LitStyle: Equatable {
    /// The dots stand in a counted frame: they keep one shape whether a count runs or not, so that the first
    /// step of a count is a change like every other and can be animated.
    var inCountedFrame = false
    /// No dot swells. True until a lit frame says otherwise, so a dot outside one never moves.
    var isCalm = true
    /// The frame answers a tap: every dot swells for a moment.
    var isPopping = false
    /// Increase Contrast or Dim Flashing Lights: counted dots are marked with a ring instead of dimming the others.
    var marksCounted = false
}

private struct LitStyleKey: EnvironmentKey {
    static let defaultValue = LitStyle()
}

private struct CountedFrameKey: EnvironmentKey {
    static let defaultValue = false
}

private struct PoppingFrameKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var litStyle: LitStyle {
        get { self[LitStyleKey.self] }
        set { self[LitStyleKey.self] = newValue }
    }

    var isInCountedFrame: Bool {
        get { self[CountedFrameKey.self] }
        set { self[CountedFrameKey.self] = newValue }
    }

    var isPopping: Bool {
        get { self[PoppingFrameKey.self] }
        set { self[PoppingFrameKey.self] = newValue }
    }
}

private struct LitFrame: ViewModifier {
    let lighting: BeadLighting?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityDimFlashingLights) private var dimFlashingLights
    @Environment(\.isInCountedFrame) private var inCountedFrame
    @Environment(\.isPopping) private var isPopping

    func body(content: Content) -> some View {
        let calm = reduceMotion || GardenStage.isFrozen
        content
            .environment(\.litStyle, LitStyle(inCountedFrame: inCountedFrame, isCalm: calm, isPopping: isPopping,
                                              marksCounted: contrast == .increased || dimFlashingLights))
            // Without a lighting there is no animation: a cancel clears the frame in the same screen update, and a
            // quantity that changes in that update is not animated by a spring that was meant for the count.
            .animation(lighting == nil ? nil : Feel.countPulse(calm), value: lighting?.beat)
    }
}

private struct LitDot: ViewModifier {
    let index: Int
    let lighting: BeadLighting?

    @Environment(\.litStyle) private var style

    /// How the dot is drawn apart from its size: the part that fades.
    private struct Look: Equatable {
        var opacity = 1.0
        var isMarked = false
    }

    func body(content: Content) -> some View {
        // Every other dot frame of the app (pieces, cards, chips) is drawn exactly as before.
        if style.inCountedFrame || lighting != nil {
            let look = look
            content
                .overlay {
                    if style.marksCounted {
                        Circle()
                            .strokeBorder(GardenStyle.ink, lineWidth: 2)
                            .opacity(look.isMarked ? 1 : 0)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .opacity(look.opacity)
                .animation(lighting == nil ? nil : .easeOut(duration: 0.2), value: look)
                .scaleEffect(scale)
        } else {
            content
        }
    }

    private var look: Look {
        guard let lighting else { return Look() }
        let isCounted = index < lighting.lit
        if lighting.dims {
            return style.marksCounted ? Look(isMarked: isCounted) : Look(opacity: isCounted ? 1 : 0.30)
        }
        // A wave has no dimming, and when calm no swell either: its tens step up from a lighter tone.
        return Look(opacity: style.isCalm && !isCounted ? 0.6 : 1)
    }

    private var scale: CGFloat {
        if style.isPopping { return 1.25 }
        guard let lighting, !style.isCalm, lighting.pulse.contains(index) else { return 1 }
        return lighting.dims ? 1.18 : 1.12
    }
}

private struct CountAction: ViewModifier {
    let plan: () -> TonePlan?

    @Environment(\.gardenStage) private var stage

    func body(content: Content) -> some View {
        content.accessibilityActions {
            if let stage, countsSomething {
                Button("Spill tallet") {
                    guard let plan = plan() else { return }
                    stage.counter.run(plan, start: .now, soundOn: SoundCuePlayer.isSoundOn(), automatic: false)
                }
            }
        }
    }

    /// A plan without a step (a group of no dots) is nothing to play, so it is not offered either.
    private var countsSomething: Bool {
        plan().map { !$0.steps.isEmpty } ?? false
    }
}
