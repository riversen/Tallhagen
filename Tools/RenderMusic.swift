import Foundation

// Renders Tallhagen's music and count notes (Tallhagen/GardenScore.swift, NumberTones.swift) to
// 16-bit WAV files for listening, and measures them: the nine looping stems, a minute of every
// mix, every count note, the guides' cells and tunes, and a few files made for one question each
// (are the two count voices told apart, is the chime a different thing from a count, does the
// ten note stand out over the bed). The files play at the app's own quiet level. It prints the
// level of every file and, at the end, the level contract row by row with PASS or FAIL, the two
// loudness levers at the tops of their ranges, and the memory that the samples take.
// Not part of any Xcode target. On a Mac:
//   swiftc -O Tallhagen/MathLogic.swift Tallhagen/GameSessions.swift Tallhagen/SoundRecipes.swift \
//     Tallhagen/NumberTones.swift Tallhagen/GardenMoments.swift Tallhagen/GardenScore.swift \
//     Tools/RenderMusic.swift -o /tmp/rendermusic
//   /tmp/rendermusic ~/Desktop/Tallhagen-music
// The output folder must lie outside the project folder: the app ships no sound file, and none
// may end up beside its sources.

@main
struct RenderMusic {
    /// The loudest sample the bed may reach on the home screen, the level chooser and the map: -24 dBFS.
    static let bedCeiling: Float = 0.0631
    /// The length of a mix excerpt in frames: one minute.
    static let excerptFrames = Int(60 * GardenScale.sampleRate)
    /// One window of the level contract: a thirty-second note.
    static let window = 1_875

    static var folder = URL(fileURLWithPath: "/")
    static var failures = 0
    static var missing: [String] = []
    static var written = 0

