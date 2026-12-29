import Foundation

// The quiet sounds that accompany a choice, a change and a success (version 12), tuned to the
// garden's one key in version 14.
//
// They are synthesised here from a few lines of arithmetic instead of being recorded: every
// cue is original, the app ships no sound files, and `Tests/run.sh` checks the waveforms like
// the number rules (loudness, length, silent start and end, no DC offset, reproducibility).
// `SoundCuePlayer` in Theme.swift turns them into audio buffers and plays them.
//
// Every cue with a pitch sits on the five tones that the count notes and the music use, C D E
// G A (C major pentatonic), so nothing the app sounds is out of tune with the rest: the tick's
// four variants are A5, C6, D6 and E6 over a body partial one octave below, the knock is a D4,
// the chime rises through E5, G5 and C6 and the star is an E6. The chime and the star are
// bells: the count notes are wooden mallet notes, as the chime was before, and a celebration
// must never be heard as a number. `tonalFundamentals(for:)` lists the pitches, and the checks
// hold them to the scale.
//
// All cues stay far below the speech: their peaks lie between about -28 and -22 dBFS, they
// start and end in silence and none lasts more than two seconds. Nothing is shrill: the noise
// in paper, tick, knock and applause is low-pass filtered, and every tone stays below about
// 4.2 kHz. Foundation only, so the checks run with plain swiftc.

/// One of the app's sound cues.
enum SoundCue: String, CaseIterable {
    /// A choice: opening a game, the map or a map task, the next task, going back. A soft
    /// slide of paper.
    case paper
    /// A change that sounds no count notes: a bar chosen for cutting, sound switched on, a
    /// selection cleared, or a step whose notes cannot play. A small wooden tick.
    case tick
    /// A refused move or a wrong answer: a soft, low, neutral knock, never a buzzer.
    case knock
    /// A solved task: three soft rising bell notes.
    case chime
    /// A finished task on Talløyene: a faint, distant ripple of applause.
    case applause
    /// A star earned: one soft, high bell ting, the same for every star.
    case star

    /// The highest sample value of the cue, full scale being 1 (0.05 is about -26 dBFS).
    var peak: Float {
        switch self {
        case .paper: return 0.04
        case .tick: return 0.05
        case .knock: return 0.05
        case .chime: return 0.075
        case .applause: return 0.045
        case .star: return 0.04
        }
    }

    /// How many slightly different versions exist, so a quick series does not sound mechanical.
    var variants: Int {
        switch self {
        case .paper: return 3
        case .tick: return 4
        case .knock, .chime, .applause, .star: return 1
        }
    }

    /// The shortest time between two plays of this cue; a faster series is thinned out
    /// (dragging the Del opp slider ticks at most about twenty times a second). Stars are
    /// counted one sixteenth note (0.17 s) apart, and the star's interval leaves 0.05 s of
    /// slack below that step: a star that is played a little late must not silence the next
    /// one. Two stars that close overlap by 0.04 s at most, in the faint end of the first.
    var minimumInterval: TimeInterval {
        switch self {
        case .paper: return 0.12
        case .tick: return 0.045
        case .knock: return 0.15
        case .chime: return 0.3
        case .applause: return 1.5
        case .star: return 0.12
        }
    }
}

/// Decides whether a cue may sound now: never while sound is off, and not again sooner than the
/// cue's minimum interval. A refused play does not count as played.
struct SoundCueGate {
    private var lastPlayed: [SoundCue: TimeInterval] = [:]

    mutating func allows(_ cue: SoundCue, soundOn: Bool, at time: TimeInterval) -> Bool {
        guard soundOn else { return false }
        if let last = lastPlayed[cue], time - last < cue.minimumInterval { return false }
        lastPlayed[cue] = time
        return true
    }
}

/// The synthesis recipes. Every call with the same cue and variant returns the same samples
/// (mono, 32-bit float, `sampleRate`).
enum SoundRecipes {
    static let sampleRate = 44_100.0

    /// Whether the solved chime is a bell (the default) or the three mallet notes of versions 12
    /// and 13. Pitches, timing, length and peak are the same either way. The mallet notes have
    /// the partials of a count note, so three of them can be taken for three counted units:
    /// `false` is the way back only if the bell is disliked on a real iPad. A lever in the
    /// source, because the cues are rendered once, at launch.
    static var chimeIsBell = true

