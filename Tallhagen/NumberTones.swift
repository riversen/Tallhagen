import Foundation

// The count notes of the singing garden (version 14): one scale for everything that sounds, the
// voices and their recipes, and the plans that turn a quantity into notes and lights (a strum, a
// step note, a count-along). Foundation only, so the checks measure every note with plain swiftc.
//
// Like the sound cues, every note is synthesised from a few lines of arithmetic: nothing is
// recorded, the app ships no sound file, and every call with the same arguments returns the same
// samples. All of it is 22,050 Hz mono; the cues keep their own 44,100 Hz.
//
// The loops over samples are plain `while` loops over buffers on purpose: the checks run without
// optimisation, where a `for` over a range or a closure per sample costs ten times the
// arithmetic inside it.

/// The one scale of the garden, C major pentatonic from C3 to C7, as tone numbers: 0 = C3, 5 = C4, 10 = C5, 20 = C7.
enum GardenScale {
    static let sampleRate = 22_050.0
    static let tones = 0...20                              // C3 ... C7

    /// Semitones above C of the five steps C D E G A.
    private static let steps = [0, 2, 4, 7, 9]
    /// C3, the pitch of tone 0, in hertz.
    private static let lowestHertz = 130.8128

    /// The frequency of a tone: 130.8128 Hz (C3) raised by the tone's octave and by its step in C D E G A.
    /// A tone below 0 continues the scale downwards.
    static func hertz(_ tone: Int) -> Double {
        let step = ((tone % 5) + 5) % 5
        let octave = (tone - step) / 5
        return lowestHertz * pow(2, Double(12 * octave + steps[step]) / 12)
    }

    /// The tone of a note name: "G5" is 13. A name that is none of the 21 tones gives 0, the low C3, which lies
    /// below every melody and every count note, so a misspelt name in note data cannot pass for a wanted pitch.
    static func tone(named name: String) -> Int {
        let letters: [Character] = ["C", "D", "E", "G", "A"]
        guard name.count == 2, let letter = name.first, let step = letters.firstIndex(of: letter),
              let octave = name.last?.wholeNumberValue, tones.contains((octave - 3) * 5 + step) else { return 0 }
        return (octave - 3) * 5 + step
    }

    /// True within two cents of a scale tone in any octave, also above and below the 21 tones.
    static func isScaleTone(_ hertz: Double) -> Bool {
        guard hertz > 0, hertz.isFinite else { return false }
        let semitones = 12 * log2(hertz / lowestHertz)
        let nearest = semitones.rounded()
        guard abs(semitones - nearest) <= 0.02 else { return false }
        return steps.contains(((Int(nearest) % 12) + 12) % 12)
    }
}

/// The instruments: `wood`, `swell` and `log` sound nothing but quantities; the others play the music and the celebrations.
enum ToneVoice: String, CaseIterable { case wood, swell, log, kalimba, mallet, bell, reed, pluck }

/// The synthesis recipe of every voice, and the measures by which the checks tell the voices apart.
///
/// Seven voices are struck: a sum of partials, each a sine at a multiple of the pitch that dies away at its own
/// rate, under a short raised-cosine attack and a raised-cosine fade over the last 15 % of the note. Higher notes
/// ring shorter, as on a real instrument. The reed is the one sustained voice. No partial lies above 4.6 kHz, so
/// nothing is shrill and nothing folds back at this sample rate.
///
/// The two count voices must be told apart on a small speaker, so they differ in both envelope and spectrum:
/// `wood` is struck (loudest after about 6 ms, nearly a pure tone), `swell` rises over 45 ms and carries strong
/// second and third partials. `onsetShare`, `peakTime` and `brightness` put numbers on that difference. Every
/// measure but `level` reads its samples as a signal at `GardenScale.sampleRate`.
enum ToneRecipes {
    /// One note of a voice at 22,050 Hz mono, scaled to unit peak, without offset and silent at both ends. `hold`
    /// is how long the sustained reed is held, in seconds, and means nothing to a struck voice; `short` is the
    /// quick variant of a count note inside a run: the note damped with a time constant of 0.07 s and closed after
    /// 0.30 s.
    static func note(_ voice: ToneVoice, tone: Int, hold: Double = 0.3, short: Bool = false) -> [Float] {
        var samples = rawNote(voice, hertz: GardenScale.hertz(tone), hold: hold)
        if short { shorten(&samples) }
        return finished(samples)
    }

    /// The energy of the first 15 ms over the energy of the first 60 ms: large for a struck note, small for one that swells.
    static func onsetShare(_ samples: [Float]) -> Double {
        let early = energy(samples, upTo: Int(0.015 * GardenScale.sampleRate))
        let whole = energy(samples, upTo: Int(0.060 * GardenScale.sampleRate))
        return whole > 0 ? early / whole : 0
    }

    /// The time of the loudest sample, in seconds.
    static func peakTime(_ samples: [Float]) -> Double {
        var loudest: Float = 0
        var position = 0
        samples.withUnsafeBufferPointer { source in
            var index = 0
            while index < source.count {
                if abs(source[index]) > loudest {
                    loudest = abs(source[index])
                    position = index
                }
                index += 1
            }
        }
        return Double(position) / GardenScale.sampleRate
    }

    /// The brightness index: sum (x[n] - x[n-1])^2 / sum x[n]^2. It grows with the share of high partials.
    static func brightness(_ samples: [Float]) -> Double {
        let whole = energy(samples, upTo: samples.count)
        guard whole > 0 else { return 0 }
        var differences = 0.0
        samples.withUnsafeBufferPointer { source in
            var index = 1
            while index < source.count {
                let step = Double(source[index]) - Double(source[index - 1])
                differences += step * step
                index += 1
            }
        }
        return differences / whole
    }

    /// The share of the energy below `hertz`, through an eighth-order Butterworth low-pass (four cascaded biquads).
    static func energyShare(_ samples: [Float], below hertz: Double) -> Double {
        filteredShare(samples, corner: hertz, highPass: false)
    }

    /// The share of the energy above `hertz`, through an eighth-order Butterworth high-pass (four cascaded biquads).
    static func energyShare(_ samples: [Float], above hertz: Double) -> Double {
        filteredShare(samples, corner: hertz, highPass: true)
    }

    /// The level of one frequency: | sum x[n] e^(-2 pi i hertz n / sampleRate) |.
    static func level(of samples: [Float], at hertz: Double, sampleRate: Double) -> Double {
        guard sampleRate > 0 else { return 0 }
        let step = 2 * Double.pi * hertz / sampleRate
        var real = 0.0, imaginary = 0.0
        samples.withUnsafeBufferPointer { source in
            var index = 0
            while index < source.count {
                let phase = step * Double(index)
                real += Double(source[index]) * cos(phase)
                imaginary -= Double(source[index]) * sin(phase)
                index += 1
            }
        }
        return (real * real + imaginary * imaginary).squareRoot()
    }

    // MARK: Recipes

    /// One partial of a struck voice: a sine at `ratio` times the pitch that falls to 1/e of `amplitude` in `decay` seconds.
    private struct Partial {
        let ratio: Double, amplitude: Double, decay: Double

