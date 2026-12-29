import Foundation

// The garden's music as data and pure rules (version 14): the songs and their note data, the
// renderer of the looping stems, the mix of every place, the guides' phrases, and the rules for
// stepping back under speech and for when the bed may play. Foundation only, so the checks cover it.
//
// The music is one piece in five variations. Four stems are shared (a pad, a heartbeat, a sparse
// counter-line and an airy layer) and a fifth, the lead, belongs to the place: the garden's own
// song at home, and on Talløyene the song of the guide who lives on the island. Everything is in
// the key of the count notes (C D E G A) and in their tempo, so that a counted number sounds like
// a part of the music and never like something beside it. Nothing here is recorded and nothing
// quotes a song: every line was written for this garden, note by note, and is synthesised with
// the voices of `ToneRecipes`. The engine in `GardenMusic.swift` only plays what this file makes.

/// The five variations of the garden's one piece of music: the home song and the song of each guide.
enum GardenSong: String, CaseIterable {
    case home, snail, butterfly, bee, hedgehog

    /// The song of an island: bars snail, twenty butterfly, forty bee, hundred and thousand hedgehog, balance butterfly.
    /// An island that is not on this list gets the garden's own song, so that no guide's tune is ever played
    /// for a place where that guide does not live.
    static func forIsland(id: String) -> GardenSong {
        switch id {
        case "bars": return .snail
        case "twenty", "balance": return .butterfly
        case "forty": return .bee
        case "hundred", "thousand": return .hedgehog
        default: return .home
        }
    }

    /// The voice of the song's lead: kalimba, mallet, bell, reed, pluck.
    var voice: ToneVoice {
        switch self {
        case .home: return .kalimba
        case .snail: return .mallet
        case .butterfly: return .bell
        case .bee: return .reed
        case .hedgehog: return .pluck
        }
    }
}

/// The five looping layers of the bed; the raw value is a layer's index in a mix.
enum StemRole: Int, CaseIterable {
    case ground, pulse, lead, answer, air

    /// The length of the stem in bars: 12, 12, 16, 20, 12. The lengths differ on purpose: the whole only repeats
    /// after 240 bars, about eleven minutes, and every length is a multiple of the four bars of the harmony.
    var bars: Int {
        switch self {
        case .ground, .pulse, .air: return 12
        case .lead: return 16
        case .answer: return 20
        }
    }

    /// The length of the stem in frames at 22,050 Hz: bars x 60,000.
    var frames: Int { bars * 60_000 }
}

/// The one tempo as frame counts at 22,050 Hz. 88.2 beats a minute were chosen so that a sixteenth is exactly
/// 3,750 frames: every note of the bed starts on a whole frame and the stems can never drift apart.
private enum Tempo {
    static let sixteenth = 3_750
    static let bar = 16 * sixteenth

    /// The whole number of frames nearest to a time in seconds.
    static func frames(_ seconds: Double) -> Int { Int((seconds * GardenScale.sampleRate).rounded()) }
}

/// One written note: the bar and the sixteenth it starts on (both counted from 0), its scale tone and its length
/// in sixteenths.
struct ScoreNote: Equatable { var bar: Int; var sixteenth: Int; var tone: Int; var length: Int }

private extension ScoreNote {
    /// The sixteenth of its line on which the note starts.
    var start: Int { bar * 16 + sixteenth }
}

/// One tone of a chord of the pad: its scale tone and the amplitude of its sine, the chord's strongest being 1.
private struct PadTone: Hashable { let tone: Int; let amplitude: Double }

/// The note data of the songs: every line as it is written, and how loud each kind of note is.
///
/// A line is written bar by bar. A note is `tone.length`: the tone by its name (C, D, E, G or A and the octave)
/// and the length in sixteenths; `-` is a rest, `|` a bar line, and every bar adds up to 16. The harmony is a
/// cycle of four bars on C, A, C and G that all stems share.
///
/// The checks hold every line to the composer's rules: each voice stays in its range, a phrase comes to rest on a
/// tone of the chord, no figure can be taken for a count (three equal steps upwards, or C5 followed by D5), and
/// nothing in the bed strikes the low C that means ten. A phrase that is replaced here is therefore checked the
/// next time the checks run.
///
/// Five notes are few, and a short phrase on them easily runs into a tune that everybody knows. The checks
/// therefore also hold out the figures that these lines ran into. Four were found in the drafts: a playground
/// chant, a broadcaster's chime of three notes, a clock chime of four, and the first line of a spring song that
/// every nursery sings. Eight more were found when the finished score was compared with several hundred known
/// tunes and signals; they are named where the home song, the butterfly's half close and close and the
/// hedgehog's half close are written.
/// They catch only what somebody has noticed: whoever replaces a phrase compares it with the tunes they know.
enum Songbook {
    // MARK: The lines as they are written

    /// The home song, sixteen bars for the kalimba: it opens with a rising fifth and steps home, and it ends
    /// with the same fifth falling.
    ///
    /// Four of its bars were rewritten because they ran into tunes that many people know, and must not go back.
    /// Bar 7 climbs mi, sol, do and must not then fall la, sol: children's songs of several countries open
    /// or go on with those five notes, and with the do before them it was the head of the spring song again.
    /// Bar 11 must not go do, re, do, la, sol down to the mi of bar 12: that is the first line of a song about
    /// a loved one over the ocean. Bar 15 must not go sol, mi, re between the mi before it and a mi after it:
    /// an anthem has those five notes in these lengths, and with the counter-line's do after the re they
    /// began like a morning piece that everybody knows. And the last bar must not go mi, do after the long
    /// re: with the do and the sol that open the song again, that spelled the five tones of a film about
    /// visitors from space.
    private static let homeLead = """
        C5.4 G5.4 E5.4 D5.4 | E5.6 D5.2 C5.4 -.4 | C5.4 E5.4 A5.4 G5.4 | G5.8 -.8 |
        C5.4 G5.4 E5.4 D5.4 | E5.6 D5.2 C5.4 -.4 | E5.4 G5.4 C6.4 G5.4 | G5.4 E5.4 C5.4 -.4 |
        C6.6 A5.2 G5.4 -.4 | G5.6 E5.2 D5.4 -.4 | C6.4 D6.4 C6.2 G5.2 G5.4 | E5.8 -.8 |
        C5.4 G5.4 E5.4 D5.4 | E5.6 D5.2 C5.4 E5.4 | A5.4 E5.4 D5.8 | G5.4 C5.8 -.4
        """

    /// The counter-line, twenty bars for the kalimba, shared by all five variations: at most two notes a bar and
    /// four whole bars of rest.
    private static let answerLine = """
        -.8 C5.4 E5.4 | -.12 A4.4 | -.8 E5.4 G5.4 | -.4 E5.4 D5.8 |
        -.16 | -.8 G4.4 C5.4 | -.16 | -.4 E5.4 C5.8 |
        E5.8 -.8 | -.8 D5.8 | E5.4 G5.4 -.8 | -.8 E5.8 |
        -.16 | -.16 | -.8 A4.4 C5.4 | E5.8 -.8 |
        -.8 C5.4 E5.4 | G5.8 -.8 | -.12 D5.4 | -.4 C5.8 -.4
        """

    /// The heartbeat, twelve bars for the mallet: the bar's note on beat 1 and a lower one on beat 3, with a pickup
    /// into every fourth bar's end. The third cycle keeps beat 1 only. It never plays C4: a low wooden C means ten.
    private static let pulseLine = """
        G4.8 E4.8 | A4.8 E4.8 | G4.8 E4.8 | G4.8 D4.6 D4.2 |
        G4.8 E4.8 | A4.8 E4.8 | G4.8 E4.8 | G4.8 D4.6 D4.2 |
        G4.16 | A4.16 | G4.16 | G4.14 D4.2
        """