    static func samples(for cue: SoundCue, variant: Int = 0) -> [Float] {
        let variant = max(0, variant) % cue.variants
        let raw: [Float]
        switch cue {
        case .paper: raw = paper(variant: variant)
        case .tick: raw = tick(variant: variant)
        case .knock: raw = knock()
        case .chime: raw = chime()
        case .applause: raw = applause()
        case .star: raw = star()
        }
        return finished(raw, peak: cue.peak)
    }

    /// The pitches at which a cue rings, in hertz: for the tick the tone and the body partial of
    /// each variant in turn, for the chime its three notes. Each must be a tone of the scale
    /// C D E G A, and the checks hold the recipes to that. The brief inharmonic partials that
    /// make a knock a knock and a bell a bell are not listed, and paper and applause are noise
    /// without a pitch.
    static func tonalFundamentals(for cue: SoundCue) -> [Double] {
        switch cue {
        case .paper, .applause: return []
        case .tick: return tickPitches.flatMap { [$0, $0 * tickBodyRatio] }
        case .knock: return [knockFundamental]
        case .chime: return chimeNotes.map { $0.frequency }
        case .star: return [starPitch]
        }
    }

    // MARK: Pitches

    /// The tick's four variants: A5, C6, D6 and E6.
    private static let tickPitches = [880.000, 1_046.502, 1_174.659, 1_318.510]
    /// The tick's body partial lies one octave below its tone, so it is a tone of the scale too.
    private static let tickBodyRatio = 0.5
    /// The knock: D4.
    private static let knockFundamental = 293.665
    /// The chime: E5, G5 and C6, 75 ms apart, the last note the fullest.
    private static let chimeNotes: [(frequency: Double, onset: Double, gain: Double)] = [
        (659.255, 0.0, 0.82), (783.991, 0.075, 0.86), (1_046.502, 0.15, 1.0),
    ]
    /// The star: E6.
    private static let starPitch = 1_318.510

    // MARK: Recipes

    /// Band-limited noise with a fibrous texture whose brightness falls as it slides: a sheet
    /// of paper drawn softly over another.
    private static func paper(variant: Int) -> [Float] {
        let duration = 0.2
        let count = sampleCount(duration)
        var noise = CueNoise(seed: 0x9A9E_0000 &+ UInt64(variant))
        var texture = CueNoise(seed: 0x7E47_0000 &+ UInt64(variant))
        // Three one-pole low-passes in a row (18 dB per octave) keep the rustle soft, not hissy.
        var first: Float = 0, second: Float = 0, third: Float = 0, highPassState: Float = 0, fibre: Float = 0
        let highPassCoefficient = lowPassCoefficient(500)
        let fibreCoefficient = lowPassCoefficient(45)
        var out = [Float](repeating: 0, count: count)
        for index in 0..<count {
            let t = time(index)
            // The cut-off glides from 3.6 kHz down to 1.8 kHz.
            let coefficient = lowPassCoefficient(3_600 - 1_800 * (t / duration))
            first += coefficient * (noise.next() - first)
            second += coefficient * (first - second)
            third += coefficient * (second - third)
            highPassState += highPassCoefficient * (third - highPassState)
            let band = third - highPassState
            fibre += fibreCoefficient * (texture.next() - fibre)
            let grain = 0.62 + 0.38 * Float(min(1, max(-1, Double(fibre) * 6)))
            let envelope = raisedCosine(t / 0.028) * raisedCosine((duration - t) / 0.125)
            out[index] = band * grain * Float(envelope)
        }
        return out
    }

    /// A small wooden tick: a damped tone with a body partial one octave below and a soft noise
    /// touch at the very start. The four variants are four tones of the scale, so a quick
    /// series neither repeats one pitch nor leaves the key.
    private static func tick(variant: Int) -> [Float] {
        let frequency = tickPitches[variant % tickPitches.count]
        let count = sampleCount(0.08)
        var noise = CueNoise(seed: 0x71C4_0000 &+ UInt64(variant))
        var touch: Float = 0
        let touchCoefficient = lowPassCoefficient(2_800)
        var out = [Float](repeating: 0, count: count)
        for index in 0..<count {
            let t = time(index)
            let body = sin(2 * .pi * frequency * t) * exp(-t / 0.0105)
                + 0.42 * sin(2 * .pi * frequency * tickBodyRatio * t) * exp(-t / 0.017)
            touch += touchCoefficient * (noise.next() - touch)
            let transient = Double(touch) * exp(-t / 0.0014) * 0.9
            out[index] = Float((body + transient) * raisedCosine(t / 0.0007))
        }
        return out
    }