        init(_ ratio: Double, _ amplitude: Double, _ decay: Double) {
            self.ratio = ratio
            self.amplitude = amplitude
            self.decay = decay
        }
    }

    /// No partial above this frequency is rendered.
    private static let partialLimit = 4_600.0
    /// How long a count note rings in a quick run, and how fast it is damped there.
    private static let shortLength = 0.30, shortDecay = 0.07, shortFade = 0.05
    /// C5 and C6, the pitches at which the struck voices ring for their nominal time.
    private static let c5 = 523.251, c6 = 1_046.502
    /// G4, the middle of the mallet's range.
    private static let g4 = 391.995

    /// One `log` note of the hundred or the thousand chord: the ten note's recipe with every decay and the length
    /// 1.6 times as long, so that a chord outlasts the ten notes around it.
    fileprivate static func chordNote(tone: Int) -> [Float] {
        finished(rawNote(.log, hertz: GardenScale.hertz(tone), hold: 0, stretch: 1.6))
    }

    /// A note of a voice at a frequency before it is finished: neither centred nor scaled. `stretch` lengthens the
    /// decays and the length of the `log` voice, for the long notes of the hundred and thousand chords.
    private static func rawNote(_ voice: ToneVoice, hertz f: Double, hold: Double, stretch: Double = 1) -> [Double] {
        switch voice {
        case .wood:
            // Count voice 1: a struck wooden bar, almost a pure tone with a little second and fourth partial.
            let k = ringFactor(c5 / f, power: 0.35, limits: 0.55...1.2)
            return struck(f, [Partial(1, 1.00, 0.22 * k), Partial(2, 0.16, 0.09 * k), Partial(4, 0.06, 0.04 * k)],
                          attack: 0.006, length: 4.2 * 0.22 * k)
        case .swell:
            // Count voice 2: the same pitches with a soft 45 ms onset and strong second and third partials.
            let k = ringFactor(c5 / f, power: 0.35, limits: 0.55...1.2)
            return struck(f, [Partial(1, 1.00, 0.20 * k), Partial(2, 0.55, 0.20 * k), Partial(3, 0.30, 0.16 * k)],
                          attack: 0.045, length: 0.045 + 4.2 * 0.20 * k)
        case .log:
            // The ten note and the chords: a hollow log whose second partial is the strongest, so that the note
            // carries on a small speaker an octave above its low pitch, with a soft thump at the strike.
            var samples = struck(f, [Partial(1, 0.45, 0.30 * stretch), Partial(2, 1.00, 0.24 * stretch),
                                     Partial(3, 0.60, 0.14 * stretch), Partial(4, 0.20, 0.08 * stretch)],
                                 attack: 0.004, length: 4.2 * 0.30 * stretch)
            addThump(to: &samples)
            return samples
        case .kalimba:
            // A plucked tine: warm second partial and the brief, inharmonic click of the tine (5.42 times the pitch).
            let k = ringFactor(c5 / f, power: 0.30, limits: 0.6...1.2)
            return struck(f, [Partial(1, 1.00, 0.30 * k), Partial(2, 0.45, 0.22 * k), Partial(3, 0.12, 0.08 * k),
                              Partial(5.42, 0.14, 0.02)],
                          attack: 0.002, length: 4.2 * 0.30 * k)
        case .mallet:
            // A soft mallet on a resonator bar, with a slow tremolo of six beats a second that fades in after the strike.
            let k = ringFactor(g4 / f, power: 0.30, limits: 0.6...1.2)
            var samples = struck(f, [Partial(1, 1.00, 0.32 * k), Partial(2, 0.20, 0.16 * k), Partial(4, 0.30, 0.10 * k)],
                                 attack: 0.008, length: 4.2 * 0.32 * k)
            samples.withUnsafeMutableBufferPointer { out in
                var index = 0
                while index < out.count {
                    let t = time(index)
                    out[index] *= 1 - 0.20 * (0.5 - 0.5 * cos(2 * .pi * 6 * t)) * raisedCosine((t - 0.08) / 0.1)
                    index += 1
                }
            }
            return samples
        case .bell:
            // A small bell: two partials four thousandths apart in pitch, which shimmer slowly, and a brief inharmonic
            // strike partial. Nothing rings at twice the pitch, where the count voices have their partials.
            let k = ringFactor(c6 / f, power: 0.40, limits: 0.5...1.1)
            return struck(f, [Partial(1, 0.50, 0.42 * k), Partial(1.004, 0.50, 0.42 * k), Partial(2.76, 0.10, 0.06)],
                          attack: 0.004, length: 4.2 * 0.42 * k)
        case .reed:
            return reed(f, hold: hold)
        case .pluck:
            // A short, dry plucked string: six harmonics, the higher the weaker and the sooner gone.
            return struck(f, (1...6).map { Partial(Double($0), 1 / Double($0), 0.17 / pow(Double($0), 0.8)) },
                          attack: 0.002, length: 4.2 * 0.17)
        }
    }

    /// How much longer (or shorter) than nominal a struck note rings: `ratio` raised to `power`, kept inside `limits`.
    private static func ringFactor(_ ratio: Double, power: Double, limits: ClosedRange<Double>) -> Double {
        min(max(pow(ratio, power), limits.lowerBound), limits.upperBound)
    }

    /// The sum of the partials under a raised-cosine attack and a raised-cosine fade over the last 15 % of the length.
    private static func struck(_ f: Double, _ partials: [Partial], attack: Double, length: Double) -> [Double] {
        let rate = GardenScale.sampleRate
        let count = Int((length * rate).rounded())
        var samples = [Double](repeating: 0, count: count)
        samples.withUnsafeMutableBufferPointer { out in
            for partial in partials where partial.ratio * f <= partialLimit {
                let turn = 2 * Double.pi * partial.ratio * f / rate
                let fall = -1 / (partial.decay * rate)
                var index = 0
                while index < count {
                    let position = Double(index)
                    out[index] += partial.amplitude * exp(fall * position) * sin(turn * position)
                    index += 1
                }
            }
            var index = 0
            while index < count {
                let t = time(index)
                out[index] *= raisedCosine(t / attack) * raisedCosine((length - t) / (0.15 * length))
                index += 1
            }
        }
        return samples
    }

    /// The thump of the `log` voice: the first 50 ms of noise through a one-pole low-pass at 400 Hz, dying away
    /// within a few milliseconds. The noise is seeded, so every log note has the same thump.
    private static func addThump(to samples: inout [Double]) {
        var noise = CueNoise(seed: 0x106_7E17)
        let coefficient = 1 - exp(-2 * .pi * 400 / GardenScale.sampleRate)
        let count = min(samples.count, Int(0.05 * GardenScale.sampleRate))
        var state = 0.0
        var index = 0
        while index < count {
            let t = time(index)
            state += coefficient * (Double(noise.next()) - state)
            samples[index] += state * 0.5 * exp(-t / 0.008) * raisedCosine(t / 0.004)
            index += 1
        }
    }