    /// What each guide plays: a motif of two bars, which is also the guide's tune, a half close and a close.
    private static func written(_ song: GardenSong) -> (motif: String, halfClose: String, close: String)? {
        switch song {
        case .home:
            return nil
        case .snail:
            // Slow notes that rock: up a fifth and back a step, with a low pickup.
            return ("A4.4 E5.4 D5.6 G4.2 | G4.4 D5.4 C5.6 E5.2",
                    "C5.4 E5.4 G5.8 | E5.12 -.4",
                    "E5.4 C5.4 A4.4 C5.4 | G4.4 D5.4 C5.8")
        case .butterfly:
            // A flutter between two notes a fourth apart that lands. The second bar goes from E6 down a fifth
            // to A5 before it lands on D6. With C6 in that place it rang the four notes of a well-known clock
            // chime in their order (mi, do, re and the low sol), and on a bell.
            // The half close lets the flutter settle on its upper note, do, before the high sol answers. It
            // must not end the flutter on the mi above: sol, do, sol, do, mi in this rhythm is the thinking
            // tune of a television quiz, and with the sol after it the second bar of a serenade that
            // everybody knows.
            // The close says the tune's second bar once more, in short notes (mi, la, re, re, sol), and
            // comes home la, do. It must not fall mi, re, do, la, sol before the la, do: those seven notes
            // are the signature tune of a television series for small children with one note moved a step,
            // on that tune's own beats, and note for note the cadence of a Korean folk song.
            return ("G5.2 C6.2 G5.2 C6.2 D6.4 A5.2 -.2 | E6.2 A5.2 D6.4 D6.4 G5.2 -.2",
                    "G5.2 C6.2 G5.2 C6.2 C6.4 -.4 | G6.8 -.8",
                    "E6.2 A5.2 D6.2 D6.2 G5.4 -.4 | A5.4 C6.12")
        case .bee:
            // Low note, high note, low note: left and right.
            return ("G4.2 E5.2 G4.2 E5.2 A4.2 E5.2 G4.4 | A4.2 D5.2 A4.2 D5.2 C5.4 G4.2 -.2",
                    "G4.2 E5.2 A4.2 E5.2 C5.2 E5.2 D5.4 | E5.8 -.8",
                    "G4.2 E5.2 A4.2 D5.2 G4.2 C5.2 A4.4 | G4.4 C5.8 -.4")
        case .hedgehog:
            // Repeated short notes that patter and then rest. The first bar stays on the chord of C and the
            // second on that of A, each pattering round one note and coming to rest. It must not climb sol, do
            // and then turn la, do, la, sol: that is the first line of a spring song every nursery sings.
            // The half close begins as the tune does, leaps to the high do, strikes it twice and comes to
            // rest on sol. It must not come down from that do by way of la: sol, mi, do, la, sol with the
            // last note held are five notes in a row from the first line of a Christmas song about a reindeer
            // that every child knows, in nearly that song's rhythm.
            return ("E5.1 E5.1 G5.2 E5.4 C5.2 C5.2 E5.4 | A5.1 A5.1 C6.2 A5.4 A5.2 E5.2 C5.4",
                    "E5.1 E5.1 G5.2 E5.4 C6.2 C6.2 G5.4 | G5.8 -.8",
                    "C6.1 C6.1 A5.2 G5.4 E5.2 D5.2 E5.4 | G5.4 C5.8 -.4")
        }
    }

    /// The ground's twelve chords, one per bar on C, A, C and G, each from the bottom. Bar 7 opens its top note to
    /// G5, and bar 9 adds a low C: a sine of the pad, not the wooden note that means ten.
    private static let groundChords: [[String]] = [
        ["G4", "C5", "E5"], ["A4", "C5", "E5"], ["G4", "C5", "E5"], ["G4", "D5", "E5"],
        ["G4", "C5", "E5"], ["A4", "C5", "E5"], ["G4", "C5", "G5"], ["G4", "D5", "E5"],
        ["G4", "C5", "E5", "C4"], ["A4", "C5", "E5"], ["G4", "C5", "E5"], ["G4", "D5", "E5"],
    ]

    /// The scale tones of the air stem's bell notes, in turn: G6, E6, C6, D6, G6, C6. None lies above G6.
    static let airBells: [Int] = ["G6", "E6", "C6", "D6", "G6", "C6"].map(GardenScale.tone(named:))

    /// The final chord of every tune, rolled upwards on the bell: C5, E5, G5, C6.
    static let finalChord: [Int] = ["C5", "E5", "G5", "C6"].map(GardenScale.tone(named:))
    /// The voice of the final chord. Celebrations are bells; wood counts.
    static let finalChordVoice = ToneVoice.bell
    /// The peak of each note of the final chord. The four ring together, so each is far below a tune's note.
    static let finalChordPeak: Float = 0.012
    /// The time between two notes of the rolled chord, in seconds.
    static let finalChordRoll = 0.045

    // MARK: The lines as notes

    /// The sixteen bars of a song's lead. A guide's lead is built from its three phrases: motif, half close,
    /// motif, close, the motif one scale step higher, half close, motif, close.
    static func lead(_ song: GardenSong) -> [ScoreNote] { leads[song] ?? [] }

    /// The twenty bars of the counter-line that all five variations share.
    static let answer: [ScoreNote] = read(answerLine).notes

    /// A guide's two-bar motif, which is also its tune. The home song has none: no guide lives there.
    static func motif(_ song: GardenSong) -> [ScoreNote] { phrases[song]?.motif ?? [] }

    /// A guide's half close, or its close when `close` is true.
    static func cadence(_ song: GardenSong, close: Bool) -> [ScoreNote] {
        guard let phrase = phrases[song] else { return [] }
        return close ? phrase.close : phrase.halfClose
    }

    /// Every pitched note of a stem as it is written: the lead's or the counter-line's notes, the heartbeat, the
    /// tones of the ground's chords (all of a bar's tones start on its first sixteenth) and the air's bells.
    /// `lead` matters for `.lead` only. The renderer plays exactly these notes, and the checks read them.
    static func notes(of role: StemRole, lead song: GardenSong) -> [ScoreNote] {
        switch role {
        case .ground:
            return groundTones.enumerated().flatMap { bar, chord in
                chord.map { ScoreNote(bar: bar, sixteenth: 0, tone: $0.tone, length: 16) }
            }
        case .pulse: return pulse
        case .lead: return lead(song)
        case .answer: return answer
        case .air:
            // One bell in every second bar, an eighth after beat 3, ringing to the bar's end.
            return airBells.enumerated().map { index, tone in
                ScoreNote(bar: 2 * index + 1, sixteenth: airBellSixteenth, tone: tone, length: 16 - airBellSixteenth)
            }
        }
    }

    /// The voice that plays a stem's pitched notes, or nil for the ground: its pad is made of plain sines and is
    /// no voice of `ToneRecipes`. The air's shakers are noise and have no voice either.
    static func voice(of role: StemRole, lead song: GardenSong) -> ToneVoice? {
        switch role {
        case .ground: return nil
        case .pulse: return .mallet
        case .lead: return song.voice
        case .answer: return .kalimba
        case .air: return .bell
        }
    }

    /// The air's shakers, in order: a soft one on beats 2 and 4 of every bar (sixteenths 4 and 12), between the
    /// notes of the heartbeat, and quieter ghosts on a quarter of the eighths between the beats (sixteenths 2, 6,
    /// 10 and 14).
    ///
    /// The ghosts are drawn from seeded noise, so the pattern is the same on every run. The seed is one whose
    /// pattern has the expected twelve ghosts and puts none on a sixteenth that holds a bell, so that no two
    /// sounds of the stem ever start together.
    static let shakers: [(bar: Int, sixteenth: Int, isGhost: Bool)] = {
        var chance = CueNoise(seed: 0x6057_000C)
        var hits: [(bar: Int, sixteenth: Int, isGhost: Bool)] = []
        for bar in 0..<StemRole.air.bars {
            for sixteenth in [2, 4, 6, 10, 12, 14] {
                if sixteenth % 4 == 0 {
                    hits.append((bar, sixteenth, false))
                } else if Double(chance.next()) * 0.5 + 0.5 < 0.25 {
                    hits.append((bar, sixteenth, true))
                }
            }
        }
        return hits
    }()