    /// A soft, low knock: a damped low tone with one inharmonic partial, like a fingertip on
    /// a wooden table. Pitched at D4, a tone of the scale and about as low as small iPad
    /// speakers still carry; the partial at 2.61 times that pitch falls between two notes on
    /// purpose, which keeps the knock a neutral thud and not a note.
    private static func knock() -> [Float] {
        let fundamental = knockFundamental
        let count = sampleCount(0.14)
        var noise = CueNoise(seed: 0x4B0C_0001)
        var touch: Float = 0
        let touchCoefficient = lowPassCoefficient(1_600)
        var out = [Float](repeating: 0, count: count)
        for index in 0..<count {
            let t = time(index)
            let body = sin(2 * .pi * fundamental * t) * exp(-t / 0.03)
                + 0.5 * sin(2 * .pi * fundamental * 2.61 * t) * exp(-t / 0.012)
            touch += touchCoefficient * (noise.next() - touch)
            let transient = Double(touch) * exp(-t / 0.0022) * 0.6
            out[index] = Float((body + transient) * raisedCosine(t / 0.0028))
        }
        return out
    }

    /// Three soft notes rising through a major triad (E, G, C) and ringing into one another:
    /// bells by default, the mallet notes of versions 12 and 13 when `chimeIsBell` is false.
    private static func chime() -> [Float] {
        let duration = 1.05
        let count = sampleCount(duration)
        let isBell = chimeIsBell
        var out = [Float](repeating: 0, count: count)
        for index in 0..<count {
            let t = time(index)
            var value = 0.0
            for note in chimeNotes where t >= note.onset {
                let local = t - note.onset
                value += isBell
                    ? bellNote(note.frequency, gain: note.gain, at: local)
                    : malletNote(note.frequency, gain: note.gain, at: local)
            }
            out[index] = Float(value * raisedCosine((duration - t) / 0.12))
        }
        return out
    }

    /// One bell note of the chime, `t` seconds after it was struck: two partials three
    /// thousandths apart in pitch, which shimmer two to three times a second, and a brief
    /// inharmonic partial for the strike. Nothing rings at twice or four times the pitch, where
    /// a count note has its partials: that is what tells the bell from a count.
    ///
    /// The pair is unequal on purpose (0.80 against 0.20). Where the two partials oppose each
    /// other the note is 4.4 dB weaker, and by the time they agree again it has faded by more
    /// than that, so the shimmer only makes the fading hesitate: once its last note has been
    /// struck, the chime's level never climbs back by more than about 1 dB (the checks allow
    /// 1.5 dB). A more evenly matched pair dips far deeper, and as the three notes dip at nearly
    /// the same moment, the whole chime would swell again shortly after it had begun to fade.
    private static func bellNote(_ f: Double, gain: Double, at t: Double) -> Double {
        let tone = 0.80 * sin(2 * .pi * f * t) * exp(-t / 0.30)
            + 0.20 * sin(2 * .pi * 1.003 * f * t) * exp(-t / 0.30)
            + 0.10 * sin(2 * .pi * 2.76 * f * t) * exp(-t / 0.06)
        return gain * tone * raisedCosine(t / 0.005)
    }

    /// One mallet note of the earlier chime, `t` seconds after it was struck: a warm second
    /// partial and a brief wooden fourth.
    private static func malletNote(_ f: Double, gain: Double, at t: Double) -> Double {
        let tone = sin(2 * .pi * f * t) * exp(-t / 0.30)
            + 0.16 * sin(2 * .pi * 2 * f * t) * exp(-t / 0.11)
            + 0.06 * sin(2 * .pi * 4 * f * t) * exp(-t / 0.045)
        return gain * tone * raisedCosine(t / 0.006)
    }