    /// The reed, the one sustained voice: odd harmonics 1, 3 and 5, each weaker the higher it lies, under a 50 ms
    /// attack; held for `hold` seconds and then released with a time constant of 0.06 s, closed by a 50 ms fade a
    /// quarter of a second after the release began. A gentle vibrato (5 Hz, 0.3 % of the pitch) fades in from
    /// 0.15 s on, so short notes stay plain.
    private static func reed(_ f: Double, hold: Double) -> [Double] {
        let hold = max(0, hold)
        let length = hold + 0.25
        let rate = GardenScale.sampleRate
        let count = Int((length * rate).rounded())
        // The phase of the fundamental at every sample: the pitch with its vibrato, summed up.
        var phases = [Double](repeating: 0, count: count)
        var samples = [Double](repeating: 0, count: count)
        phases.withUnsafeMutableBufferPointer { phase in
            var running = 0.0
            var index = 0
            while index < count {
                let t = time(index)
                phase[index] = running
                running += 2 * .pi * f / rate * (1 + 0.003 * sin(2 * .pi * 5 * t) * raisedCosine((t - 0.15) / 0.2))
                index += 1
            }
        }
        samples.withUnsafeMutableBufferPointer { out in
            for (number, weight) in [(1.0, 1.0), (3.0, 0.30), (5.0, 0.12)] where number * f <= partialLimit {
                let level = weight / (1 + pow(number * f / 2_000, 2))
                var index = 0
                while index < count {
                    out[index] += level * sin(number * phases[index])
                    index += 1
                }
            }
            var index = 0
            while index < count {
                let t = time(index)
                let envelope = raisedCosine(t / 0.05) * (t < hold ? 1 : exp(-(t - hold) / 0.06))
                out[index] *= envelope * raisedCosine((length - t) / 0.05)
                index += 1
            }
        }
        return samples
    }

    /// Turns a note into its short variant: damped with a time constant of 0.07 s and cut after 0.30 s with a
    /// 0.05 s raised-cosine fade, so that the notes of a quick run do not pile up.
    private static func shorten(_ samples: inout [Double]) {
        let cut = Int(shortLength * GardenScale.sampleRate)
        let isCut = samples.count > cut
        if isCut { samples.removeSubrange(cut...) }
        samples.withUnsafeMutableBufferPointer { out in
            var index = 0
            while index < out.count {
                let t = time(index)
                out[index] *= exp(-t / shortDecay) * (isCut ? raisedCosine((shortLength - t) / shortFade) : 1)
                index += 1
            }
        }
    }

    /// Removes any offset, silences the first and the last sample and scales the note to unit peak.
    private static func finished(_ samples: [Double]) -> [Float] {
        let count = samples.count
        var result = [Float](repeating: 0, count: count)
        guard count > 2 else { return result }
        samples.withUnsafeBufferPointer { source in
            var sum = 0.0
            var index = 0
            while index < count {
                sum += source[index]
                index += 1
            }
            let mean = sum / Double(count)
            // The first and the last sample stay at zero; the loudest of the others becomes 1.
            var loudest = 0.0
            index = 1
            while index < count - 1 {
                loudest = max(loudest, abs(source[index] - mean))
                index += 1
            }
            guard loudest > 0 else { return }
            result.withUnsafeMutableBufferPointer { out in
                index = 1
                while index < count - 1 {
                    out[index] = Float((source[index] - mean) / loudest)
                    index += 1
                }
            }
        }
        return result
    }

    private static func time(_ index: Int) -> Double {
        Double(index) / GardenScale.sampleRate
    }

    /// 0 at or below 0, 1 at or above 1, a smooth half cosine in between.
    private static func raisedCosine(_ x: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        return 0.5 - 0.5 * cos(.pi * x)
    }

    // MARK: Measures

    /// The energy of the first `count` samples.
    private static func energy(_ samples: [Float], upTo count: Int) -> Double {
        var sum = 0.0
        samples.withUnsafeBufferPointer { source in
            let end = min(max(0, count), source.count)
            var index = 0
            while index < end {
                sum += Double(source[index]) * Double(source[index])
                index += 1
            }
        }
        return sum
    }

    /// One second-order section of a filter (transposed direct form II).
    private struct Biquad {
        let b0: Double, b1: Double, b2: Double, a1: Double, a2: Double
        var first = 0.0, second = 0.0

        /// A low-pass or high-pass section with the given corner and quality, by the bilinear transform.
        init(corner: Double, quality: Double, highPass: Bool) {
            let angle = 2 * Double.pi * corner / GardenScale.sampleRate
            let alpha = sin(angle) / (2 * quality)
            let scale = 1 / (1 + alpha)
            let edge = highPass ? 1 + cos(angle) : 1 - cos(angle)
            b0 = edge / 2 * scale
            b1 = (highPass ? -edge : edge) * scale
            b2 = edge / 2 * scale
            a1 = -2 * cos(angle) * scale
            a2 = (1 - alpha) * scale
        }

        mutating func process(_ input: Double) -> Double {
            let output = b0 * input + first
            first = b1 * input - a1 * output + second
            second = b2 * input - a2 * output
            return output
        }
    }

    /// The share of a signal's energy that passes an eighth-order Butterworth filter with its corner at `corner`.
    ///
    /// Four cascaded sections, because the shares are held to tight bounds beside strong partials: a count note
    /// may have a third of its energy at 3.5 to 4 kHz and must show less than a thousandth above 5 kHz. A
    /// fourth-order filter lets up to 0.6 % of such a note through its skirt, although nothing of the note lies
    /// above 4.6 kHz; this one stays within about two percentage points of an ideal filter.
    private static func filteredShare(_ samples: [Float], corner: Double, highPass: Bool) -> Double {
        let whole = energy(samples, upTo: samples.count)
        guard whole > 0 else { return 0 }
        // A corner outside the band of the signal passes everything or nothing.
        guard corner > 0 else { return highPass ? 1 : 0 }
        guard corner < GardenScale.sampleRate / 2 else { return highPass ? 0 : 1 }
        // The qualities of the four sections of an eighth-order Butterworth filter: 1 / (2 cos((2k + 1) pi / 16)).
        func section(_ number: Int) -> Biquad {
            Biquad(corner: corner, quality: 1 / (2 * cos(Double(2 * number + 1) * .pi / 16)), highPass: highPass)
        }
        var first = section(0), second = section(1), third = section(2), fourth = section(3)
        var passed = 0.0
        samples.withUnsafeBufferPointer { source in
            var index = 0
            while index < source.count {
                let value = fourth.process(third.process(second.process(first.process(Double(source[index])))))
                passed += value * value
                index += 1
            }
        }
        return min(1, passed / whole)
    }
}

/// How a quantity becomes sound: the one tempo, the note of each place in its ten and the level of every count note.
enum NumberTones {
    static let eighth = 7_500.0 / 22_050.0, sixteenth = 3_750.0 / 22_050.0
    static var tenTone = 5                                 // C4; the lever is 8 (G4)
    static let unitLevel: Float = 0.050, tenLevel: Float = 0.056, hundredLevel: Float = 0.045
    static let thousandLevel: Float = 0.040, bellLevel: Float = 0.035

    /// The place of a dot in its ten, 1 ... 10, from the dot's index (from 0).
    static func place(ofDot index: Int) -> Int { ((index % 10) + 10) % 10 + 1 }

    /// The place note of a dot, tone 10 ... 19: C5 D5 E5 G5 A5 for places 1 to 5, C6 D6 E6 G6 A6 for places 6 to 10.
    static func tone(ofDot index: Int) -> Int { 9 + place(ofDot: index) }
}