    /// How many sixteenths every written bar holds, rests included, line by line: the home lead, the counter-line,
    /// the heartbeat, then each guide's motif, half close and close. The notation is sound when every figure is 16;
    /// a mistyped length would otherwise silently shift the rest of its bar.
    static let barLengths: [(line: String, sixteenths: [Int])] = {
        var lines = [("home lead", read(homeLead).barLengths), ("answer", read(answerLine).barLengths),
                     ("pulse", read(pulseLine).barLengths)]
        for song in GardenSong.allCases {
            guard let text = written(song) else { continue }
            lines.append(("\(song.rawValue) motif", read(text.motif).barLengths))
            lines.append(("\(song.rawValue) half close", read(text.halfClose).barLengths))
            lines.append(("\(song.rawValue) close", read(text.close).barLengths))
        }
        return lines.map { (line: $0.0, sixteenths: $0.1) }
    }()

    // MARK: Levels

    /// The peak of one note of a song's lead, before the mix and the trim. The reed is sustained, so its notes
    /// are the quietest; the struck voices die away at once and may peak higher.
    static func notePeak(_ song: GardenSong) -> Float {
        switch song {
        case .home: return 0.021
        case .snail: return 0.022
        case .butterfly: return 0.017
        case .bee: return 0.013
        case .hedgehog: return 0.020
        }
    }

    /// The peak of one note of the counter-line.
    private static let answerPeak: Float = 0.016
    /// The level of the pad: the amplitude of the strongest sine of a chord.
    fileprivate static let padLevel: Float = 0.005
    /// The amplitudes of a chord's tones from the bottom, as multiples of `padLevel`; the fourth is the low C
    /// that bar 9 adds.
    private static let padAmplitudes: [Double] = [1.0, 0.9, 0.7, 0.8]
    /// The peaks of the air stem: a shaker, a ghost shaker, a bell.
    fileprivate static let shakerPeak: Float = 0.0045, ghostPeak: Float = 0.0027
    private static let airBellPeak: Float = 0.009
    /// The sixteenth of its bar on which the air's bell rings.
    private static let airBellSixteenth = 10
    /// The peak of one note of a guide's phrase before the phrase is fitted under its ceilings.
    fileprivate static let phraseNotePeak: Float = 0.030

    /// How strongly a written note of a melody is played: fully on a beat, a little softer between the beats.
    fileprivate static func velocity(_ note: ScoreNote) -> Float { note.sixteenth % 4 == 0 ? 1.0 : 0.85 }

    /// The peak of a note of the heartbeat: beat 1 is the strongest, beat 3 softer, the pickup the softest.
    private static func pulsePeak(_ note: ScoreNote) -> Float {
        switch note.sixteenth {
        case 0: return 0.018
        case 8: return 0.011
        default: return 0.009
        }
    }

    /// The peak of a written note of a stem, before the mix and the trim. A tone of the ground sounds at
    /// `padLevel` times its amplitude in its chord; this answers `padLevel`, the level of a chord's strongest tone.
    fileprivate static func peak(of note: ScoreNote, in role: StemRole, lead song: GardenSong) -> Float {
        switch role {
        case .ground: return padLevel
        case .pulse: return pulsePeak(note)
        case .lead: return notePeak(song) * velocity(note)
        case .answer: return answerPeak * velocity(note)
        case .air: return airBellPeak
        }
    }

    /// The tones of the ground's chords with their amplitudes, bar by bar.
    fileprivate static let groundTones: [[PadTone]] = groundChords.map { chord in
        chord.enumerated().map { index, name in
            PadTone(tone: GardenScale.tone(named: name), amplitude: padAmplitudes[min(index, padAmplitudes.count - 1)])
        }
    }

    // MARK: Reading the notation

    private static let pulse: [ScoreNote] = read(pulseLine).notes

    private static let phrases: [GardenSong: (motif: [ScoreNote], halfClose: [ScoreNote], close: [ScoreNote])] = {
        var result: [GardenSong: (motif: [ScoreNote], halfClose: [ScoreNote], close: [ScoreNote])] = [:]
        for song in GardenSong.allCases {
            guard let text = written(song) else { continue }
            result[song] = (read(text.motif).notes, read(text.halfClose).notes, read(text.close).notes)
        }
        return result
    }()

    private static let leads: [GardenSong: [ScoreNote]] = {
        var result: [GardenSong: [ScoreNote]] = [.home: read(homeLead).notes]
        for (song, phrase) in phrases {
            let raised = phrase.motif.map { ScoreNote(bar: $0.bar, sixteenth: $0.sixteenth, tone: $0.tone + 1, length: $0.length) }
            let sections = [phrase.motif, phrase.halfClose, phrase.motif, phrase.close,
                            raised, phrase.halfClose, phrase.motif, phrase.close]
            // Every section is two bars long.
            result[song] = sections.enumerated().flatMap { index, section in
                section.map { ScoreNote(bar: $0.bar + 2 * index, sixteenth: $0.sixteenth, tone: $0.tone, length: $0.length) }
            }
        }
        return result
    }()

    /// Turns a written line into its notes, and counts the sixteenths of every bar as it was written. A word
    /// that is no note or rest is left out, which makes its bar too short and so shows up in the bar's count.
    private static func read(_ line: String) -> (notes: [ScoreNote], barLengths: [Int]) {
        var notes: [ScoreNote] = []
        var barLengths: [Int] = []
        for (bar, text) in line.split(separator: "|").enumerated() {
            var position = 0
            for word in text.split(whereSeparator: { $0 == " " || $0 == "\n" }) {
                let parts = word.split(separator: ".")
                guard parts.count == 2, let length = Int(parts[1]), length > 0 else { continue }
                if parts[0] != "-" {
                    notes.append(ScoreNote(bar: bar, sixteenth: position, tone: GardenScale.tone(named: String(parts[0])),
                                           length: length))
                }
                position += length
            }
            barLengths.append(position)
        }
        return (notes, barLengths)
    }
}

/// Renders a stem of the bed into samples that loop without a seam.
///
/// A stem is stamped together: each distinct sound (a note of a voice at a pitch, a chord of the pad, a shaker)
/// is synthesised once and added wherever the score has it. What rings past the end of the loop is added at its
/// beginning, so the loop closes on itself and nothing is faded at its edges: a click at the seam could only come
/// from the samples, and the checks compare the step across the seam with the steps inside the stem.
enum StemRenderer {
    /// Writes exactly `role.frames` samples (22,050 Hz mono, wrap-around, mean removed). `lead` matters for `.lead` only.
    ///
    /// A buffer of another length is filled safely too: a shorter one receives the opening of the loop as far
    /// as it reaches (with what rings in from the loop's end, and with its own mean removed), and whatever lies
    /// beyond the loop in a longer one is silence. Only the sounds that reach the buffer are synthesised, so the
    /// opening bars of a stem can be rendered alone at little cost.
    static func render(_ role: StemRole, lead: GardenSong, into out: UnsafeMutableBufferPointer<Float>) {
        out.initialize(repeating: 0)
        let loop = role.frames
        let window = min(out.count, loop)
        guard window > 0, let samples = out.baseAddress else { return }
        for layer in layers(of: role, lead: lead) {
            let stamps = window == loop ? layer.stamps : layer.stamps.filter { stamp in
                // Inside the window, or so near the loop's end that the sound may ring round into it.
                let start = wrapped(stamp.frame, loop)
                return start < window || start + longestSound > loop
            }
            guard !stamps.isEmpty else { continue }
            layer.source.samples().withUnsafeBufferPointer { sound in
                for stamp in stamps {
                    add(sound, at: stamp.frame, gain: stamp.gain, to: samples, window: window, loop: loop)
                }
            }
        }
        removeMean(samples, count: window)
    }

    /// The same stem as an array, for the checks and the listening tool.
    static func render(_ role: StemRole, lead: GardenSong) -> [Float] {
        var samples = [Float](repeating: 0, count: role.frames)
        samples.withUnsafeMutableBufferPointer { render(role, lead: lead, into: $0) }
        return samples
    }