    static func main() throws {
        let arguments = CommandLine.arguments
        // An empty argument (a shell variable that was never set) would mean the folder the tool is run from.
        guard arguments.count == 2, !arguments[1].trimmingCharacters(in: .whitespaces).isEmpty else {
            print("Usage: rendermusic <output folder outside the project>")
            exit(2)
        }
        folder = resolved(URL(fileURLWithPath: (arguments[1] as NSString).expandingTildeInPath, isDirectory: true))
        if let project = projectFolder(holding: folder) {
            print("Refused: \(folder.path) lies inside the project folder \(project.path). Choose a folder outside it.")
            exit(2)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let bed = try renderStems()
        try renderMixes(bed)
        let bank = ToneBank.render()
        try renderCountNotes(bank)
        let planPeak = try renderPlans(bank, bed)
        let phrases = try renderPhrases()
        printVoiceDifference()
        printChimePartials()
        printContract(bed, planPeak: planPeak, phrasePeak: phrases.peak, phraseRMS: phrases.rms)
        printLeverTops(bed)
        printMemory(bank, phraseBytes: phrases.bytes)

        print("")
        print("Wrote \(written) files to \(folder.path)")
        if !missing.isEmpty { print("NOT RENDERED (no samples): \(missing.joined(separator: ", "))") }
        print(failures == 0 && missing.isEmpty ? "Every row: PASS" : "FAIL: \(failures) rows failed, \(missing.count) files missing")
        exit(failures == 0 && missing.isEmpty ? 0 : 1)
    }

    // MARK: The output folder

    /// The path with its symbolic links resolved, also when the folder itself does not exist yet.
    static func resolved(_ url: URL) -> URL {
        var existing = url.standardizedFileURL
        var rest: [String] = []
        while !FileManager.default.fileExists(atPath: existing.path) && existing.pathComponents.count > 1 {
            rest.insert(existing.lastPathComponent, at: 0)
            existing = existing.deletingLastPathComponent()
        }
        return rest.reduce(existing.resolvingSymlinksInPath()) { $0.appendingPathComponent($1, isDirectory: true) }
    }

    /// What marks a folder as the project's: the Xcode project, or the source file whose music this tool renders.
    static let projectMarkers = ["Tallhagen.xcodeproj", "Tallhagen/GardenScore.swift"]

    /// The project folder that holds `url`, or nil when it lies outside every project: any folder on the way up
    /// that holds one of the project's markers, and the folder this tool was compiled from.
    ///
    /// The second is known only when the compiler was given the full path of this file. Compiled as the lines
    /// at the top of this file do it, with a path from the project folder, `#filePath` is that relative path,
    /// and reading it from wherever the tool is run would name the current folder as the project: the tool
    /// would then refuse every folder below the one it is run from. A relative path is therefore not used.
    static func projectFolder(holding url: URL) -> URL? {
        let source = #filePath
        let home = source.hasPrefix("/")
            ? resolved(URL(fileURLWithPath: source).deletingLastPathComponent().deletingLastPathComponent()) : nil
        var candidate = url
        while true {
            if let home, candidate.pathComponents == home.pathComponents { return home }
            if projectMarkers.contains(where: { FileManager.default.fileExists(atPath: candidate.appendingPathComponent($0).path) }) {
                return candidate
            }
            guard candidate.pathComponents.count > 1 else { return nil }
            candidate = candidate.deletingLastPathComponent()
        }
    }

    // MARK: Files and their levels

    static func dB(_ value: Double) -> String {
        value > 0 ? String(format: "%6.1f", 20 * log10(value)) : "  -inf"
    }

    static func peak(_ samples: [Float]) -> Float {
        var loudest: Float = 0
        for sample in samples where abs(sample) > loudest { loudest = abs(sample) }
        return loudest
    }

    static func rms(_ samples: [Float]) -> Double {
        guard !samples.isEmpty else { return 0 }
        var squares = 0.0
        for sample in samples { squares += Double(sample) * Double(sample) }
        return (squares / Double(samples.count)).squareRoot()
    }

    /// The shares of the energy at or above 5 kHz and below 300 Hz. The measures of `ToneRecipes` read their
    /// samples at 22,050 Hz, so for a file at another rate the corners are moved by the ratio of the rates.
    static func shares(_ samples: [Float], rate: Double) -> (high: Double, low: Double) {
        let scale = GardenScale.sampleRate / rate
        return (ToneRecipes.energyShare(samples, above: 5_000 * scale), ToneRecipes.energyShare(samples, below: 300 * scale))
    }

    /// The width of the column of file names.
    static let nameWidth = 44

    /// The columns that every row begins with: seconds, peak and RMS in dBFS, and the two shares of the energy.
    static func levels(_ samples: [Float], rate: Double = GardenScale.sampleRate) -> String {
        let share = shares(samples, rate: rate)
        return String(format: " %7.3f      %@     %@  %7.4f %%  %6.2f %%", Double(samples.count) / rate,
                      dB(Double(peak(samples))), dB(rms(samples)), 100 * share.high, 100 * share.low)
    }

    static func header(_ title: String, columns: String = "") {
        print("")
        print("== \(title)")
        print("file".padding(toLength: nameWidth, withPad: " ", startingAt: 0) + " seconds   peak dBFS   RMS dBFS   >=5 kHz   <300 Hz\(columns)")
    }

    /// Writes one file and prints its row: name, seconds, peak and RMS in dBFS, the share of the energy at or
    /// above 5 kHz and below 300 Hz, and whatever `extra` adds. Nothing is written for a sound without samples.
    static func write(_ name: String, _ samples: [Float], rate: Double = GardenScale.sampleRate, extra: String = "") throws {
        guard !samples.isEmpty else {
            missing.append(name)
            print(name.padding(toLength: nameWidth, withPad: " ", startingAt: 0) + "  NOT RENDERED (no samples)")
            return
        }
        try wav(samples, rate: rate).write(to: folder.appendingPathComponent(name))
        written += 1
        print(name.padding(toLength: nameWidth, withPad: " ", startingAt: 0) + levels(samples, rate: rate) + extra)
    }

    /// Mono 16-bit PCM WAV data.
    static func wav(_ samples: [Float], rate: Double) -> Data {
        let rate = UInt32(rate)
        var data = Data()
        data.reserveCapacity(44 + samples.count * 2)
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        let payload = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); append(36 + payload)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); append(UInt32(16))
        append(UInt16(1)); append(UInt16(1)); append(rate); append(rate * 2)
        append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(payload)
        for sample in samples {
            append(Int16((max(-1, min(1, sample)) * Float(Int16.max)).rounded()))
        }
        return data
    }

    /// Lays sounds into one buffer, each at its time in seconds, and returns it as long as its last sound rings.
    static func sequence(_ parts: [(at: Double, samples: [Float])], rate: Double = GardenScale.sampleRate) -> [Float] {
        let length = parts.map { Int(($0.at * rate).rounded()) + $0.samples.count }.max() ?? 0
        var result = [Float](repeating: 0, count: length)
        for part in parts {
            let start = Int((part.at * rate).rounded())
            for (index, sample) in part.samples.enumerated() { result[start + index] += sample }
        }
        return result
    }

    /// Doubles the sample rate of 22,050 Hz material, so that it can share a file with a cue at 44,100 Hz:
    /// every second sample is the original, the ones between are interpolated with a short windowed sinc.
    static func doubled(_ samples: [Float]) -> [Float] {
        let taps = 8
        var weights = (0..<taps).map { tap -> Double in
            let x = Double(tap) + 0.5
            return sin(.pi * x) / (.pi * x) * (0.5 + 0.5 * cos(.pi * x / Double(taps)))
        }
        let total = 2 * weights.reduce(0, +)
        weights = weights.map { $0 / total }
        var result = [Float](repeating: 0, count: samples.count * 2)
        for index in samples.indices {
            result[2 * index] = samples[index]
            var between = 0.0
            for tap in 0..<taps {
                let before = index - tap, after = index + 1 + tap
                between += weights[tap] * (Double(before >= 0 ? samples[before] : 0) + Double(after < samples.count ? samples[after] : 0))
            }
            result[2 * index + 1] = Float(between)
        }
        return result
    }

    // MARK: The stems

    /// One rendered stem with what the mixes need of it.
    struct Stem {
        var samples: [Float] = []
        var slots: [Float] = []       // the largest magnitude in each window of 1,875 frames
        var rms = 0.0

        init() {}

        init(_ samples: [Float]) {
            self.samples = samples
            slots = samples.withUnsafeBufferPointer { StemRenderer.slotPeaks($0, window: RenderMusic.window) }
            rms = RenderMusic.rms(samples)
        }
    }

    /// The nine stems.
    struct Bed {
        var shared: [StemRole: Stem] = [:]
        var leads: [GardenSong: Stem] = [:]

        /// The five stems that sound with a lead, in the order of `StemRole`.
        func stems(_ lead: GardenSong) -> [Stem] {
            StemRole.allCases.map { ($0 == .lead ? leads[lead] : shared[$0]) ?? Stem() }
        }
    }

    static func renderStems() throws -> Bed {
        var bed = Bed()
        header("The nine stems", columns: "   seam step   largest inner step   render ms")
        var list: [(name: String, role: StemRole, song: GardenSong)] =
            [("stem-ground.wav", .ground, .home), ("stem-pulse.wav", .pulse, .home), ("stem-answer.wav", .answer, .home), ("stem-air.wav", .air, .home)]
        list += GardenSong.allCases.map { ("stem-lead-\($0.rawValue).wav", .lead, $0) }
        for stem in list {
            let started = Date()
            let samples = StemRenderer.render(stem.role, lead: stem.song)
            let seconds = Date().timeIntervalSince(started)
            var inner: Float = 0
            for index in 1..<samples.count { inner = max(inner, abs(samples[index] - samples[index - 1])) }
            let seam = abs((samples.first ?? 0) - (samples.last ?? 0))
            try write(stem.name, samples, extra: String(format: "   %.5f      %.5f            %7.1f   %@", seam, inner, seconds * 1_000,
                                                        verdict(seam <= inner)))
            if stem.role == .lead { bed.leads[stem.song] = Stem(samples) } else { bed.shared[stem.role] = Stem(samples) }
        }
        return bed
    }

    // MARK: The mixes

    /// What a mix was measured at over the whole cycle of 240 bars, after which every stem is back at its start.
    struct MixLevel {
        var bound: Float = 0          // the largest sum over the stems of gain x the stem's peak in a window
        var hotWindows = 0            // windows whose bound lies above the bed's ceiling
        var peak: Float = 0           // the loudest sample of the mix itself
        var rms = 0.0                 // the RMS of the mix itself
        var rmsSum = 0.0              // the sum over the stems of gain x RMS
    }

    static func level(of volume: [Float], stems: [Stem]) -> MixLevel {
        var result = MixLevel()
        let sounding = stems.indices.filter { volume[$0] != 0 && !stems[$0].samples.isEmpty }
        guard !sounding.isEmpty else { return result }
        // The stems are 384, 512 and 640 windows long: they meet again after 7,680 windows.
        var cycle = 1
        for index in sounding {
            var common = cycle, rest = stems[index].slots.count
            while rest != 0 { (common, rest) = (rest, common % rest) }
            cycle = cycle / common * stems[index].slots.count
        }
        var squares = 0.0
        var mix = [Float](repeating: 0, count: window)
        for slot in 0..<cycle {
            var bound: Float = 0
            for frame in mix.indices { mix[frame] = 0 }
            for index in sounding {
                let place = slot % stems[index].slots.count
                bound += volume[index] * stems[index].slots[place]
                stems[index].samples.withUnsafeBufferPointer { source in
                    for frame in 0..<window { mix[frame] += volume[index] * source[place * window + frame] }
                }
            }
            result.bound = max(result.bound, bound)
            if bound > bedCeiling { result.hotWindows += 1 }
            for sample in mix {
                result.peak = max(result.peak, abs(sample))
                squares += Double(sample) * Double(sample)
            }
        }
        result.rms = (squares / Double(cycle * window)).squareRoot()
        for index in sounding { result.rmsSum += Double(volume[index]) * stems[index].rms }
        return result
    }

    /// The opening of a mix, a minute unless `frames` says otherwise: every stem from its first bar, looping.
    static func excerpt(of volume: [Float], stems: [Stem], frames: Int = excerptFrames) -> [Float] {
        var result = [Float](repeating: 0, count: frames)
        for (index, stem) in stems.enumerated() where volume[index] != 0 && !stem.samples.isEmpty {
            for frame in 0..<frames { result[frame] += volume[index] * stem.samples[frame % stem.samples.count] }
        }
        return result
    }

    /// One row of the mix table to render and print.
    struct MixRow {
        var name: String
        var place: MusicPlace
        var lead: GardenSong = .home
        var resting = false, dozing = false, phrase = false
    }

    /// The rows of the mix table, each mix once: lead and counter-line are silent in a task, on the card, while
    /// the lead rests and under a phrase, so those rows are the same for every lead.
    static let mixRows: [MixRow] = {
        var rows = [MixRow(name: "home", place: .home), MixRow(name: "chooser", place: .chooser)]
        for song in GardenSong.allCases where song != .home {
            rows.append(MixRow(name: "map-\(song.rawValue)", place: .map(song), lead: song))
        }
        rows.append(MixRow(name: "home-resting", place: .home, resting: true))
        rows.append(MixRow(name: "map-resting", place: .map(.snail), lead: .snail, resting: true))
        rows.append(MixRow(name: "home-dozing", place: .home, dozing: true))
        rows.append(MixRow(name: "home-under-a-phrase", place: .home, phrase: true))
        rows += taskRows
        rows.append(MixRow(name: "card", place: .card))
        return rows
    }()

    /// The task rows and the ending, which is where the pad's lever acts.
    static let taskRows: [MixRow] = [
        MixRow(name: "task-fresh", place: .task(.fresh, leaves: 0)),
        MixRow(name: "task-fresh-1-leaf", place: .task(.fresh, leaves: 1)),
        MixRow(name: "task-fresh-2-leaves", place: .task(.fresh, leaves: 2)),
        MixRow(name: "task-fresh-3-leaves", place: .task(.fresh, leaves: 3)),
        MixRow(name: "task-working", place: .task(.working, leaves: 0)),
        MixRow(name: "task-working-2-leaves", place: .task(.working, leaves: 2)),
        MixRow(name: "task-working-3-leaves", place: .task(.working, leaves: 3)),
        MixRow(name: "task-solved", place: .task(.solved, leaves: 0)),
        MixRow(name: "task-solved-under-a-phrase", place: .task(.solved, leaves: 0), phrase: true),
        MixRow(name: "ending", place: .ending),
    ]

    static func renderMixes(_ bed: Bed) throws {
        let columns = "   slot bound       windows above   true peak        cycle RMS   sum gain x RMS      ducked"
        /// Measures one row and prints it; writes its first minute as a file unless `file` is false.
        func render(_ row: MixRow, suffix: String = "", bedTrim: Float = MixTable.bedTrim, taskGround: Float = MixTable.taskGround,
                    gain: Float = 1, file: Bool = true) throws {
            let mix = MixTable.mix(for: row.place, resting: row.resting, dozing: row.dozing, phrase: row.phrase,
                                   bedTrim: bedTrim, taskGround: taskGround)
            let volume = StemRole.allCases.map { mix[$0] * gain }
            let stems = bed.stems(row.lead)
            let measured = level(of: volume, stems: stems)
            // The last column is the row's loudness under speech; a row that is ducked already has none.
            let extra = String(format: "   %.4f (%@)   %5d        %.4f (%@)   %@    %.5f (%@)   %@", measured.bound, dB(Double(measured.bound)),
                               measured.hotWindows, measured.peak, dB(Double(measured.peak)), dB(measured.rms), measured.rmsSum,
                               dB(measured.rmsSum), gain == 1 ? dB(measured.rmsSum * Double(Ducking.duckedGain)) : "     -")
            let name = "mix-\(row.name)\(suffix).wav"
            let opening = excerpt(of: volume, stems: stems)
            if file {
                try write(name, opening, extra: extra)
            } else {
                print("(\(row.name)\(suffix))".padding(toLength: nameWidth, withPad: " ", startingAt: 0) + levels(opening) + extra)
            }
        }
        header("One minute of every mix, as shipped (bedTrim \(MixTable.bedTrim), taskGround \(MixTable.taskGround))", columns: columns)
        for row in mixRows { try render(row) }
        try render(MixRow(name: "home", place: .home), suffix: "-ducked", gain: Ducking.duckedGain)
        header("The task rows with the pad raised (taskGround 1.7)", columns: columns)
        for row in taskRows { try render(row, suffix: "-pad-1.7", taskGround: 1.7) }
        header("Every mix with the trim at its top (bedTrim 1.0); measured only, no files", columns: columns)
        for row in mixRows { try render(row, suffix: ", trim 1.0", bedTrim: 1.0, file: false) }
    }

    // MARK: The count notes

    static let placeNames = ["C5", "D5", "E5", "G5", "A5", "C6", "D6", "E6", "G6", "A6"]

    static func renderCountNotes(_ bank: ToneBank) throws {
        header("Every count note, at its level")
        for second in [false, true] {
            for short in [false, true] {
                for place in 1...10 {
                    let name = String(format: "count-%@-%02d-%@%@.wav", second ? "swell" : "wood", place, placeNames[place - 1],
                                      short ? "-short" : "")
                    try write(name, bank.samples(for: .unit(tone: 9 + place, second: second, short: short)))
                }
            }
        }
        try write("count-ten.wav", bank.samples(for: .ten(marker: false)))
        try write("count-hundred.wav", bank.samples(for: .hundred(marker: false)))
        try write("count-thousand.wav", bank.samples(for: .thousand(marker: false)))
        header("The two count voices in turn at one pitch: voice 1, voice 2, voice 1, voice 2")
        for (name, tone) in [("pair-C5.wav", 10), ("pair-C6.wav", 15)] {
            let first = bank.samples(for: .unit(tone: tone, second: false, short: false))
            let second = bank.samples(for: .unit(tone: tone, second: true, short: false))
            try write(name, first.isEmpty || second.isEmpty ? [] : sequence([(0, first), (0.8, second), (1.6, first), (2.4, second)]))
        }
    }

    // MARK: Plans and comparisons

    /// Renders the example plans and the files that put two sounds side by side. Returns the loudest sample of
    /// any mixed plan.
    static func renderPlans(_ bank: ToneBank, _ bed: Bed) throws -> Float {
        let plans: [(name: String, plan: TonePlan)] = [
            ("plan-strum-3.wav", .strum(base: 0, adding: 3)),
            ("plan-strum-8-across-ten.wav", .strum(base: 7, adding: 8)),
            ("plan-count-3-plus-4.wav", .countAlong([CountTrack(id: "example", segments: [3, 4])], columns: 5)),
            ("plan-count-14.wav", .countAlong([CountTrack(id: "example", segments: [8, 6])], columns: 5)),
            ("plan-count-40.wav", .countAlong([CountTrack(id: "example", segments: [40])], columns: 5)),
            ("plan-count-60-plus-40.wav", .countAlong([CountTrack(id: "example", segments: [60, 40])], columns: 10)),
            ("plan-count-on-13-by-7.wav", .countAlong([CountTrack(id: "example", segments: [13, 7], startLit: 13)], columns: 5)),
            ("plan-blocks-347.wav", .blocks(ones: 7, tens: 4, hundreds: 3, thousands: 0)),
            ("plan-carry.wav", .blockAdded(power: 0, countAfter: 10, carries: 1)),
            ("plan-borrow.wav", .borrow(from: 1)),
            ("plan-mirrored-card.wav", .card(5)),
            ("plan-cancelling-pair.wav", .cancel(4)),
            ("plan-equal-parts.wav", .equalParts(part: 4, count: 3)),
            ("plan-bud.wav", .budOpened(cards: [5, 2])),
            ("plan-garden-347.wav", .total(hundreds: 3, tens: 4, ones: 7)),
            ("plan-bars-joined.wav", .barsJoined(target: 3, moved: 4)),
            ("plan-bar-cut.wav", .barCut(bottom: 4, top: 3)),
        ]
        var loudest: Float = 0
        header("Example plans", columns: "   events   sounded / shown units")
        for example in plans {
            let samples = example.plan.mixed(with: bank)
            loudest = max(loudest, peak(samples))
            try write(example.name, samples, extra: String(format: "   %4d     %d / %d", example.plan.eventCount,
                                                           example.plan.soundedUnits, example.plan.visualUnits))
        }

        header("Side by side")
        let ten = bank.samples(for: .ten(marker: false))
        // A ten note over the bed of a task in which the child has started: does the low wooden C stand out?
        let working = MixTable.mix(for: .task(.working, leaves: 0))
        let bedOfTask = excerpt(of: StemRole.allCases.map { working[$0] }, stems: bed.stems(.home), frames: Int(9 * GardenScale.sampleRate))
        try write("ten-then-bed.wav", ten.isEmpty ? [] : sequence([(0, bedOfTask), (2.0, ten), (5.5, ten)]))
        // The cues are rendered at 44,100 Hz; what joins them in one file is brought to their rate.
        let cueRate = SoundRecipes.sampleRate
        let chime = SoundRecipes.samples(for: .chime)
        let strum = TonePlan.strum(base: 0, adding: 3).mixed(with: bank)
        let afterChime = Double(chime.count) / cueRate + 0.5
        try write("chime-then-strum3.wav", strum.isEmpty ? [] : sequence([(0, chime), (afterChime, doubled(strum))], rate: cueRate),
                  rate: cueRate)
        let isBell = SoundRecipes.chimeIsBell
        SoundRecipes.chimeIsBell = false
        let woodenChime = SoundRecipes.samples(for: .chime)
        SoundRecipes.chimeIsBell = true
        let bellChime = SoundRecipes.samples(for: .chime)
        SoundRecipes.chimeIsBell = isBell
        try write("chime-wood-then-bell.wav", sequence([(0, woodenChime), (Double(woodenChime.count) / cueRate + 0.5, bellChime)], rate: cueRate),
                  rate: cueRate)
        let knock = SoundRecipes.samples(for: .knock)
        let afterKnock = Double(knock.count) / cueRate + 0.5
        try write("knock-then-ten.wav", ten.isEmpty ? [] : sequence([(0, knock), (afterKnock, doubled(ten))], rate: cueRate), rate: cueRate)
        return loudest
    }

    // MARK: The guides' phrases

    static func renderPhrases() throws -> (peak: Float, rms: Double, bytes: [GardenSong: Int]) {
        var loudest: Float = 0, fullest = 0.0
        var bytes: [GardenSong: Int] = [:]
        header("Each guide's four cells and its tune with the final chord", columns: "   bob onsets")
        for song in GardenSong.allCases where song != .home {
            for phrase in (1...4).map({ GuidePhrase.cell(song, index: $0) }) + [.tune(song)] {
                let samples = phrase.rendered()
                let name: String
                if case .cell(_, let index) = phrase {
                    name = "guide-\(song.rawValue)-cell-\(index).wav"
                } else {
                    name = "guide-\(song.rawValue)-tune.wav"
                }
                try write(name, samples, extra: "   " + phrase.onsets.map { String(format: "%.2f", $0) }.joined(separator: " "))
                loudest = max(loudest, peak(samples))
                fullest = max(fullest, rms(samples))
                bytes[song, default: 0] += samples.count * MemoryLayout<Float>.size
            }
        }
        // The chord that closes every tune, alone.
        let chord = sequence(Songbook.finalChord.enumerated().map { index, tone in
            (Double(index) * Songbook.finalChordRoll, ToneRecipes.note(Songbook.finalChordVoice, tone: tone).map { $0 * Songbook.finalChordPeak })
        })
        try write("final-chord.wav", chord)
        return (loudest, fullest, bytes)
    }

    // MARK: Measures of the voices

    static func verdict(_ passed: Bool) -> String {
        if !passed { failures += 1 }
        return passed ? "PASS" : "FAIL"
    }

    /// The two count voices must be told apart at every place: by how fast they begin and by how bright they are.
    static func printVoiceDifference() {
        print("")
        print("== The two count voices at every place (wood must begin at once, swell softly and brighter)")
        print("place   note    variant   onset share wood / swell   loudest after ms wood / swell   brightness swell : wood")
        for short in [false, true] {
            for place in 1...10 {
                let wood = ToneRecipes.note(.wood, tone: 9 + place, short: short)
                let swell = ToneRecipes.note(.swell, tone: 9 + place, short: short)
                let woodOnset = ToneRecipes.onsetShare(wood), swellOnset = ToneRecipes.onsetShare(swell)
                let woodPeak = ToneRecipes.peakTime(wood) * 1_000, swellPeak = ToneRecipes.peakTime(swell) * 1_000
                let brighter = ToneRecipes.brightness(swell) / max(ToneRecipes.brightness(wood), 1e-12)
                let passed = woodOnset >= 0.20 && swellOnset <= 0.05 && woodPeak <= 10 && swellPeak >= 30 && brighter >= 1.5
                print(String(format: "%5d   %@      %@   %.3f / %.3f              %5.1f / %5.1f                %.2f                     %@",
                             place, placeNames[place - 1], short ? "short  " : "ringing", woodOnset, swellOnset, woodPeak, swellPeak, brighter, verdict(passed)))
            }
        }
    }

    /// The chime must not be count voice 1: a bell has a partial at 2.76 times its pitch and none at twice it,
    /// a wooden count note the other way round.
    static func printChimePartials() {
        print("")
        print("== The chime against count voice 1 (\(SoundRecipes.chimeIsBell ? "the bell chime" : "the wooden chime of version 13"))")
        print("pitch Hz    chime: level at 2.76 f : at 2 f     wood note, ringing and short: level at 2 f : at 2.76 f")
        let chime = SoundRecipes.samples(for: .chime)
        for pitch in SoundRecipes.tonalFundamentals(for: .chime) {
            let bell = ToneRecipes.level(of: chime, at: 2.76 * pitch, sampleRate: SoundRecipes.sampleRate)
                / max(ToneRecipes.level(of: chime, at: 2 * pitch, sampleRate: SoundRecipes.sampleRate), 1e-12)
            var wooden: [Double] = []
            if let tone = GardenScale.tones.first(where: { abs(GardenScale.hertz($0) - pitch) < 0.5 }) {
                for short in [false, true] {
                    let note = ToneRecipes.note(.wood, tone: tone, short: short)
                    wooden.append(ToneRecipes.level(of: note, at: 2 * pitch, sampleRate: GardenScale.sampleRate)
                                  / max(ToneRecipes.level(of: note, at: 2.76 * pitch, sampleRate: GardenScale.sampleRate), 1e-12))
                }
            }
            let passed = (SoundRecipes.chimeIsBell ? bell >= 10 : bell <= 0.1) && wooden.count == 2 && wooden.allSatisfy { $0 >= 10 }
            print(String(format: "%8.3f    %10.1f                           %@                          %@", pitch, bell,
                         wooden.map { String(format: "%.0f", $0) }.joined(separator: ", "), verdict(passed)))
        }
    }

    // MARK: The level contract

    /// The worst of every row of the mix table at one setting of the two levers: every place, with and without
    /// resting, dozing and a phrase, with 0 to 4 leaves, for every lead.
    struct Worst {
        var fullPeak: Float = 0       // home, chooser, map and card: the mix's own peak
        var fullBound: Float = 0      // the same rows: the slot bound
        var taskBound: Float = 0      // task rows and the ending
        var phraseBound: Float = 0    // every row while a phrase sounds
        var rmsSum = 0.0
    }

    static func worst(_ bed: Bed, bedTrim: Float, taskGround: Float) -> Worst {
        var result = Worst()
        var measured: [[Float]: MixLevel] = [:]
        for song in GardenSong.allCases {
            var places: [MusicPlace] = [.home, .chooser, .map(song), .card, .ending]
            for phase in [TaskPhase.fresh, .working, .solved] {
                for leaves in 0...4 { places.append(.task(phase, leaves: leaves)) }
            }
            for place in places {
                for flags in 0..<8 {
                    let phrase = flags & 4 != 0
                    let mix = MixTable.mix(for: place, resting: flags & 1 != 0, dozing: flags & 2 != 0, phrase: phrase,
                                           bedTrim: bedTrim, taskGround: taskGround)
                    let lead = MixTable.lead(for: place, current: song)
                    let volume = StemRole.allCases.map { mix[$0] }
                    let key = volume + [mix[.lead] == 0 ? -1 : Float(GardenSong.allCases.firstIndex(of: lead) ?? 0)]
                    let level = measured[key] ?? self.level(of: volume, stems: bed.stems(lead))
                    measured[key] = level
                    result.rmsSum = max(result.rmsSum, level.rmsSum)
                    if phrase {
                        result.phraseBound = max(result.phraseBound, level.bound)
                    } else if case .task = place {
                        result.taskBound = max(result.taskBound, level.bound)
                    } else if place == .ending {
                        result.taskBound = max(result.taskBound, level.bound)
                    } else {
                        result.fullPeak = max(result.fullPeak, level.peak)
                        result.fullBound = max(result.fullBound, level.bound)
                    }
                }
            }
        }
        return result
    }

    static func row(_ what: String, _ value: Double, _ bound: Double, note: String = "") {
        print(what.padding(toLength: 74, withPad: " ", startingAt: 0)
              + String(format: " %.4f (%@ dBFS)   at most %.4f (%@ dBFS)   %@%@", value, dB(value), bound, dB(bound),
                       verdict(value <= bound + 0.0000005), note.isEmpty ? "" : "   " + note))
    }

    static func printContract(_ bed: Bed, planPeak: Float, phrasePeak: Float, phraseRMS: Double) {
        print("")
        print("== The level contract, as shipped (bedTrim \(MixTable.bedTrim), taskGround \(MixTable.taskGround)); linear sample values, full scale 1")
        let shipped = worst(bed, bedTrim: MixTable.bedTrim, taskGround: MixTable.taskGround)
        var cuePeak: Float = 0
        for cue in SoundCue.allCases {
            for variant in 0..<cue.variants { cuePeak = max(cuePeak, peak(SoundRecipes.samples(for: cue, variant: variant))) }
        }
        let together = Double(max(SoundCue.applause.peak + SoundCue.star.peak, SoundCue.chime.peak + SoundCue.applause.peak))
        let plan = Double(TonePlan.ceiling), music = Double(bedCeiling), ducked = Double(Ducking.duckedGain)
        row("One cue (the loudest of all cues as rendered)", Double(cuePeak), 0.0795)
        row("Two cues that may coincide (applause with a star, chime with applause)", together, 0.120)
        row("One tone plan: its ceiling", plan, 0.0631)
        row("One tone plan: the loudest example plan as mixed", Double(planPeak), plan)
        row("The bed at home, on the chooser, the map and the card: its peak", Double(shipped.fullPeak), music,
            note: String(format: "slot bound %.4f", shipped.fullBound))
        row("The bed in a task and at the ending: slot bound", Double(shipped.taskBound), Double(MixTable.taskCeiling))
        row("The bed while a guide's phrase sounds, plus the phrase's ceiling", Double(shipped.phraseBound + GuidePhrase.ceiling), music,
            note: String(format: "%.4f + %.4f", shipped.phraseBound, GuidePhrase.ceiling))
        row("A guide's phrase: the loudest as rendered", Double(phrasePeak), 0.0300)
        row("A guide's phrase: the largest RMS as rendered", phraseRMS, 0.0126)
        row("The bed, RMS: sum over the stems of gain x RMS", shipped.rmsSum, 0.0200)
        row("The bed while the app speaks: that sum x \(Ducking.duckedGain)", shipped.rmsSum * ducked, 0.0050)
        row("Music and count notes while a task is open", Double(MixTable.taskCeiling) + plan, 0.1031)
        row("Music and count notes anywhere else", music + plan, 0.1262)
        row("Everything but the voice, all peaks at once", music + plan + together, 0.2462)
        row("The same under the voice (no count note, the bed ducked)", ducked * music + together, 0.1301)
    }

    static func printLeverTops(_ bed: Bed) {
        print("")
        print("== The two loudness levers at the tops of their ranges")
        let tops: [(name: String, bedTrim: Float, taskGround: Float)] =
            [("taskGround 1.7 (bedTrim 0.80)", 0.80, 1.7), ("bedTrim 1.0 (taskGround 1.0)", 1.0, 1.0)]
        for (name, bedTrim, taskGround) in tops {
            let top = worst(bed, bedTrim: bedTrim, taskGround: taskGround)
            print(name)
            row("  the bed at home, on the chooser, the map and the card: its peak", Double(top.fullPeak), Double(bedCeiling),
                note: String(format: "slot bound %.4f", top.fullBound))
            row("  the bed in a task and at the ending: slot bound", Double(top.taskBound), Double(MixTable.taskCeiling))
            row("  the bed while a phrase sounds, plus the phrase's ceiling", Double(top.phraseBound + GuidePhrase.ceiling), Double(bedCeiling),
                note: String(format: "%.4f + %.4f", top.phraseBound, GuidePhrase.ceiling))
            row("  the bed, RMS: sum over the stems of gain x RMS", top.rmsSum, 0.0200)
            row("  the bed while the app speaks", top.rmsSum * Double(Ducking.duckedGain), 0.0050)
        }
    }

    // MARK: Memory

    static func printMemory(_ bank: ToneBank, phraseBytes: [GardenSong: Int]) {
        print("")
        print("== Memory: 32-bit mono samples at 22,050 Hz (the cues at 44,100 Hz)")
        print("item                                                              frames        bytes")
        func line(_ item: String, _ bytes: Int) {
            print(item.padding(toLength: 62, withPad: " ", startingAt: 0) + String(format: " %10d   %10d", bytes / 4, bytes))
        }
        let short = 3 * StemRole.ground.frames * 4, answer = StemRole.answer.frames * 4, lead = StemRole.lead.frames * 4
        let bed = short + answer + lead
        line("ground, pulse, air (12 bars each)", short)
        line("answer (20 bars)", answer)
        line("one lead (16 bars)", lead)
        line("the bed", bed)
        line("the tone bank", bank.byteCount)
        for song in GardenSong.allCases where song != .home {
            line("  the \(song.rawValue)'s four cells and tune", phraseBytes[song] ?? 0)
        }
        let cache = 1_500_000
        line("the phrase cache (its budget; one guide's phrases fit)", cache)
        let plans = 2 * Int(5.5 * GardenScale.sampleRate) * 4
        line("two mixed plans while one fades (each at most 5.5 s)", plans)
        var cues = 0
        for cue in SoundCue.allCases {
            for variant in 0..<cue.variants { cues += SoundRecipes.samples(for: cue, variant: variant).count * 4 }
        }
        line("the cues", cues)
        line("most at any instant", bed + bank.byteCount + cache + plans + cues)
        func claim(_ what: String, _ holds: Bool) {
            print(what.padding(toLength: 62, withPad: " ", startingAt: 0) + " " + verdict(holds))
        }
        claim("the bed is 17,280,000 bytes and at most 18,000,000:", bed == 17_280_000 && bed <= 18_000_000)
        claim("the tone bank takes at most 3,000,000 bytes:", bank.byteCount <= 3_000_000)
        claim("every guide's phrases take at most 1,500,000 bytes:", phraseBytes.values.allSatisfy { $0 <= cache })
        claim("everything together takes at most 23,500,000 bytes:", bed + bank.byteCount + cache + plans + cues <= 23_500_000)
    }
}