/// One sound that a tone plan can hold.
enum ToneSound: Hashable {
    case unit(tone: Int, second: Bool, short: Bool)        // a place note on voice 1 or voice 2
    /// `marker`: closes a ten whose units were sounded; otherwise the sound stands for ten units.
    case ten(marker: Bool)
    case hundred(marker: Bool), thousand(marker: Bool)     // marker: the sound of a carry into that place
    case bell(tone: Int)                                   // the bud only
}

/// One sound of a plan: its onset in seconds from the start of the plan (not from the start of its step), the sound
/// and its gain. Counting every onset from one zero keeps a plan's sound independent of how it is cut into steps.
struct ToneEvent: Equatable { var offset: Double; var sound: ToneSound; var gain: Float }

/// One step of a plan: what sounds, and which dots or items of a track light and swell with it. `offset` is the
/// step's start in seconds from the start of the plan.
struct CountStep: Equatable {
    var offset: Double
    var track: String
    var lit: Int              // dots or items of the track that are lit from this step on
    var pulse: Range<Int>     // the dots or items that swell with this step
    var ring: Int?            // the ten this step completes, counted from 0
    var events: [ToneEvent]
}

/// One counted frame on screen: the identifier its view lights by, and its colour segments.
struct CountTrack: Equatable {
    var id: String
    var segments: [Int]       // sizes of the colour segments in drawing order
    var startLit = 0          // dots that are already counted (counting on)
    var startsOnSecondVoice = false
}

/// The count notes, rendered once and then only read, so a bank may be used from any thread.
struct ToneBank {
    /// The place notes: voice 1 and then voice 2, each at its ten places, each place ringing and then short.
    private let units: [[Float]]
    private let ten: [Float]
    private let hundred: [Float]
    private let thousand: [Float]
    /// The bud's four bell notes by tone.
    private let bells: [Int: [Float]]

    /// G3 and C4: the hundred chord. C3, G3, C4 and E4: the thousand chord, rolled upwards.
    private static let hundredTones = [3, 5], thousandTones = [0, 3, 5, 7]
    /// The seconds between the notes of the rolled thousand chord.
    private static let roll = 0.045
    /// C6, E6, G6 and C7: the bud's arpeggio.
    fileprivate static let budTones = [15, 17, 18, 20]
    /// The place notes run from C5 to A6.
    private static let unitTones = 10...19

    /// Renders both count voices at the ten places (ringing and short), the ten, the hundred, the thousand and the four
    /// bud notes.
    static func render() -> ToneBank {
        var units: [[Float]] = []
        for voice in [ToneVoice.wood, .swell] {
            for tone in unitTones {
                for short in [false, true] {
                    units.append(scaled(ToneRecipes.note(voice, tone: tone, short: short), by: NumberTones.unitLevel))
                }
            }
        }
        var bells: [Int: [Float]] = [:]
        for tone in budTones {
            bells[tone] = scaled(ToneRecipes.note(.bell, tone: tone), by: NumberTones.bellLevel)
        }
        return ToneBank(
            units: units,
            ten: scaled(ToneRecipes.note(.log, tone: NumberTones.tenTone), by: NumberTones.tenLevel),
            hundred: chord(hundredTones, level: NumberTones.hundredLevel, roll: 0),
            thousand: chord(thousandTones, level: NumberTones.thousandLevel, roll: roll),
            bells: bells
        )
    }

    /// The samples of one sound at its level, before an event's gain. A marker sounds like the sound it marks; a
    /// sound the bank does not hold (a place note outside C5 to A6, a bell that is no bud note) has no samples.
    func samples(for sound: ToneSound) -> [Float] {
        switch sound {
        case .unit(let tone, let second, let short):
            guard Self.unitTones.contains(tone) else { return [] }
            return units[(((second ? 10 : 0) + tone - Self.unitTones.lowerBound) * 2) + (short ? 1 : 0)]
        case .ten: return ten
        case .hundred: return hundred
        case .thousand: return thousand
        case .bell(let tone): return bells[tone] ?? []
        }
    }

    /// The memory the bank holds, in bytes.
    var byteCount: Int {
        let frames = units.reduce(0) { $0 + $1.count } + ten.count + hundred.count + thousand.count
            + bells.values.reduce(0) { $0 + $1.count }
        return frames * MemoryLayout<Float>.size
    }

    /// A chord of long `log` notes, each at `level`, struck `roll` seconds apart from the lowest up.
    private static func chord(_ tones: [Int], level: Float, roll: Double) -> [Float] {
        let notes = tones.map { ToneRecipes.chordNote(tone: $0) }
        let starts = notes.indices.map { Int((Double($0) * roll * GardenScale.sampleRate).rounded()) }
        var mix = [Float](repeating: 0, count: zip(starts, notes).reduce(0) { max($0, $1.0 + $1.1.count) })
        mix.withUnsafeMutableBufferPointer { out in
            for (start, note) in zip(starts, notes) {
                note.withUnsafeBufferPointer { source in
                    var index = 0
                    while index < source.count {
                        out[start + index] += source[index] * level
                        index += 1
                    }
                }
            }
        }
        return mix
    }

    private static func scaled(_ samples: [Float], by level: Float) -> [Float] {
        var result = samples
        result.withUnsafeMutableBufferPointer { out in
            var index = 0
            while index < out.count {
                out[index] *= level
                index += 1
            }
        }
        return result
    }
}

/// The slider's gate: thins a fast series of step notes; pure, so that it can be checked.
struct ToneGate {
    /// What becomes of a step note: it rings, it sounds in its short variant, or it is thinned away.
    enum Verdict { case ring, short, thin }
    static let interval = 0.070                             // a step note closer than this to the last one is thinned
    static let quick = 0.25                                 // closer than this: the short variant

    /// When the last step note sounded; a thinned note does not count.
    private var lastNote: Double?

    mutating func verdict(at time: Double) -> Verdict {
        // A time before the last note means that the clock was set back: the gate starts afresh.
        guard let last = lastNote, time >= last else {
            lastNote = time
            return .ring
        }
        let gap = time - last
        if gap < Self.interval { return .thin }
        lastNote = time
        return gap < Self.quick ? .short : .ring
    }
}

/// What a quantity sounds and lights, step by step: a strum, a step note or a count-along, mixed into one buffer.
///
/// Every builder keeps the count honest: the units a plan sounds are the units the screen shows changing or
/// lighting (`soundedUnits == visualUnits`). A place note is one unit; a ten note, a hundred or a thousand chord
/// stands for its whole value unless it is a marker, which only closes a ten (or a carry) whose units were sounded.
struct TonePlan: Equatable {
    static var ceiling: Float = 0.0631                      // -24 dBFS: the peak of every mixed plan
    var steps: [CountStep]
    var tracks: [CountTrack]                                // the tracks a count-along counts; empty for strums and steps
    var visualUnits: Int                                    // units the screen shows changing or lighting
    var isStep: Bool                                        // a slider or stepper note: subject to ToneGate