    /// The largest sample magnitude in each window of `window` frames; 1,875 frames are one thirty-second note.
    /// A stem's length is a whole number of such windows; a last window that is not full still gets its value.
    static func slotPeaks(_ samples: UnsafeBufferPointer<Float>, window: Int = 1_875) -> [Float] {
        guard window > 0, let source = samples.baseAddress else { return [] }
        let count = samples.count
        var peaks = [Float](repeating: 0, count: count / window + (count % window == 0 ? 0 : 1))
        peaks.withUnsafeMutableBufferPointer { out in
            guard let slots = out.baseAddress else { return }
            var index = 0, slot = 0
            while index < count {
                let end = count - index > window ? index + window : count
                var loudest: Float = 0
                while index < end {
                    let size = abs(source[index])
                    if size > loudest { loudest = size }
                    index += 1
                }
                slots[slot] = loudest
                slot += 1
            }
        }
        return peaks
    }

    // The loops over samples in this file are plain `while` loops over pointers on purpose. The checks run
    // without optimisation, where a `for` over a range costs many times the arithmetic inside it.

    /// One kind of sound in a stem. Equal sources sound the same, so each is rendered once.
    private enum Source: Hashable {
        /// A note of a voice. `sixteenths` is its written length where the voice sustains (the reed) and 0 for
        /// the struck voices, which ring for their own time whatever the score says.
        case note(ToneVoice, tone: Int, sixteenths: Int)
        /// A chord of the pad.
        case pad([PadTone])
        /// A shaker with its own grain of noise.
        case shaker(seed: UInt64)

        func samples() -> [Float] {
            switch self {
            case .note(let voice, let tone, let sixteenths): return StemRenderer.note(voice, tone: tone, sixteenths: sixteenths)
            case .pad(let tones): return StemRenderer.padChord(tones)
            case .shaker(let seed): return StemRenderer.shaker(seed: seed)
            }
        }
    }

    /// One sound of a stem and every place it is stamped at: the frame in the loop (which may lie before its
    /// start) and the gain.
    private struct Layer {
        let source: Source
        var stamps: [(frame: Int, gain: Float)]
    }

    /// No sound of the bed is longer than this many frames (5 s; a chord of the pad, the longest, lasts 4.6 s).
    /// Only a render of a stem's opening uses it, to find the sounds that ring round from the loop's end.
    private static let longestSound = 110_250

    /// The seed of the first shaker's noise; every shaker adds its place in the stem, so each has its own.
    private static let shakerSeed: UInt64 = 0x5A4E_0000

    /// The pad swells for a second from half a second before its bar, holds to the bar's end and lets go over
    /// 1.4 s, so two chords always overlap and the floor is never absent.
    private static let padLeadIn = Tempo.frames(0.5), padAttack = Tempo.frames(1.0), padRelease = Tempo.frames(1.4)

    /// Everything a stem is made of, each distinct sound once, in the order the score first uses it.
    private static func layers(of role: StemRole, lead: GardenSong) -> [Layer] {
        var layers: [Layer] = []
        var places: [Source: Int] = [:]
        func stamp(_ source: Source, bar: Int, sixteenth: Int, early: Int = 0, gain: Float) {
            let frame = bar * Tempo.bar + sixteenth * Tempo.sixteenth - early
            if let place = places[source] {
                layers[place].stamps.append((frame, gain))
            } else {
                places[source] = layers.count
                layers.append(Layer(source: source, stamps: [(frame, gain)]))
            }
        }
        switch role {
        case .ground:
            for (bar, chord) in Songbook.groundTones.enumerated() {
                stamp(.pad(chord), bar: bar, sixteenth: 0, early: padLeadIn, gain: Songbook.padLevel)
            }
        case .pulse, .lead, .answer, .air:
            if role == .air {
                for hit in Songbook.shakers {
                    // Every shaker has its own grain, so a bar never sounds like a copy of the last one.
                    stamp(.shaker(seed: shakerSeed &+ UInt64(hit.bar * 16 + hit.sixteenth)), bar: hit.bar, sixteenth: hit.sixteenth,
                          gain: hit.isGhost ? Songbook.ghostPeak : Songbook.shakerPeak)
                }
            }
            guard let voice = Songbook.voice(of: role, lead: lead) else { break }
            for note in Songbook.notes(of: role, lead: lead) {
                stamp(source(voice, note), bar: note.bar, sixteenth: note.sixteenth, gain: Songbook.peak(of: note, in: role, lead: lead))
            }
        }
        return layers
    }

    /// The source of a written note on a voice. Only the sustained reed sounds different for a longer note.
    private static func source(_ voice: ToneVoice, _ note: ScoreNote) -> Source {
        .note(voice, tone: note.tone, sixteenths: voice == .reed ? note.length : 0)
    }

    /// The sound of a written note on a voice, at unit peak: for the guides' phrases.
    fileprivate static func sound(of note: ScoreNote, on voice: ToneVoice) -> [Float] {
        source(voice, note).samples()
    }

    /// One note at unit peak. The reed is held for 92 % of its written length, so that two notes in a row are
    /// separated by a breath; a struck voice ignores the length.
    private static func note(_ voice: ToneVoice, tone: Int, sixteenths: Int) -> [Float] {
        guard voice == .reed else { return ToneRecipes.note(voice, tone: tone) }
        return ToneRecipes.note(voice, tone: tone, hold: 0.92 * Double(sixteenths) * NumberTones.sixteenth)
    }

    /// One chord of the pad at unit level: a sine per tone under a slow swell and a slower release. The chord
    /// begins `padLeadIn` frames before its bar.
    private static func padChord(_ tones: [PadTone]) -> [Float] {
        let rate = GardenScale.sampleRate
        let hold = padLeadIn + Tempo.bar
        let count = hold + padRelease
        var sum = [Double](repeating: 0, count: count)
        var samples = [Float](repeating: 0, count: count)
        sum.withUnsafeMutableBufferPointer { buffer in
            guard let values = buffer.baseAddress else { return }
            for tone in tones {
                let turn = 2 * Double.pi * GardenScale.hertz(tone.tone) / rate
                var index = 0
                while index < count {
                    values[index] += tone.amplitude * sin(turn * Double(index))
                    index += 1
                }
            }
            samples.withUnsafeMutableBufferPointer { out in
                guard let result = out.baseAddress else { return }
                var index = 0
                while index < count {
                    let swell = raisedCosine(Double(index) / Double(padAttack))
                    let release = index < hold ? 1 : raisedCosine(Double(count - index) / Double(padRelease))
                    result[index] = Float(values[index] * swell * release)
                    index += 1
                }
            }
        }
        return samples
    }

    /// One shaker at unit peak: 0.16 s of seeded noise without its low end (the noise minus a low-pass at
    /// 1.5 kHz) and softened at the top by two low-passes at 3 kHz, under a 6 ms attack and a quick decay. Its
    /// last 30 ms are faded, so it ends in silence like every other sound.
    private static func shaker(seed: UInt64) -> [Float] {
        let rate = GardenScale.sampleRate
        let length = 0.16
        let count = Tempo.frames(length)
        let lowCut = 1 - exp(-2 * Double.pi * 1_500 / rate)
        let highCut = 1 - exp(-2 * Double.pi * 3_000 / rate)
        var noise = CueNoise(seed: seed)
        var low = 0.0, first = 0.0, second = 0.0, loudest = 0.0
        var grain = [Double](repeating: 0, count: count)
        var index = 0
        while index < count {
            let t = Double(index) / rate
            let value = Double(noise.next())
            low += lowCut * (value - low)
            first += highCut * (value - low - first)
            second += highCut * (first - second)
            grain[index] = second * raisedCosine(t / 0.006) * exp(-t / 0.035) * raisedCosine((length - t) / 0.03)
            loudest = max(loudest, abs(grain[index]))
            index += 1
        }
        guard loudest > 0 else { return [Float](repeating: 0, count: count) }
        return grain.map { Float($0 / loudest) }
    }