    /// A faint, distant ripple of applause: about a hundred short filtered noise claps whose
    /// density swells and fades, softened further by a low-pass filter.
    private static func applause() -> [Float] {
        let duration = 1.9
        let count = sampleCount(duration)
        var random = CueNoise(seed: 0xA991_A05E)
        var out = [Float](repeating: 0, count: count)
        let clapLength = sampleCount(0.014)
        let peakRate = 75.0 // claps per second at the fullest moment
        var t = 0.0
        while true {
            // Poisson process thinned by the density envelope.
            let uniform = Double(random.next()) * 0.5 + 0.5
            t += -log(max(uniform, 1e-9)) / peakRate
            if t >= duration - 0.05 { break }
            let density = raisedCosine(t / 0.15) * raisedCosine((duration - t) / 1.0)
            guard Double(random.next()) * 0.5 + 0.5 < density else { continue }
            let start = Int(t * sampleRate)
            let amplitude = Float(0.35 + 0.65 * (Double(random.next()) * 0.5 + 0.5))
            let highPassCoefficient = lowPassCoefficient(700 + 400 * (Double(random.next()) * 0.5 + 0.5))
            let lowPassCut = lowPassCoefficient(1_600 + 1_000 * (Double(random.next()) * 0.5 + 0.5))
            var lowPass: Float = 0, highPassState: Float = 0
            for offset in 0..<clapLength where start + offset < count {
                let local = Double(offset) / sampleRate
                lowPass += lowPassCut * (random.next() - lowPass)
                highPassState += highPassCoefficient * (lowPass - highPassState)
                let envelope = raisedCosine(local / 0.0004) * exp(-local / 0.0032)
                out[start + offset] += (lowPass - highPassState) * amplitude * Float(envelope)
            }
        }
        // Distance: a gentle low-pass over the whole crowd, then the overall swell.
        var smooth: Float = 0
        let distance = lowPassCoefficient(3_000)
        for index in 0..<count {
            smooth += distance * (out[index] - smooth)
            let t = time(index)
            out[index] = smooth * Float(raisedCosine(t / 0.1) * raisedCosine((duration - t) / 0.7))
        }
        return out
    }

    /// One soft bell ting, a single high E: like the chime's bell a detuned pair with a brief
    /// inharmonic strike partial, but short and dry, so that stars counted in a row stay
    /// separate sounds. The two equal halves of the pair drift apart and cancel after 0.15 s,
    /// so the ting has come to rest by itself when the release closes it.
    private static func star() -> [Float] {
        let duration = 0.16
        let count = sampleCount(duration)
        let f = starPitch
        var out = [Float](repeating: 0, count: count)
        for index in 0..<count {
            let t = time(index)
            let tone = 0.5 * sin(2 * .pi * f * t) * exp(-t / 0.09)
                + 0.5 * sin(2 * .pi * 1.0025 * f * t) * exp(-t / 0.09)
                + 0.12 * sin(2 * .pi * 2.76 * f * t) * exp(-t / 0.03)
            out[index] = Float(tone * raisedCosine(t / 0.003) * raisedCosine((duration - t) / 0.03))
        }
        return out
    }

    // MARK: Helpers

    /// Removes any offset, scales to the cue's peak and guarantees a silent first and last sample.
    private static func finished(_ samples: [Float], peak: Float) -> [Float] {
        guard !samples.isEmpty else { return samples }
        let mean = samples.reduce(0, +) / Float(samples.count)
        var out = samples.map { $0 - mean }
        // A short fade at both ends brings the very first and last sample to zero.
        let edge = min(sampleCount(0.002), out.count / 4)
        if edge > 0 {
            for index in 0..<edge {
                let gain = Float(raisedCosine(Double(index) / Double(edge)))
                out[index] *= gain
                out[out.count - 1 - index] *= gain
            }
        }
        let loudest = out.reduce(0) { max($0, abs($1)) }
        guard loudest > 0 else { return out }
        let scale = peak / loudest
        return out.map { $0 * scale }
    }

    private static func sampleCount(_ seconds: Double) -> Int {
        Int((seconds * sampleRate).rounded())
    }

    private static func time(_ index: Int) -> Double {
        Double(index) / sampleRate
    }

    /// 0 at or below 0, 1 at or above 1, a smooth half cosine in between.
    private static func raisedCosine(_ x: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        return 0.5 - 0.5 * cos(.pi * x)
    }

    /// The coefficient of a one-pole low-pass filter with the given cut-off.
    private static func lowPassCoefficient(_ hertz: Double) -> Float {
        Float(1 - exp(-2 * .pi * hertz / sampleRate))
    }
}

/// A tiny deterministic noise source (xorshift64*), so every cue sounds the same on every run.
struct CueNoise {
    private var state: UInt64

    init(seed: UInt64) {
        state = (seed &* 0x9E37_79B9_7F4A_7C15) | 1
    }

    /// The next value, uniform in [-1, 1).
    mutating func next() -> Float {
        state ^= state >> 12
        state ^= state << 25
        state ^= state >> 27
        let value = state &* 2_685_821_657_736_338_717
        return Float(value >> 40) / Float(1 << 23) - 1
    }
}