    /// Unit notes + 10 per whole ten + 100 per hundred + 1000 per thousand; markers count nothing. Nor does the
    /// pickup note of counting on, which sounds the last dot that was already counted in a step that lights nothing.
    var soundedUnits: Int {
        var units = 0
        for step in steps {
            let isPickup = step.pulse.isEmpty
                && tracks.contains { $0.id == step.track && $0.startLit > 0 && $0.startLit == step.lit }
            for event in step.events {
                switch event.sound {
                case .unit: units += isPickup ? 0 : 1
                case .ten(let marker): units += marker ? 0 : 10
                case .hundred(let marker): units += marker ? 0 : 100
                case .thousand(let marker): units += marker ? 0 : 1_000
                case .bell: break
                }
            }
        }
        return units
    }

    /// At most 40: mixed on the main thread.
    var eventCount: Int { steps.reduce(0) { $0 + $1.events.count } }

    /// First onset to last onset, in seconds. An offset that is no number, which no builder makes, is left out,
    /// as in the mix.
    var span: Double {
        let onsets = steps.flatMap { $0.events.map(\.offset) }.filter(\.isFinite)
        guard let first = onsets.min(), let last = onsets.max() else { return 0 }
        return last - first
    }

    /// For a count-along: steps x one eighth. For every plan: the time from its start to the end of its last step,
    /// a step lasting one eighth.
    var duration: Double {
        guard let last = steps.map(\.offset).max() else { return 0 }
        return last + NumberTones.eighth
    }

    /// The same plan with short unit notes.
    var shortened: TonePlan {
        var plan = self
        for step in plan.steps.indices {
            for event in plan.steps[step].events.indices {
                if case .unit(let tone, let second, _) = plan.steps[step].events[event].sound {
                    plan.steps[step].events[event].sound = .unit(tone: tone, second: second, short: true)
                }
            }
        }
        return plan
    }

    /// 22,050 Hz mono, peak at most `ceiling`: every event's sound at its onset and gain; a mix that peaks above the
    /// ceiling is scaled down as a whole. A plan is at most 5.5 s of sound: what rings longer is faded out there
    /// (no builder places an onset that late). An event that cannot sound is left out: an onset or a gain that is
    /// no number, an onset at or after the limit, a sound the bank does not hold. An onset before the start of the
    /// plan sounds at the start.
    func mixed(with bank: ToneBank) -> [Float] {
        let rate = GardenScale.sampleRate
        let limit = Int(Self.longest * rate)
        var notes: [(start: Int, samples: [Float], gain: Float)] = []
        var length = 0
        for step in steps {
            for event in step.events where event.offset.isFinite && event.offset < Self.longest && event.gain.isFinite {
                let samples = bank.samples(for: event.sound)
                guard !samples.isEmpty else { continue }
                let start = Int((max(0, event.offset) * rate).rounded())
                notes.append((start, samples, event.gain))
                length = max(length, start + samples.count)
            }
        }
        let count = min(length, limit)
        var mix = [Float](repeating: 0, count: count)
        guard count > 0 else { return mix }
        let ceiling = max(0, Self.ceiling)
        mix.withUnsafeMutableBufferPointer { out in
            for note in notes {
                note.samples.withUnsafeBufferPointer { source in
                    let end = min(source.count, count - note.start)
                    var index = 0
                    while index < end {
                        out[note.start + index] += source[index] * note.gain
                        index += 1
                    }
                }
            }
            if length > limit {
                // Something still rings at the limit: a raised-cosine fade over the last 0.15 s closes the buffer.
                let fade = min(count, Int(Self.closingFade * rate))
                var index = 0
                while index < fade {
                    out[count - 1 - index] *= Float(0.5 - 0.5 * cos(.pi * Double(index) / Double(fade)))
                    index += 1
                }
            }
            var loudest: Float = 0
            var index = 0
            while index < count {
                loudest = max(loudest, abs(out[index]))
                index += 1
            }
            guard loudest > ceiling else { return }
            let scale = ceiling / loudest
            index = 0
            while index < count {
                // The clamp only takes back what rounding may add to the loudest sample.
                out[index] = min(ceiling, max(-ceiling, out[index] * scale))
                index += 1
            }
        }
        return mix
    }

    // MARK: Count-alongs

    /// The paced count of one or more frames: one step per eighth, so nothing on screen changes faster than that.
    ///
    /// The pace is chosen once, from the whole quantity of all tracks. Up to 10: one dot per step, its place note
    /// ringing, and the ten note as a step of its own after a tenth dot. 11 to 40: the dots of one drawn row
    /// (`columns` dots) that share a colour are one step and sound as a quick run; the ten note follows a quarter of
    /// a second into the step that completes a ten. Above 40: a whole ten of one colour is one step and one ten
    /// note; everything else goes by rows. Voices alternate with the colour segments, each track counts from its
    /// own place 1, and a track that counts on (`startLit`) begins with one pickup note on the last dot already
    /// counted. Should the plan still pass `Juice.countAlongCap`, colour segments are merged until it fits.
    static func countAlong(_ tracks: [CountTrack], columns: Int) -> TonePlan {
        counted(tracks, columns: columns, ownRows: false, after: [])
    }

    /// Silent: `tens` steps, one ten pulsing per eighth (the level chooser). Nothing is counted and nothing is
    /// dimmed: every dot is lit from the first step on.
    static func tensWave(track: String, tens: Int) -> TonePlan {
        let tens = max(0, tens)
        let steps = (0..<tens).map {
            CountStep(offset: Double($0) * NumberTones.eighth, track: track, lit: tens * 10,
                      pulse: ($0 * 10)..<($0 * 10 + 10), ring: nil, events: [])
        }
        let tracks = tens > 0 ? [CountTrack(id: track, segments: [tens * 10], startLit: tens * 10)] : []
        return TonePlan(steps: steps, tracks: tracks, visualUnits: 0, isStep: false)
    }

    // MARK: Strums and step notes

    /// The notes of `adding` units that continue from a total of `base` (counting on): a quick run that sounds the
    /// ten note at every crossing of ten. From 20 units on, whole tens inside the run sound as one ten note each.
    static func strum(base: Int, adding: Int, second: Bool = false) -> TonePlan {
        let sounds = ringingLast(run(from: max(0, base), count: adding, wholeTens: adding >= 20) { _ in second })
        return strummed([laidOut(sounds, spacing: strumSpacing(sounds.count))], units: max(0, adding))
    }

    /// Taking `removing` units away from a total that is `base` afterwards: the notes of adding them, backwards,
    /// short and softer.
    static func strum(base: Int, removing: Int, second: Bool = false) -> TonePlan {
        let sounds = Array(run(from: max(0, base), count: removing, wholeTens: removing >= 20) { _ in second }.reversed())
        return strummed([laidOut(sounds, spacing: strumSpacing(sounds.count), gain: fallingGain)], units: max(0, removing))
    }