    /// Adds a sound to the loop at `frame`, as far as it falls into the first `window` frames. What rings past
    /// the loop's end continues at its beginning.
    private static func add(_ sound: UnsafeBufferPointer<Float>, at frame: Int, gain: Float,
                            to samples: UnsafeMutablePointer<Float>, window: Int, loop: Int) {
        guard let source = sound.baseAddress else { return }
        let count = sound.count
        var position = wrapped(frame, loop)
        var index = 0
        while index < count {
            let run = min(count - index, loop - position)
            if position < window {
                let end = min(run, window - position)
                var offset = 0
                while offset < end {
                    samples[position + offset] += gain * source[index + offset]
                    offset += 1
                }
            }
            index += run
            position = 0
        }
    }

    /// A frame brought into the loop: a sound that starts before the loop's first frame starts near its end.
    private static func wrapped(_ frame: Int, _ loop: Int) -> Int { ((frame % loop) + loop) % loop }

    /// Removes the mean, so that a stem has no offset and a fade of its volume cannot be heard as a thump.
    private static func removeMean(_ samples: UnsafeMutablePointer<Float>, count: Int) {
        var sum = 0.0
        var index = 0
        while index < count {
            sum += Double(samples[index])
            index += 1
        }
        let mean = Float(sum / Double(count))
        index = 0
        while index < count {
            samples[index] -= mean
            index += 1
        }
    }

    /// 0 at or below 0, 1 at or above 1, a smooth half cosine in between.
    fileprivate static func raisedCosine(_ x: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        return 0.5 - 0.5 * cos(.pi * x)
    }
}

/// Where the child is, as far as the music is concerned; no case describes a wrong answer.
enum MusicPlace: Equatable {
    case home, chooser
    case map(GardenSong)
    case task(TaskPhase, leaves: Int)   // leaves: tasks solved in this map task; 0 in free play
    case card                            // the completion card until its tune has been played
    case ending                          // afterwards
}

/// How far a puzzle has come, ordered by raw value; inside a puzzle the music only ever gains a layer.
enum TaskPhase: Int, Comparable {
    case fresh, working, solved

    static func < (lhs: TaskPhase, rhs: TaskPhase) -> Bool { lhs.rawValue < rhs.rawValue }

    /// The only way a phase changes inside a puzzle. `.solved` gives `.solved`; `.progress` gives `max(phase, .working)`;
    /// `.incorrect`, `.rejected` and `.ignored` give `phase` back unchanged.
    ///
    /// So a wrong answer, a refused move and a hint change nothing in the music, and a phase is never lowered:
    /// `working` stays even when the child takes every piece back.
    static func after(_ outcome: AnswerOutcome, from phase: TaskPhase) -> TaskPhase {
        switch outcome {
        case .solved: return .solved
        case .progress: return max(phase, .working)
        case .incorrect, .rejected, .ignored: return phase
        }
    }
}

/// The volume of every stem in one place.
struct StemMix: Equatable {
    var volume: [Float]                               // five values indexed by StemRole.rawValue, bedTrim included

    /// The volume of one stem.
    subscript(role: StemRole) -> Float {
        volume.indices.contains(role.rawValue) ? volume[role.rawValue] : 0
    }
}

/// The stem volumes of every place, and the levers of the bed's loudness.
///
/// The place sets the mix: the full song at home and on the map, a thinner one on the level chooser, and in a
/// task only the pad, joined by the heartbeat once the child has taken a first valid step and by the air after
/// a solve. Lead and counter-line are silent in every task, so entering or leaving a task only moves volumes.
enum MixTable {
    /// One factor on every stem volume: the bed's loudness lever (the checks hold it to about 1.0).
    static var bedTrim: Float = 0.80
    /// The pad in the task phases and at the ending (the checks hold it to about 1.7).
    static var taskGround: Float = 1.0
    /// True: lead and answer are 0 everywhere (pad, pulse, air and count notes only).
    static var leadsMuted = false
    /// The peak bound of every task row and of the ending.
    static let taskCeiling: Float = 0.0400

    /// The lead a place plays: `.home` for home and chooser, the song of `.map`, otherwise `current`.
    /// A task, the card and the ending play no lead at all, so the one in memory simply stays.
    static func lead(for place: MusicPlace, current: GardenSong) -> GardenSong {
        switch place {
        case .home, .chooser: return .home
        case .map(let song): return song
        case .task, .card, .ending: return current
        }
    }

    /// The volumes of a place, the trim included. `resting`: the lead's pause in every fifth pass; `dozing`: after three
    /// idle minutes; `phrase`: while a guide's phrase sounds. `bedTrim` and `taskGround` default to the two statics; the
    /// checks pass the tops of the levers explicitly.
    ///
    /// The lead rests on the home screen and on the map only, where it plays for minutes on end; the chooser's
    /// tune is not paused. While a phrase sounds the pad is at most at its plain level, whatever `taskGround`
    /// is, so that a phrase always plays over the same quiet bed and their sum keeps its bound.
    static func mix(for place: MusicPlace, resting: Bool = false, dozing: Bool = false, phrase: Bool = false,
                    bedTrim: Float = MixTable.bedTrim, taskGround: Float = MixTable.taskGround) -> StemMix {
        var ground: Float = 1.0, pulse: Float = 0, lead: Float = 0, answer: Float = 0, air: Float = 0
        var restsHere = false
        switch place {
        case .home:
            pulse = 1.0; lead = 1.0; answer = 0.8; air = 0.8
            restsHere = true
        case .chooser:
            pulse = 0.7; lead = 0.8
        case .map:
            pulse = 1.0; lead = 0.9; answer = 0.6; air = 0.6
            restsHere = true
        case .task(let phase, let leaves):
            ground = taskGround
            // In a map task every filled leaf adds a little: the pulse from the first, the air from the second.
            let leafPulse: Float = leaves >= 1 ? 0.6 : 0
            let leafAir: Float = leaves >= 3 ? 0.5 : (leaves == 2 ? 0.35 : 0)
            switch phase {
            case .fresh: pulse = leafPulse; air = leafAir
            case .working: pulse = 0.6; air = leafAir
            case .solved: pulse = 0.8; air = 0.5
            }
        case .card:
            pulse = 0.7; air = 0.5
        case .ending:
            ground = taskGround
        }
        if (resting && restsHere) || leadsMuted { lead = 0; answer = 0 }
        if dozing { pulse = 0; lead = 0; answer = 0; air = 0 }
        if phrase { ground = min(ground, 1.0); pulse = min(pulse, 0.7); lead = 0; answer = 0; air = min(air, 0.5) }
        return StemMix(volume: [ground, pulse, lead, answer, air].map { $0 * bedTrim })
    }
}

/// How far and how fast the music steps back under speech and comes forward again.
enum Ducking {
    static var duckedGain: Float = 0.16               // 0 is silence under speech
    static let firstStep: Float = 0.4                 // the first of the two assignments
    static let releaseSeconds = 0.8

    /// Smoothstep from `duckedGain` (progress 0) to 1 (progress 1). Progress outside 0 ... 1 is held at the
    /// nearer end, and a progress that is no number counts as finished: the bed is never left ducked by a clock
    /// that went wrong.
    static func release(_ progress: Double) -> Float {
        let p = progress.isNaN ? 1 : min(max(progress, 0), 1)
        return duckedGain + (1 - duckedGain) * Float(p * p * (3 - 2 * p))
    }
}

/// Speech dominance as a pure state machine: when the voice is audible, when the bed is ducked and when all is idle again.
///
/// The voice reports what it does as events with the time at which they happen; the three questions are then
/// answered for any instant. Count notes are refused from just before the voice is heard, the bed steps back a
/// little earlier and stays back for a short hold after the last word, and only when that hold is over is the
/// gate idle, which is when a count-along or a new song may start.
struct SpeechGate: Equatable {
    /// What the voice reports: a sentence was requested, speech was stopped, or the synthesizer was asked whether it speaks.
    enum Event: Equatable { case request(delay: Double), stop, poll(isSpeaking: Bool) }
    static let lookahead = 0.6      // a start that is this close keeps or makes the bed ducked
    static let tonesLead = 0.05     // tones are refused from this long before the voice
    static let hold = 0.25          // after the synthesizer went idle
    static let settle = 0.3         // a poll may not release sooner than this after a start
    private(set) var startsAt: Double?    // when queued or running speech becomes audible; nil when idle
    private(set) var idleSince: Double?   // set when speech that had started or was pending ended