    /// A slider or stepper note: `isStep`. Rising, the place note of the dot that arrived last, and the ten note
    /// when the amount reaches a multiple of ten; falling, the short and softer place note of the dot that left
    /// last. A jump of several units sounds only its last unit.
    static func step(from: Int, to: Int, second: Bool = false) -> TonePlan {
        let from = max(0, from), to = max(0, to)
        guard from != to else { return TonePlan(steps: [], tracks: [], visualUnits: 0, isStep: true) }
        let events: [ToneEvent]
        if to > from {
            var sounds: [ToneSound] = [.unit(tone: NumberTones.tone(ofDot: to - 1), second: second, short: false)]
            if to % 10 == 0 { sounds.append(.ten(marker: true)) }
            events = laidOut(sounds, spacing: strumSpacing(sounds.count))
        } else {
            events = [ToneEvent(offset: 0, sound: .unit(tone: NumberTones.tone(ofDot: to), second: second, short: true),
                                gain: fallingGain)]
        }
        return TonePlan(steps: [soundingStep(events)], tracks: [], visualUnits: 1, isStep: true)
    }

    /// Two bars joined: one run from place 1 to the sum, the target's units on voice 1 and the moved bar's on
    /// voice 2. A sum of ten ends on the ten note.
    static func barsJoined(target: Int, moved: Int) -> TonePlan {
        let target = max(0, target), moved = max(0, moved)
        let sounds = ringingLast(run(from: 0, count: target + moved, wholeTens: false) { $0 >= target })
        return strummed([laidOut(sounds, spacing: strumSpacing(sounds.count))], units: target + moved)
    }

    /// A bar cut in two: the lower part from its place 1 on voice 1, a breath of one sixteenth, then the upper part
    /// from its own place 1 on voice 2.
    static func barCut(bottom: Int, top: Int) -> TonePlan {
        let lower = run(from: 0, count: bottom, wholeTens: false) { _ in false }
        let upper = ringingLast(run(from: 0, count: top, wholeTens: false) { _ in true })
        guard !lower.isEmpty, !upper.isEmpty else {
            let sounds = ringingLast(lower) + upper
            return strummed([laidOut(sounds, spacing: strumSpacing(sounds.count))], units: max(0, bottom) + max(0, top))
        }
        // The breath is part of the strum: the notes share what it leaves of the strum's span.
        let spacing = strumSpacing(lower.count + upper.count - 1, within: strumSpan - NumberTones.sixteenth)
        let first = laidOut(lower, spacing: spacing)
        let second = laidOut(upper, from: Double(lower.count - 1) * spacing + NumberTones.sixteenth, spacing: spacing)
        return strummed([first, second], units: bottom + top)
    }

    /// The count of built bars ("bar.zone") or of the two parts of a cut ("bar.shelf"): one step per bar, an eighth
    /// apart. A bar of ten is a ready-made ten and sounds the ten note alone; a shorter bar sounds its units from
    /// place 1 as a quick run, the first such bar on voice 1, the next on voice 2 and so on. The items of the track
    /// are the bars.
    static func bars(_ values: [Int], track: String) -> TonePlan {
        let values = values.filter { $0 > 0 }
        var steps: [CountStep] = []
        var runs = 0
        for (index, value) in values.enumerated() {
            let offset = Double(index) * NumberTones.eighth
            var sounds = [ToneSound](repeating: .ten(marker: false), count: value / 10)
            if value % 10 > 0 {
                let second = runs % 2 == 1
                sounds += ringingLast(run(from: 0, count: value % 10, wholeTens: false) { _ in second })
                runs += 1
            }
            steps.append(CountStep(offset: offset, track: track, lit: index + 1, pulse: index..<(index + 1), ring: nil,
                                   events: laidOut(sounds, from: offset, spacing: runSpacing(sounds.count))))
        }
        let tracks = values.isEmpty ? [] : [CountTrack(id: track, segments: [Int](repeating: 1, count: values.count))]
        return TonePlan(steps: steps, tracks: tracks, visualUnits: values.reduce(0, +), isStep: false)
    }

    // MARK: Place value

    /// A block added to the place `power` (0 ... 3), which then holds `countAfter` blocks before anything is
    /// carried: a unit sounds the place note of the new ones count, a rod the ten note, a tile the hundred chord
    /// and a cube the thousand chord. Each of the `carries` that follow adds the sound of the next place a tenth
    /// of a second later, so the plan does not depend on how the carry is shown.
    static func blockAdded(power: Int, countAfter: Int, carries: Int) -> TonePlan {
        guard let sound = blockSound(power: power, dot: countAfter - 1, short: false, marker: false) else { return silent }
        var events = [ToneEvent(offset: 0, sound: sound, gain: 1)]
        for carry in 0..<max(0, carries) {
            guard let next = blockSound(power: power + carry + 1, dot: 0, short: false, marker: true) else { break }
            events.append(ToneEvent(offset: Double(carry + 1) * carryDelay, sound: next, gain: 1))
        }
        return strummed([events], units: blockValue(power))
    }

    /// A block taken away from the place `power`, which held `countBefore` blocks: the block's own sound, softer,
    /// and for a unit the short place note of the dot that left.
    static func blockRemoved(power: Int, countBefore: Int) -> TonePlan {
        guard let sound = blockSound(power: power, dot: countBefore - 1, short: true, marker: false) else { return silent }
        return strummed([[ToneEvent(offset: 0, sound: sound, gain: fallingGain)]], units: blockValue(power))
    }

    /// A block of the place `power` (1 ... 3) broken into ten of the place below: the big block's sound, soft, as a
    /// marker, then ten sounds of the smaller place falling, 0.03 s apart.
    static func borrow(from power: Int) -> TonePlan {
        guard power >= 1, let big = blockSound(power: power, dot: 0, short: false, marker: true) else { return silent }
        var events = [ToneEvent(offset: 0, sound: big, gain: borrowedGain)]
        for index in 0..<10 {
            guard let small = blockSound(power: power - 1, dot: 9 - index, short: true, marker: false) else { break }
            events.append(ToneEvent(offset: Double(index + 1) * borrowSpacing, sound: small, gain: fallingGain))
        }
        return strummed([events], units: blockValue(power))
    }

    /// The count of a number's blocks from the highest place down: thousand chords, hundred chords, ten notes, then
    /// the ones as place notes. Tracks "place.column.<unit>", where <unit> is the place's power of ten, 0 ... 3, as
    /// in the columns' identifiers; the items of a track are that column's blocks. One block per step up to 12
    /// blocks, two per step up to 24, three beyond; more only for a pile that holds more than a number's digits.
    static func blocks(ones: Int, tens: Int, hundreds: Int, thousands: Int) -> TonePlan {
        let places = [(3, thousands), (2, hundreds), (1, tens), (0, ones)]
        return placeCount(places.map { (track: "place.column.\($0.0)", power: $0.0, count: $0.1) }, sharesTrack: false)
    }

    // MARK: The balance

    /// A card laid on both sides: its run on voice 1 and the same run on voice 2 one sixteenth later.
    static func card(_ value: Int) -> TonePlan {
        let sounds = ringingLast(run(from: 0, count: value, wholeTens: value >= 20) { _ in false })
        let spacing = strumSpacing(sounds.count, within: strumSpan - NumberTones.sixteenth)
        let echo = sounds.map { sound -> ToneSound in
            if case .unit(let tone, _, let short) = sound { return .unit(tone: tone, second: true, short: short) }
            return sound
        }
        return strummed([laidOut(sounds, spacing: spacing), laidOut(echo, from: NumberTones.sixteenth, spacing: spacing)],
                        units: 2 * max(0, value))
    }

    /// A minus card that meets its amount: the amount up, the same notes down, then a rest. Zero is a silence: no
    /// note rings on and no ten note sounds.
    static func cancel(_ value: Int) -> TonePlan {
        let up = (0..<max(0, value)).map { ToneSound.unit(tone: NumberTones.tone(ofDot: $0), second: false, short: true) }
        guard !up.isEmpty else { return silent }
        let spacing = strumSpacing(2 * up.count)
        let turn = Double(up.count) * spacing
        var plan = strummed([laidOut(up, spacing: spacing),
                             laidOut(Array(up.reversed()), from: turn, spacing: spacing, gain: fallingGain)],
                            units: 2 * up.count)
        plan.steps.append(soundingStep([], at: 2 * turn))
        return plan
    }

    /// Both sides split into `count` equal parts: the run of one part, once per part, voices alternating.
    static func equalParts(part: Int, count: Int) -> TonePlan {
        let parts = (0..<max(0, count)).map { index in
            run(from: 0, count: part, wholeTens: part >= 20) { _ in index % 2 == 1 }
        }
        let sounds = ringingLast(parts.flatMap { $0 })
        let spacing = strumSpacing(sounds.count)
        var phrases: [[ToneEvent]] = []
        var placed = 0
        for phrase in parts where !phrase.isEmpty {
            phrases.append(laidOut(Array(sounds[placed..<(placed + phrase.count)]), from: Double(placed) * spacing, spacing: spacing))
            placed += phrase.count
        }
        return strummed(phrases, units: max(0, part) * max(0, count))
    }

    /// The arpeggio, then track "balance.right": the bud's four bell notes (always four, so never a count), then
    /// the revealed number counted on the cards of the right side, each card a colour segment with rows of its own.
    static func budOpened(cards: [Int]) -> TonePlan {
        let arpeggio = ToneBank.budTones.enumerated().map {
            ToneEvent(offset: Double($0.offset) * arpeggioSpacing, sound: .bell(tone: $0.element), gain: 1)
        }
        let opening = CountStep(offset: 0, track: "balance.right", lit: 0, pulse: 0..<0, ring: nil, events: arpeggio)
        return counted([CountTrack(id: "balance.right", segments: cards)], columns: 5, ownRows: true, after: [opening])
    }

    // MARK: The home garden

    /// Track "home.garden": the plants of the home garden, largest first: a hundred chord per tree, a ten note per
    /// bush, then the flowers' place notes. The items of the track are the plants in that order. One plant per
    /// step up to 12 plants, two per step up to 24, three beyond.
    static func total(hundreds: Int, tens: Int, ones: Int) -> TonePlan {
        let places = [(2, hundreds), (1, tens), (0, ones)]
        return placeCount(places.map { (track: "home.garden", power: $0.0, count: $0.1) }, sharesTrack: true)
    }

    // MARK: Building blocks

    /// A strum's notes are at most this far apart, and its first and last onsets at most `strumSpan` apart.
    private static let strumSpacing = 0.068, strumSpan = 0.30
    /// Inside one step of a count-along the notes of a run are at most this far apart and fill at most `runSpan`,
    /// which is also where the ten note of a completed ten sounds.
    private static let runSpacing = 0.06, runSpan = 0.25
    /// The seconds from a block's sound to the sound of each carry, between the ten sounds of a broken block and
    /// between the notes of the bud's arpeggio.
    private static let carryDelay = 0.10, borrowSpacing = 0.03, arpeggioSpacing = 0.09
    /// The gain of a note that is taken away, and of the big block that is broken.
    private static let fallingGain: Float = 0.7, borrowedGain: Float = 0.6
    /// The longest mixed plan in seconds, and the fade that closes a plan that would ring longer.
    private static let longest = 5.5, closingFade = 0.15

    /// A plan that sounds nothing and shows nothing.
    private static var silent: TonePlan { TonePlan(steps: [], tracks: [], visualUnits: 0, isStep: false) }

    /// The sounds of `count` units that follow the first `base` units of a quantity, in rising order: the place
    /// note of every dot, short, and the ten note as a marker after every tenth place. With `wholeTens`, a ten that
    /// lies wholly inside the run is one ten note instead. `second` picks the voice of a dot by its index.
    private static func run(from base: Int, count: Int, wholeTens: Bool, second: (Int) -> Bool) -> [ToneSound] {
        var sounds: [ToneSound] = []
        let end = base + max(0, count)
        var dot = base
        while dot < end {
            if wholeTens, dot % 10 == 0, dot + 10 <= end {
                sounds.append(.ten(marker: false))
                dot += 10
                continue
            }
            sounds.append(.unit(tone: NumberTones.tone(ofDot: dot), second: second(dot), short: true))
            if dot % 10 == 9 { sounds.append(.ten(marker: true)) }
            dot += 1
        }
        return sounds
    }

    /// The same sounds with the last place note ringing: inside a run only the last note is left to ring.
    private static func ringingLast(_ sounds: [ToneSound]) -> [ToneSound] {
        var sounds = sounds
        if let last = sounds.lastIndex(where: { if case .unit = $0 { return true } else { return false } }),
           case .unit(let tone, let second, _) = sounds[last] {
            sounds[last] = .unit(tone: tone, second: second, short: false)
        }
        return sounds
    }

    /// The spacing that lays `count` onsets out evenly: `strumSpacing`, or less when they would not fit `span`.
    private static func strumSpacing(_ count: Int, within span: Double = strumSpan) -> Double {
        count > 1 ? min(strumSpacing, max(0, span) / Double(count - 1)) : 0
    }

    /// The spacing of `count` onsets inside one step of a count-along.
    private static func runSpacing(_ count: Int) -> Double {
        count > 1 ? min(runSpacing, runSpan / Double(count)) : 0
    }

    private static func laidOut(_ sounds: [ToneSound], from start: Double = 0, spacing: Double, gain: Float = 1) -> [ToneEvent] {
        sounds.enumerated().map { ToneEvent(offset: start + Double($0.offset) * spacing, sound: $0.element, gain: gain) }
    }

    /// A step that lights nothing: the phrase of a strum, or a rest.
    private static func soundingStep(_ events: [ToneEvent], at offset: Double = 0) -> CountStep {
        CountStep(offset: events.first?.offset ?? offset, track: "", lit: 0, pulse: 0..<0, ring: nil, events: events)
    }

    /// A plan without tracks, one step per phrase: a strum, an echo, the parts of a cut.
    private static func strummed(_ phrases: [[ToneEvent]], units: Int) -> TonePlan {
        TonePlan(steps: phrases.filter { !$0.isEmpty }.map { soundingStep($0) }, tracks: [], visualUnits: units, isStep: false)
    }

    /// The value of one block of a place: 1, 10, 100 or 1000; 0 for a place that does not exist.
    private static func blockValue(_ power: Int) -> Int {
        (0...3).contains(power) ? [1, 10, 100, 1_000][power] : 0
    }

    /// The sound of one block of a place: for a unit the place note of `dot`, else the ten note or a chord.
    private static func blockSound(power: Int, dot: Int, short: Bool, marker: Bool) -> ToneSound? {
        switch power {
        case 0: return .unit(tone: NumberTones.tone(ofDot: max(0, dot)), second: false, short: short)
        case 1: return .ten(marker: marker)
        case 2: return .hundred(marker: marker)
        case 3: return .thousand(marker: marker)
        default: return nil
        }
    }