    /// Takes in one event at the time `now`.
    ///
    /// A request sets the start of the speech unless speech is already running or due sooner. A stop ends it,
    /// but only if there was any: a stop while nothing spoke must not dip the bed. A poll that finds the
    /// synthesizer silent ends it too, though not within `settle` of the start, when the synthesizer may not
    /// have begun yet; a poll that finds it speaking changes nothing, so a long narration is never released early.
    ///
    /// The gate only ever holds finite times, so every deadline it names is one a timer can wait for. An event
    /// at a time that is no number is not taken in, and a request whose delay is no number counts as speech
    /// that begins now: a start that never comes could be ended by no poll, and everything that waits for the
    /// voice to finish would wait for ever.
    mutating func handle(_ event: Event, at now: Double) {
        guard now.isFinite else { return }
        switch event {
        case .request(let delay):
            let wanted = now + delay
            let start = wanted.isFinite ? wanted : now
            if let startsAt, startsAt <= start { return }
            startsAt = start
        case .stop:
            guard startsAt != nil else { return }
            startsAt = nil
            idleSince = now
        case .poll(let isSpeaking):
            guard !isSpeaking, let startsAt, now >= startsAt + Self.settle else { return }
            self.startsAt = nil
            idleSince = now
        }
    }

    /// True while speech is queued or running, from `tonesLead` before it becomes audible.
    func voiceAudible(at now: Double) -> Bool {
        guard let startsAt else { return false }
        return now >= startsAt - Self.tonesLead
    }

    /// True from `lookahead` before speech becomes audible, and through the `hold` after it ended.
    func bedDucked(at now: Double) -> Bool {
        if let startsAt, now >= startsAt - Self.lookahead { return true }
        return inHold(now)
    }

    /// True when no speech is queued or running and the `hold` after the last one is over.
    func isIdle(at now: Double) -> Bool {
        startsAt == nil && !inHold(now)
    }

    /// The next instant after `now` at which one of the three answers changes without an event, or nil.
    func nextDeadline(after now: Double) -> Double? {
        var instants: [Double] = []
        if let startsAt { instants += [startsAt - Self.lookahead, startsAt - Self.tonesLead] }
        if let idleSince { instants.append(idleSince + Self.hold) }
        // The answers only change at these instants, so between two of them they are what they were at the first.
        var earlier = now
        for instant in instants.sorted() where instant > earlier {
            if answers(at: instant) != answers(at: earlier) { return instant }
            earlier = instant
        }
        return nil
    }

    /// The short time after speech has ended in which the bed stays back, so that it does not pump between sentences.
    private func inHold(_ now: Double) -> Bool {
        guard let idleSince else { return false }
        return now < idleSince + Self.hold
    }

    private func answers(at now: Double) -> [Bool] {
        [voiceAudible(at: now), bedDucked(at: now), isIdle(at: now)]
    }
}

/// The voice's health as a pure state machine: whether the synthesizer can be believed when it claims to speak.
///
/// A synthesizer that has given up or hangs goes on claiming that it speaks, and the speech gate would hold the
/// bed back and refuse every count note for as long as it did. So the voice reports here what it hands to the
/// synthesizer and what the synthesizer answers, each as an event with the time at which it is reported, and
/// frees the gate in the turn in which the judgement turns failing.
///
/// The voice counts as failing from the moment that an utterance is cancelled although no stop asked for it,
/// that the utterance at the head of the queue has reported no end when its budget is over, or that a stop
/// finds the head silent: it has reported no start although its delay ran out more than `patience` ago. It
/// counts as well again from the first utterance that finishes without having been stopped. That an utterance
/// has started proves nothing (a synthesizer that cannot speak reports that too), so a start never turns the
/// judgement. It is an event because its absence tells something: a head that is stopped long after it should
/// have begun, and has reported no start, was not being spoken.
///
/// Three things are left that these three rules cannot see. A synthesizer that reports a start for a sentence
/// and then neither speaks nor ends it is believed for that sentence's whole budget, and with every new sentence
/// while each is replaced before its budget is over: a head that has started is asked nothing at a stop. One
/// that reports nothing at all is believed while every sentence is stopped within `patience` of the end of its
/// delay: so early a stop judges nothing, and it forgets the sentence it stops, so no budget ends. And only a
/// stop asks for the start: a silent sentence that nothing stops is believed until its budget is over.
struct VoiceHealth: Equatable {
    /// What the voice reports: an utterance was handed to the synthesizer (under an identifier that is never
    /// given twice, with its number of characters and the delay before it is spoken), the synthesizer answered
    /// that an utterance started, finished or was cancelled, a stop was asked for, or nothing happened and the
    /// clock is looked at.
    enum Event: Equatable {
        case handedOver(id: Int, characters: Int, delay: Double), started(id: Int), finished(id: Int), cancelled(id: Int), stopAsked, look
    }
    /// What an event did to the judgement: nothing, the voice counts as failing from now, or it counts as well again.
    enum Turn: Equatable { case steady, failed, recovered }
    static let allowance = 5.0        // the fixed part of every budget: an old iPad may load its voice for seconds
    static let perCharacter = 0.30    // and this for each of its characters
    static let patience = 2.0         // a stopped head may have been silent this long after its delay, and no longer
    static let lateness = 5.0         // a look that comes later than this after a budget's end judges nothing, once
    static let memory = 16            // so many utterances can wait at once: two long menus
    private(set) var isFailing = false
    private var queue: [Utterance] = []    // the utterances that wait for their end, in the order of the hand-over
    private var countedFrom: Double?       // from when the head's budget is counted; nil when no budget runs
    private var countedAgain = false       // true once a look that came too late has begun the head's count again

    private struct Utterance: Equatable { let id: Int; let delay: Double; let budget: Double; var started = false }