    /// Counts blocks or plants place by place, highest first, `per` items to a step: one up to 12 items, two up to
    /// 24, three beyond. With `sharesTrack` all places lie on one track and the item numbers run on from place to
    /// place; otherwise each place has its own track.
    ///
    /// The digits of a number never need more than three to a step. A pile can hold more than its digits (a block
    /// broken into ten that have not been taken away yet); it then gets as many items to a step as keep the count
    /// inside `Juice.countAlongCap`.
    private static func placeCount(_ places: [(track: String, power: Int, count: Int)], sharesTrack: Bool) -> TonePlan {
        let places = places.filter { $0.count > 0 }
        let items = places.reduce(0) { $0 + $1.count }
        var per = items <= 12 ? 1 : (items <= 24 ? 2 : 3)
        let mostSteps = Int(Juice.countAlongCap / NumberTones.eighth)
        while per < items, places.reduce(0, { $0 + ($1.count + per - 1) / per }) > mostSteps {
            per += 1
        }
        var steps: [CountStep] = []
        var before = 0
        for place in places {
            var done = 0
            while done < place.count {
                let size = min(per, place.count - done)
                let offset = Double(steps.count) * NumberTones.eighth
                let sounds = (done..<(done + size)).compactMap {
                    blockSound(power: place.power, dot: $0, short: $0 < done + size - 1, marker: false)
                }
                var events = laidOut(sounds, from: offset, spacing: runSpacing(size))
                if place.power == 0, (done..<(done + size)).contains(where: { $0 % 10 == 9 }) {
                    events.append(ToneEvent(offset: offset + runSpan, sound: .ten(marker: true), gain: 1))
                }
                let first = (sharesTrack ? before : 0) + done
                steps.append(CountStep(offset: offset, track: place.track, lit: first + size, pulse: first..<(first + size),
                                       ring: nil, events: events))
                done += size
            }
            before += place.count
        }
        let tracks: [CountTrack]
        if sharesTrack {
            tracks = places.first.map { [CountTrack(id: $0.track, segments: places.map(\.count))] } ?? []
        } else {
            tracks = places.map { CountTrack(id: $0.track, segments: [$0.count]) }
        }
        let units = places.reduce(0) { $0 + $1.count * blockValue($1.power) }
        return TonePlan(steps: steps, tracks: tracks, visualUnits: units, isStep: false)
    }

    /// A count-along of `tracks` that follows the steps of `lead`. With `ownRows` every colour segment is a frame
    /// of its own, whose rows start at its first dot (the cards of the balance).
    private static func counted(_ tracks: [CountTrack], columns: Int, ownRows: Bool, after lead: [CountStep]) -> TonePlan {
        // A segment cannot hold fewer than no dots.
        var working = tracks
        for index in working.indices {
            working[index].segments = working[index].segments.map { max(0, $0) }
        }
        var steps: [CountStep] = []
        while true {
            let pace = working.reduce(0) { $0 + $1.segments.reduce(0, +) }
            steps = lead
            for track in working {
                steps += countedSteps(track, columns: max(1, columns), pace: pace, ownRows: ownRows, after: steps.count)
            }
            guard Double(steps.count) * NumberTones.eighth > Juice.countAlongCap else { break }
            // Too long: the track with the most colours loses its last boundary, and the count is laid out again.
            var widest = 0
            for index in working.indices where working[index].segments.count > working[widest].segments.count {
                widest = index
            }
            guard working.indices.contains(widest), working[widest].segments.count >= 2 else { break }
            let last = working[widest].segments.removeLast()
            working[widest].segments[working[widest].segments.count - 1] += last
        }
        let units = working.reduce(0) { sum, track in
            let total = track.segments.reduce(0, +)
            return sum + total - min(max(0, track.startLit), total)
        }
        return TonePlan(steps: steps, tracks: tracks, visualUnits: units, isStep: false)
    }

    /// The steps that count one track, the first of them `after` eighths into the plan.
    private static func countedSteps(_ track: CountTrack, columns: Int, pace: Int, ownRows: Bool, after: Int) -> [CountStep] {
        var segmentOfDot: [Int] = []
        var segmentStart: [Int] = []
        for (segment, size) in track.segments.enumerated() {
            segmentStart.append(segmentOfDot.count)
            segmentOfDot += [Int](repeating: segment, count: max(0, size))
        }
        let total = segmentOfDot.count
        let startLit = min(max(0, track.startLit), total)
        guard startLit < total else { return [] }

        func note(_ dot: Int, short: Bool) -> ToneSound {
            let second = (segmentOfDot[dot] + (track.startsOnSecondVoice ? 1 : 0)) % 2 == 1
            return .unit(tone: NumberTones.tone(ofDot: dot), second: second, short: short)
        }
        /// The last dot of the drawn row that holds `dot`.
        func rowEnd(_ dot: Int) -> Int {
            let origin = ownRows ? segmentStart[segmentOfDot[dot]] : 0
            return origin + ((dot - origin) / columns + 1) * columns - 1
        }
        var steps: [CountStep] = []
        func add(lit: Int, pulse: Range<Int>, ring: Int?, _ sounds: [ToneSound], tenMarker: Bool = false) {
            let offset = Double(after + steps.count) * NumberTones.eighth
            var events = laidOut(sounds, from: offset, spacing: runSpacing(sounds.count))
            if tenMarker { events.append(ToneEvent(offset: offset + runSpan, sound: .ten(marker: true), gain: 1)) }
            steps.append(CountStep(offset: offset, track: track.id, lit: lit, pulse: pulse, ring: ring, events: events))
        }

        if startLit > 0 {
            // Counting on: one pickup note on the last dot that is already counted. It lights nothing new.
            add(lit: startLit, pulse: startLit..<startLit, ring: nil, [note(startLit - 1, short: false)])
        }
        var dot = startLit
        while dot < total {
            if pace <= 10 {
                add(lit: dot + 1, pulse: dot..<(dot + 1), ring: nil, [note(dot, short: false)])
                if dot % 10 == 9 {
                    add(lit: dot + 1, pulse: (dot + 1)..<(dot + 1), ring: dot / 10, [.ten(marker: true)])
                }
                dot += 1
            } else if pace > 40, dot % 10 == 0, dot + 10 <= total, segmentOfDot[dot] == segmentOfDot[dot + 9] {
                add(lit: dot + 10, pulse: dot..<(dot + 10), ring: dot / 10, [.ten(marker: false)])
                dot += 10
            } else {
                // The dots of this row that share the colour, up to the end of their ten.
                var end = dot
                while end + 1 < total, end + 1 <= rowEnd(dot), (end + 1) % 10 != 0, segmentOfDot[end + 1] == segmentOfDot[dot] {
                    end += 1
                }
                let completesTen = end % 10 == 9
                add(lit: end + 1, pulse: dot..<(end + 1), ring: completesTen ? end / 10 : nil,
                    (dot...end).map { note($0, short: $0 < end) }, tenMarker: completesTen)
                dot = end + 1
            }
        }
        return steps
    }
}