    /// Takes in one event at the time `now` and answers what it did to the judgement, so that the voice can act
    /// in the very turn in which the judgement turns, and only once: nothing turns a failing voice failing again.
    ///
    /// Utterances wait in the order in which they were handed over, and the oldest one that waits is the head.
    /// Its budget is its delay, `allowance` and `perCharacter` for each of its characters, counted from the
    /// event that made it the head: its own hand-over when nothing waited before it, else the finish of the
    /// utterance before it.
    ///
    /// A stop forgets every utterance that waits, and so does the turn to failing, in which the voice stops the
    /// synthesizer. Of a stopped utterance nothing is owed and nothing is believed: a synthesizer answers a stop
    /// with a cancel or, on some systems, with a finish for the utterance it was speaking, and with nothing for
    /// those behind it. So a sentence that replaces another (a stop, then a hand-over) is the head from its own
    /// hand-over, and whatever is reported of the old sentence after the stop changes nothing.
    ///
    /// The finish of an utterance that waits proves the voice well. It also settles every utterance that was
    /// handed over before it: a synthesizer speaks in the order of the hand-over, so their turn is past. The
    /// cancel of an utterance that waits, the head or not, is the synthesizer giving up: the voice is failing.
    /// The start of an utterance that waits is remembered for that utterance, the head or not, until it waits
    /// no longer; a second start for it adds nothing. A start turns no judgement and moves no budget, and after
    /// it every question to this value is answered as before: it matters only to the stop that later asks for
    /// it. A report for an identifier that does not wait (never handed over, settled, stopped, or not taken in)
    /// changes nothing at all.
    ///
    /// The clock is looked at first in a hand-over, a stop and a look, so that a budget's end gives the same
    /// judgement in whatever order the three are reported at one time. A look before the end of the head's
    /// budget changes nothing. A look at that end, or up to `lateness` after it, turns the voice failing. A look
    /// later than that was made by nobody who watched the clock (the app was suspended in the middle of a
    /// sentence, or the clock was set): the first such look for a head judges nothing, and the budget is counted
    /// again from it. The second one judges like a look in time, so that looks which always come late cannot
    /// keep a silent synthesizer from being judged. A finish or a cancel does not look at the clock: a finish
    /// that is reported after the end of its budget, before anybody looked, still counts, and one that is
    /// reported before a look of the same time saves its utterance. Events are taken in the order in which they
    /// are reported, never sorted by their times: whether a stop came before a hand-over or before a cancel is
    /// what tells a new sentence from a cut one, and a cancel that was asked for from one that was not. A
    /// budget's start, too, is the time of the event that made the utterance the head, also when the clock was
    /// set back in between and an earlier event bears a later time.
    ///
    /// A stop judges a second time, after its look and before it forgets what waits: the voice is failing when
    /// the head has reported no start although its delay ran out more than `patience` ago. The delay runs from
    /// where the head's budget is counted: from the event that made the utterance the head, or from the look
    /// that came too late and began the count again, so a stop that is itself such a look judges nothing. A
    /// stop at the very end of the patience judges nothing; any later one finds a head without a start silent.
    /// Only the head is asked, and only whether it has reported a start, not when: a start that came late, or
    /// while the delay still ran, or before the utterance was the head, counts; a start of an utterance behind
    /// it does not. And only a stop asks: a look and a hand-over behind a silent head leave that head to its
    /// budget, so no sentence is ever cut for a start that is late, and a head that has started and never ends
    /// is judged by its budget alone.
    ///
    /// While the voice is failing, utterances and their starts are taken in as always, no budget runs and a
    /// stop judges nothing: it forgets what waits. A cancel then settles its utterance alone and turns nothing;
    /// the finish of any utterance that waits makes the voice well, and the head that is left then has its
    /// whole budget, and its delay and the patience, from that finish. The stop that the voice itself makes in
    /// the turn to failing is not reported: it would find nothing to forget, except after a turn that came out
    /// of a hand-over, where that hand-over's own utterance was taken in after the old ones were forgotten. It
    /// is spoken and waits, and a stop reported then would forget it, and with it the finish that is to make
    /// the voice well.
    ///
    /// No more than `memory` utterances wait: one more is not taken in, and neither is an identifier that waits
    /// already. Nothing else is remembered, so a synthesizer that never reports anything cannot make this value
    /// grow. An event at a time that is no number is not taken in. A delay that is no number, or below zero,
    /// counts as none, in a budget and before the patience, and a count of characters below zero adds nothing
    /// to a budget.
    mutating func handle(_ event: Event, at now: Double) -> Turn {
        guard now.isFinite else { return .steady }
        switch event {
        case .handedOver(let id, let characters, let delay):
            let turn = judge(at: now)
            guard !waits(id), queue.count < Self.memory else { return turn }
            queue.append(Utterance(id: id, delay: Self.usable(delay), budget: Self.budget(characters: characters, delay: delay)))
            if countedFrom == nil { count(from: now) }
            return turn
        case .stopAsked:
            let turn = judge(at: now)
            if headIsSilent(at: now) { return fail() }      // it should have been speaking, and never began
            forget()
            return turn
        case .look:
            return judge(at: now)
        case .started(let id):
            if let index = queue.firstIndex(where: { $0.id == id }) { queue[index].started = true }
            return .steady
        case .finished(let id):
            guard let index = queue.firstIndex(where: { $0.id == id }) else { return .steady }
            queue.removeFirst(index + 1)
            let turn: Turn = isFailing ? .recovered : .steady
            isFailing = false
            count(from: now)
            return turn
        case .cancelled(let id):
            guard let index = queue.firstIndex(where: { $0.id == id }) else { return .steady }
            guard isFailing else { return fail() }      // nobody asked for it: the synthesizer gave up
            queue.remove(at: index)
            return .steady
        }
    }

    /// The time at which the head's budget ends, which is when a look can next change the judgement; nil when
    /// nothing waits, and while the voice is failing, when only a finish can change it. A start leaves it where
    /// it is. After every other event that was taken in it lies later than that event, so a timer can wait for it.
    var nextLook: Double? {
        guard let countedFrom, let head = queue.first else { return nil }
        return countedFrom + head.budget
    }

    /// How many utterances wait for their end: handed over, not stopped, and neither finished nor cancelled.
    var outstanding: Int { queue.count }

    /// The delay before the head is spoken, as a time that can be waited for (a delay that was no number or
    /// below zero is none); nil when nothing waits. It runs from the moment the utterance became the head.
    var headDelay: Double? { queue.first?.delay }

    /// True while `id` waits, which is while a report for it would be taken in.
    func waits(_ id: Int) -> Bool {
        queue.contains { $0.id == id }
    }

    /// What an utterance may take from the moment it is the head until its end is reported. For words that is
    /// over three times what a voice at rate 0.48 needs; digits are spoken as words, so a number gets less.
    static func budget(characters: Int, delay: Double) -> Double {
        usable(delay) + allowance + perCharacter * Double(max(0, characters))
    }

    /// A delay as a time that can be waited for: one that is no number, or below zero, counts as none.
    private static func usable(_ delay: Double) -> Double {
        delay.isFinite ? max(0, delay) : 0
    }

    /// Looks at the clock: the voice is failing when the head's budget is over, unless this is the first look
    /// that comes too late to judge that head.
    private mutating func judge(at now: Double) -> Turn {
        guard let end = nextLook, now >= end else { return .steady }
        guard now <= end + Self.lateness || countedAgain else {
            countedFrom = now
            countedAgain = true
            return .steady
        }
        return fail()
    }

    /// True when the head has reported no start although its delay ran out more than `patience` ago, counted
    /// from where its budget is counted. Never while the voice is failing, when nothing is counted.
    private func headIsSilent(at now: Double) -> Bool {
        guard let countedFrom, let head = queue.first, !head.started else { return false }
        return now > countedFrom + head.delay + Self.patience
    }

    /// The voice is failing from now on, and nothing waits any longer: the voice stops the synthesizer in this turn.
    private mutating func fail() -> Turn {
        isFailing = true
        forget()
        return .failed
    }

    /// Whatever waited was stopped: nothing is expected of it, and no budget runs.
    private mutating func forget() {
        queue.removeAll()
        countedFrom = nil
        countedAgain = false
    }

    /// The head's budget is counted from `now`: it was handed over to an empty queue, or the utterance before it
    /// finished. No budget runs when nothing waits, or while the voice is failing.
    private mutating func count(from now: Double) {
        countedFrom = !isFailing && !queue.isEmpty ? now : nil
        countedAgain = false
    }
}

/// A short phrase on a guide's own voice, played once: one cell of its tune, or the whole tune with its final chord.
///
/// A guide's tune is its two-bar motif, and the four cells are the motif's four half bars, so four solved tasks
/// in a row let the child hear the tune piece by piece before the completion card plays all of it. The home
/// song has no guide: its phrases are empty.
enum GuidePhrase: Hashable {
    case cell(GardenSong, index: Int)                 // index 1 ... 4: one half bar of the motif
    case tune(GardenSong)                             // the motif, then the final chord
    static var ceiling: Float = 0.0300                // peak of every phrase
    static var rmsCeiling: Float = 0.0126             // -38 dBFS

    /// Seconds from the start, at most one per eighth: bob and nod.
    ///
    /// These are the onsets of the phrase's notes, thinned so that no two are closer than an eighth: what bobs
    /// and nods with them must not move faster than a count-along steps. The last onset of a tune is that of
    /// its final chord.
    var onsets: [Double] {
        let notes = self.notes
        guard !notes.isEmpty else { return [] }
        let first = self.first
        var times: [Double] = []
        for note in notes {
            let time = Double(note.start - first) * NumberTones.sixteenth
            // Of two notes inside one eighth only the first is kept (a millisecond of tolerance for the arithmetic).
            if let last = times.last, time - last < NumberTones.eighth - 0.001 { continue }
            times.append(time)
        }
        if let chordStart { times.append(Double(chordStart) / GardenScale.sampleRate) }
        return times
    }

    /// 1.36 s for a cell, 5.44 s for a tune (its chord follows).
    var writtenLength: Double {
        switch self {
        case .cell: return Juice.cell
        case .tune: return 4 * Juice.cell
        }
    }

    /// 22,050 Hz mono, inside both ceilings.
    ///
    /// The notes are played at one level and the phrase is then turned down as a whole until its peak and its
    /// loudness (RMS) are inside the ceilings; only the sustained reed needs the second. A cell's ring is cut
    /// 0.8 s after its written end with a short fade, which keeps a guide's phrases small. A tune is fitted like
    /// a cell, so it is as loud as its cells, and its final chord is added afterwards at a level of its own, one
    /// sixteenth after the written end of the last note: four notes that ring together would otherwise force
    /// the whole tune down. Where the ring of the tune's last note and the chord add up above the ceiling, the
    /// phrase is turned down once more by that little.
    func rendered() -> [Float] {
        let notes = self.notes
        guard let song, !notes.isEmpty else { return [] }
        let first = self.first
        var samples = Self.mixed(notes.map { note in
            (frame: (note.start - first) * Tempo.sixteenth, samples: StemRenderer.sound(of: note, on: song.voice),
             gain: Songbook.phraseNotePeak * Songbook.velocity(note))
        })
        switch self {
        case .cell:
            let limit = Int((Juice.cell + Juice.cellRing) * GardenScale.sampleRate)
            if samples.count > limit {
                samples.removeSubrange(limit...)
                Self.fadeOut(&samples, frames: Tempo.frames(0.15))
            }
            Self.fit(&samples)
        case .tune:
            Self.fit(&samples)
            if let chordStart {
                let roll = Songbook.finalChord.enumerated().map { index, tone in
                    (frame: Tempo.frames(Double(index) * Songbook.finalChordRoll),
                     samples: ToneRecipes.note(Songbook.finalChordVoice, tone: tone), gain: Songbook.finalChordPeak)
                }
                Self.add(Self.mixed(roll), to: &samples, at: chordStart)
                Self.fit(&samples)
            }
        }
        return samples
    }

    /// The cell a guide answers a solve with, or nil. `leaves` is nil in free play (the rotation by `solvedTotal`), 1 to 3
    /// in a map task (that cell) and 4 for its last task (nil: the card follows); `countAlongSeconds` is nil when no
    /// count-along ran, and a count-along longer than `Juice.cellAfterCountCap` gives nil.
    ///
    /// The cap keeps everything that follows a spoken sentence short: after a long count-along the cell is left
    /// out. The home song has no cells.
    static func afterSolve(song: GardenSong, leaves: Int?, solvedTotal: Int, countAlongSeconds: Double?) -> GuidePhrase? {
        guard song != .home else { return nil }
        if let countAlongSeconds, countAlongSeconds > Juice.cellAfterCountCap { return nil }
        guard let leaves else { return .cell(song, index: rotation(solvedTotal &- 1)) }
        return (1...3).contains(leaves) ? .cell(song, index: leaves) : nil
    }

    /// The cells in rotation: `tap` counts a guide's earlier taps, so tap 0 plays cell 1 and tap 4 plays it again.
    static func forTap(song: GardenSong, tap: Int) -> GuidePhrase { .cell(song, index: rotation(tap)) }

    /// The cell for a running count: 1, 2, 3, 4 and round again, also for a count below zero. (A count that was
    /// wrapped round by `&-` at the far end of the integers still gets one of the four cells.)
    private static func rotation(_ count: Int) -> Int { ((count % 4) + 4) % 4 + 1 }

    private var song: GardenSong? {
        switch self {
        case .cell(let song, _), .tune(let song): return song == .home ? nil : song
        }
    }

    /// The written notes of the phrase: the motif, or the half bar of it that is the cell.
    private var notes: [ScoreNote] {
        switch self {
        case .cell(let song, let index):
            guard (1...4).contains(index) else { return [] }
            return Songbook.motif(song).filter { $0.start / 8 == index - 1 }
        case .tune(let song):
            return Songbook.motif(song)
        }
    }

    /// The sixteenth of the motif on which the phrase begins.
    private var first: Int {
        switch self {
        case .cell(_, let index): return (index - 1) * 8
        case .tune: return 0
        }
    }

    /// The frame at which a tune's final chord begins: one sixteenth after the written end of its last note.
    private var chordStart: Int? {
        guard case .tune = self, let end = notes.map({ $0.start + $0.length }).max() else { return nil }
        return (end + 1) * Tempo.sixteenth
    }

    /// Adds sounds into one buffer that ends when the last of them has rung out.
    private static func mixed(_ parts: [(frame: Int, samples: [Float], gain: Float)]) -> [Float] {
        var result = [Float](repeating: 0, count: parts.map { $0.frame + $0.samples.count }.max() ?? 0)
        for part in parts { add(part.samples, to: &result, at: part.frame, gain: part.gain) }
        return result
    }

    /// Adds a sound to a buffer at `frame`; the buffer grows when the sound rings past its end.
    private static func add(_ sound: [Float], to samples: inout [Float], at frame: Int, gain: Float = 1) {
        let start = max(0, frame)
        if samples.count < start + sound.count {
            samples.append(contentsOf: [Float](repeating: 0, count: start + sound.count - samples.count))
        }
        samples.withUnsafeMutableBufferPointer { out in
            sound.withUnsafeBufferPointer { source in
                guard let result = out.baseAddress, let values = source.baseAddress else { return }
                var index = 0
                while index < source.count {
                    result[start + index] += gain * values[index]
                    index += 1
                }
            }
        }
    }

    /// Closes a buffer with a raised-cosine fade over its last `frames` frames.
    private static func fadeOut(_ samples: inout [Float], frames: Int) {
        let count = samples.count
        let length = min(frames, count)
        var index = 0
        while index < length {
            samples[count - 1 - index] *= Float(StemRenderer.raisedCosine(Double(index) / Double(length)))
            index += 1
        }
    }

    /// Turns a phrase down, never up, until its peak is at most `ceiling` and its RMS at most `rmsCeiling`. It
    /// aims a hundred-thousandth below both, so that the rounding of single samples cannot carry it over.
    private static func fit(_ samples: inout [Float]) {
        guard !samples.isEmpty else { return }
        var loudest: Float = 0
        var energy = 0.0
        samples.withUnsafeBufferPointer { source in
            guard let values = source.baseAddress else { return }
            var index = 0
            while index < source.count {
                loudest = max(loudest, abs(values[index]))
                energy += Double(values[index]) * Double(values[index])
                index += 1
            }
        }
        guard loudest > 0 else { return }
        let room = 0.99999
        let rms = (energy / Double(samples.count)).squareRoot()
        let forPeak = Double(max(0, ceiling)) * room / Double(loudest)
        let forLoudness = Double(max(0, rmsCeiling)) * room / rms
        let scale = Float(min(forPeak, forLoudness))
        guard scale < 1 else { return }
        samples.withUnsafeMutableBufferPointer { out in
            guard let values = out.baseAddress else { return }
            var index = 0
            while index < out.count {
                values[index] *= scale
                index += 1
            }
        }
    }
}

/// Decides from the app's switches and states whether the bed may play.
enum MusicSwitch {
    /// Everything the bed depends on; each value is true when it lets the bed play.
    struct Inputs: Equatable {
        var soundOn, musicOn, voiceOverOff, otherAudioSilent, appActive, routeOpen, awake, memoryOK,
            notFrozen, enabled, placeEntered: Bool
    }

    /// True only when all eleven are true.
    static func bedWanted(_ inputs: Inputs) -> Bool {
        inputs.soundOn && inputs.musicOn && inputs.voiceOverOff && inputs.otherAudioSilent && inputs.appActive
            && inputs.routeOpen && inputs.awake && inputs.memoryOK && inputs.notFrozen && inputs.enabled
            && inputs.placeEntered
    }
}
