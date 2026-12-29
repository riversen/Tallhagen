import Foundation

// The bookkeeping behind the home garden and the living map (version 14): the solved count as
// trees, bushes and flowers, the script of a homecoming, the script of a map replay and where an
// island's stones and its guide stand. Foundation only, so the checks run it with plain swiftc.
//
// Nothing here is stored. Both scripts are made from two values the caller remembers in view
// state (the count or the map progress it last showed) and the stored value of today, so a reward
// can never drift away from `solvedTotal` and `islandStars`.

/// The solved count as the garden shows it: hundreds as trees, tens as bushes and ones as flowers.
///
/// A count made from a solved total has digits of 0 to 9. In the middle of a homecoming a place may
/// hold ten for a moment: ten flowers that stand under their outline before they become a bush, or
/// ten bushes on their way to becoming a tree.
struct GardenCount: Equatable {
    static let maximum = 999
    let hundreds: Int, tens: Int, ones: Int

    /// Clamped to 0 ... 999.
    init(solved: Int) {
        let shown = GardenCount.shown(solved)
        hundreds = shown / 100
        tens = shown / 10 % 10
        ones = shown % 10
    }

    /// A count as it stands at one instant of a homecoming, where a place may hold ten.
    fileprivate init(hundreds: Int, tens: Int, ones: Int) {
        self.hundreds = hundreds
        self.tens = tens
        self.ones = ones
    }

    /// How many plants the picture draws: one per tree, bush and flower.
    var plants: Int { hundreds + tens + ones }

    /// The part of a solved total that the garden has room for.
    fileprivate static func shown(_ solved: Int) -> Int {
        min(max(solved, 0), maximum)
    }
}

/// Where each plant and each digit plate of the garden picture stands, in the picture's own 288 x 164 points.
enum GardenPlotLayout {
    static let width = 288.0, height = 164.0

    /// The three beds, in the order of the digits of a number.
    enum Bed: Int, CaseIterable { case trees, bushes, flowers }

    /// The base of plant `index` (0 ... 9) in a bed, filled like a dot frame: the back row from left to right, then the front row.
    static func base(_ bed: Bed, index: Int) -> (x: Double, y: Double) {
        let rows = rows(of: bed)
        let place = min(max(index, 0), 9)
        return (x: rows.left + rows.pitch * (Double(place % 5) + 0.5), y: place < 5 ? rows.back : rows.front)
    }

    /// The centre of the digit plate under a bed.
    static func plate(_ bed: Bed) -> (x: Double, y: Double) {
        let rows = rows(of: bed)
        return (x: rows.left + rows.pitch * 2.5, y: plateY)
    }

    /// The plates stand in one line under the front rows.
    private static let plateY = 153.0

    /// A bed's left edge, the distance between its five columns and the ground lines of its two rows. The trees
    /// stand furthest back and the flowers furthest forward, so the back rows step down from left to right.
    private static func rows(of bed: Bed) -> (left: Double, pitch: Double, back: Double, front: Double) {
        switch bed {
        case .trees: return (left: 5, pitch: 19, back: 112, front: 140)
        case .bushes: return (left: 106, pitch: 19, back: 116, front: 140)
        case .flowers: return (left: 207, pitch: 15.2, back: 118, front: 140)
        }
    }
}

/// One step of a homecoming: what grows or bundles, when it starts and how long it takes.
struct HomecomingStep: Equatable {
    /// What a step shows.
    ///
    /// - `sprout`: that many flowers push up together in the flower bed.
    /// - `bundleTen`: ten flowers become a bush. The step is two eighths long: for the first half the flowers
    ///   stand under an outline, in the second half they gather into the bush while the ten note sounds.
    /// - `bushes`: that many whole tens arrive as bushes.
    /// - `bundleHundred`: ten bushes become a tree, with the hundred chord.
    /// - `settle`: so much grew that nothing is counted out: the picture changes to the new count in one step.
    enum Kind: Equatable { case sprout(count: Int), bundleTen, bushes(count: Int), bundleHundred, settle }

    let kind: Kind; let start: Double; let length: Double // `start` already contains Juice.arrivalLead
}

/// What grew in the garden since the home screen was last seen, as a replay with its sounds and its sentence.
///
/// The pace follows how much grew, so that a homecoming is never long: up to five new tasks sprout one flower
/// per eighth; up to fifteen come by rows of five; up to sixty finish the ten that was begun, arrive as whole
/// bushes and end with the flowers that are left over; more than that settles in one step. Whenever flowers
/// fill their bed, the ten are bundled into a bush in front of the child, and ten bushes into a tree.
struct HomecomingScript: Equatable {
    /// The counts before and after, as the garden shows them: 0 ... 999.
    let from: Int, to: Int
    let steps: [HomecomingStep]
    /// Every sound of the script, as one plan; its first event sounds at Juice.arrivalLead.
    let plan: TonePlan
    let spokenLine: String?                               // GameCopy.bundleHundred, .bundleTen or nil

    /// When the last step is over, in seconds from the moment the home screen appeared: at most Juice.arrivalLead + 3.41 s.
    var duration: Double {
        guard let last = steps.last else { return 0 }
        return last.start + last.length
    }

    /// How long a sentence waits for the script's sounds: arrivalLead + min(Juice.arrivalCap, last onset after the
    /// lead + 0.25), at most 1.95 s. What is left of a longer script goes on as picture under the voice.
    var narrationDelay: Double {
        var lastOnset = Juice.arrivalLead
        for step in plan.steps {
            for event in step.events where event.offset > lastOnset {
                lastOnset = event.offset
            }
        }
        return Juice.arrivalLead + min(Juice.arrivalCap, lastOnset - Juice.arrivalLead + Pace.breath)
    }

    /// What the picture and its digit plates show at that time.
    ///
    /// A step counts from its start, except a bundle of ten, which counts from the middle of its step: until then
    /// ten flowers stand in their bed and no plate may name a bush that has not been bundled yet.
    func count(at time: Double) -> GardenCount {
        let old = GardenCount(solved: from)
        var hundreds = old.hundreds, tens = old.tens, ones = old.ones
        for step in steps where time >= step.start {
            switch step.kind {
            case .sprout(let count):
                ones += count
            case .bundleTen:
                if time >= step.start + step.length / 2 {
                    ones -= 10
                    tens += 1
                }
            case .bushes(let count):
                tens += count
            case .bundleHundred:
                tens -= 10
                hundreds += 1
            case .settle:
                return GardenCount(solved: to)
            }
        }
        return GardenCount(hundreds: hundreds, tens: tens, ones: ones)
    }

    /// Nil when nothing grew: the count is unchanged or lower, or the garden was full already.
    static func make(from old: Int, to new: Int) -> HomecomingScript? {
        let from = GardenCount.shown(old), to = GardenCount.shown(new)
        guard to > from else { return nil }
        var writer = Writer(count: from)
        switch to - from {
        case ...Pace.singles:
            writer.sprout(to: to, row: 1)
        case ...Pace.rows:
            writer.sprout(to: to, row: 5)
        case ...Pace.tens:
            if from % 10 != 0 { writer.sprout(to: from - from % 10 + 10, row: 5) }
            writer.bushes(to: to - to % 10)
            writer.sprout(to: to, row: 5)
        default:
            writer.settle(to: to)
        }
        return HomecomingScript(
            from: from,
            to: to,
            steps: writer.steps,
            plan: TonePlan(steps: writer.sounds, tracks: [], visualUnits: to - from, isStep: false),
            spokenLine: writer.bundledHundred ? GameCopy.bundleHundred : (writer.bundledTen ? GameCopy.bundleTen : nil)
        )
    }

    /// The figures of the pace.
    private enum Pace {
        /// The largest gain that sprouts one flower per step, that comes by rows of five, and that is still counted out.
        static let singles = 5, rows = 15, tens = 60
        /// The longest distance between the notes of one row of flowers, and the time a whole row's notes may take.
        static let runGap = 0.06, runSpan = 0.25
        /// The distance between the ten notes of bushes that arrive together: a fifth of an eighth.
        static let bushGap = 0.068
        /// The settling step, and the part of it in which its sounds start.
        static let settle = 0.8, settleSpan = 0.6
        /// The pause between the script's last note and a sentence.
        static let breath = 0.25
    }

    /// Writes the steps and their sounds one after the other, from the end of the arrival's lead.
    private struct Writer {
        /// The count that stands in the garden after the steps written so far.
        var count: Int
        var clock = Juice.arrivalLead
        var steps: [HomecomingStep] = []
        var sounds: [CountStep] = []
        var bundledTen = false, bundledHundred = false

        init(count: Int) {
            self.count = count
        }

        /// Flowers push up until the count is `target`, in steps that end on a multiple of `row`. The flowers of
        /// one step sound as a run: the last note rings, the others are short. A full ten is bundled at once.
        mutating func sprout(to target: Int, row: Int) {
            while count < target {
                let next = min(target, (count / row + 1) * row)
                let flowers = next - count
                let gap = flowers > 1 ? min(Pace.runGap, Pace.runSpan / Double(flowers)) : 0
                var events: [ToneEvent] = []
                for index in 0..<flowers {
                    let note = ToneSound.unit(tone: NumberTones.tone(ofDot: count + index), second: false, short: index < flowers - 1)
                    events.append(ToneEvent(offset: clock + Double(index) * gap, sound: note, gain: 1))
                }
                add(.sprout(count: flowers), length: NumberTones.eighth, events: events)
                count = next
                if count % 10 == 0 { bundleTen() }
            }
        }

        /// Whole tens arrive as bushes until the count is `target`, in steps that end on a multiple of fifty, so
        /// that a step never brings more than one row of bushes. Each bush sounds as a ten of its own.
        mutating func bushes(to target: Int) {
            while count < target {
                let next = min(target, (count / 50 + 1) * 50)
                let arriving = (next - count) / 10
                var events: [ToneEvent] = []
                for index in 0..<arriving {
                    events.append(ToneEvent(offset: clock + Double(index) * Pace.bushGap, sound: .ten(marker: false), gain: 1))
                }
                add(.bushes(count: arriving), length: NumberTones.eighth, events: events)
                count = next
                if count % 100 == 0 { bundleHundred() }
            }
        }

        /// The picture changes to `target` in one step. Its sounds are the gain itself from the largest place
        /// down, a hundred chord, a ten note or a place note for each, so that as much is heard as grew.
        mutating func settle(to target: Int) {
            let gain = target - count
            var notes = [ToneSound](repeating: .hundred(marker: false), count: gain / 100)
            notes += [ToneSound](repeating: .ten(marker: false), count: gain / 10 % 10)
            let ones = gain % 10
            for index in 0..<ones {
                notes.append(.unit(tone: NumberTones.tone(ofDot: index), second: false, short: index < ones - 1))
            }
            let gap = notes.count > 1 ? min(Pace.bushGap, Pace.settleSpan / Double(notes.count - 1)) : 0
            var events: [ToneEvent] = []
            for (index, note) in notes.enumerated() {
                events.append(ToneEvent(offset: clock + Double(index) * gap, sound: note, gain: 1))
            }
            add(.settle, length: Pace.settle, events: events)
            count = target
        }

        /// Ten flowers become a bush. The ten note is a marker: every one of the ten flowers has had its own
        /// note, in this homecoming or in an earlier one. Ten bushes then become a tree at once.
        private mutating func bundleTen() {
            let gathering = clock + NumberTones.eighth
            add(.bundleTen, length: 2 * NumberTones.eighth, events: [ToneEvent(offset: gathering, sound: .ten(marker: true), gain: 1)])
            bundledTen = true
            if count % 100 == 0 { bundleHundred() }
        }

        private mutating func bundleHundred() {
            add(.bundleHundred, length: NumberTones.eighth, events: [ToneEvent(offset: clock, sound: .hundred(marker: true), gain: 1)])
            bundledHundred = true
        }

        /// The plan lights nothing: the picture is drawn from the steps, so a step's sounds carry no lit items.
        private mutating func add(_ kind: HomecomingStep.Kind, length: Double, events: [ToneEvent]) {
            steps.append(HomecomingStep(kind: kind, start: clock, length: length))
            sounds.append(CountStep(offset: clock, track: "home.garden", lit: 0, pulse: 0..<0, ring: nil, events: events))
            clock += length
        }
    }
}

/// What was gained on the map since it was last seen, as a replay; every time already contains Juice.arrivalLead.
///
/// The stars of the stone that was played fly home one after the other. When the last has landed and a short
/// pause is over, the padlock of the stone that became open rises, and a finished island comes into bloom; the
/// guide does its trick at its new stop a moment after the padlock.
struct MapReplayScript: Equatable {
    /// One star on its way from its stone to the star total.
    struct StarFlight: Equatable { let nodeID: String; let launch: Double; let landing: Double }

    let flights: [StarFlight]
    let unlockedNodeID: String?, unlockAt: Double?
    /// When the voice names the opened stone: min(unlockAt, arrivalLead + arrivalCap).
    let nameAt: Double?
    let trickIslandID: String?, trickAt: Double?
    let bloomIslandID: String?, bloomAt: Double?
    let duration: Double                                  // at most 5.0 s

    /// Nil: nothing was gained. That is also the answer when any stone has fewer stars than before (a reset).
    static func make(from old: MapProgress, to new: MapProgress, in map: IslandMap) -> MapReplayScript? {
        let nodes = map.nodes
        guard !nodes.contains(where: { new.stars(for: $0) < old.stars(for: $0) }) else { return nil }
        // One stone is played between two visits to the map. Should several have gained stars (a second window
        // played meanwhile), the stone furthest along the path is the one whose stars fly.
        guard let stone = nodes.last(where: { new.stars(for: $0) > old.stars(for: $0) }) else { return nil }

        let gained = new.stars(for: stone) - old.stars(for: stone)
        var flights: [StarFlight] = []
        for index in 0..<gained {
            let launch = Juice.arrivalLead + Pace.firstLaunch + Pace.launchGap * Double(index)
            flights.append(StarFlight(nodeID: stone.id, launch: launch, landing: launch + Pace.flight))
        }
        // At least one star was gained, so there is a last landing.
        let starsEnd = Juice.arrivalLead + Pace.firstLaunch + Pace.launchGap * Double(gained - 1) + Pace.flight
        var end = starsEnd

        // The stone the child is sent to next, if it was still locked at the last visit.
        var unlocked: MapNode?
        if let next = new.nextNode(in: map), !old.isUnlocked(next, in: map) {
            unlocked = next
        }
        let unlockAt = unlocked == nil ? nil : starsEnd + Pace.pause
        if let unlockAt { end = max(end, unlockAt + Pace.padlock) }

        let bloomed = MapStops.finishedIsland(by: stone, before: old, after: new, in: map)
        let bloomAt = bloomed == nil ? nil : starsEnd + Pace.pause
        if let bloomAt { end = max(end, bloomAt + Pace.wave) }

        return MapReplayScript(
            flights: flights,
            unlockedNodeID: unlocked?.id,
            unlockAt: unlockAt,
            nameAt: unlockAt.map { min($0, Juice.arrivalLead + Juice.arrivalCap) },
            trickIslandID: unlocked.flatMap { map.island(containing: $0)?.id },
            trickAt: unlockAt.map { $0 + Pace.pause },
            bloomIslandID: bloomed?.id,
            bloomAt: bloomAt,
            duration: end
        )
    }

    /// The figures of the replay, in seconds.
    private enum Pace {
        /// The first star lifts off this long after the lead; the next ones follow an eighth apart.
        static let firstLaunch = 0.05, launchGap = 0.34
        /// A star's flight, the pause of a sixteenth between two parts, the rising padlock and the grass wave of a finished island.
        static let flight = 0.40, pause = 0.17, padlock = 0.60, wave = 3.0
    }
}

/// Where an island's stones and its guide stand, and whether the island is finished.
enum MapStops {
    // The island's layout numbers live here, so that the map and the checks use the same ones.
    static let islandHeight = 340.0, spanFraction = 0.58
    static let wave: [Double] = [16, -28, 14, -24]
    /// The activity glyph's centre lies 29 pt right of and 27 pt above its stone's centre.
    static let stoneDiameter = 68.0, glyphDiameter = 30.0
    static let guideSize = 46.0, guideLift = 62.0, guideShift = 4.0

    /// The centre of stone `index` of `count` on an island `width` points wide: the stones span `spanFraction` of
    /// the width from 21 % in, on a gentle wave about 58 % of the island's height. A single stone stands in the middle.
    static func stoneCentre(index: Int, count: Int, width: Double) -> (x: Double, y: Double) {
        let x = count > 1 ? width * 0.21 + width * spanFraction * Double(index) / Double(count - 1) : width / 2
        let lift = wave[(index % wave.count + wave.count) % wave.count]
        return (x: x, y: islandHeight * 0.58 + lift)
    }

    /// `guideShift` right of and `guideLift` above the stone.
    static func guideCentre(stone index: Int, count: Int, width: Double) -> (x: Double, y: Double) {
        let stone = stoneCentre(index: index, count: count, width: width)
        return (x: stone.x + guideShift, y: stone.y - guideLift)
    }

    /// The index of the stone the guide stands above, the island's first stone that is open and not complete;
    /// nil: it rests by the sign, as on an island that is not reached yet or is finished.
    static func guideStop(for island: Island, progress: MapProgress, in map: IslandMap) -> Int? {
        island.nodes.firstIndex { progress.isUnlocked($0, in: map) && !progress.isCompleted($0) }
    }

    /// True when every stone of the island has at least one star.
    static func isFinished(_ island: Island, progress: MapProgress) -> Bool {
        !island.nodes.isEmpty && island.nodes.allSatisfy { progress.isCompleted($0) }
    }

    /// The island that `node` completed: the island of the stone, if it was not finished before and is finished after.
    static func finishedIsland(by node: MapNode, before: MapProgress, after: MapProgress, in map: IslandMap) -> Island? {
        guard let island = map.island(containing: node),
              !isFinished(island, progress: before), isFinished(island, progress: after) else { return nil }
        return island
    }
}

// The sentences of the garden and of a finished island.
extension GameCopy {
    /// "Hagen er tom." / "Hagen: 3 trær, 4 busker og 7 blomster."
    ///
    /// Places without plants are left out, as in the sentence for the place-value blocks.
    static func garden(_ count: GardenCount) -> String {
        let parts = [
            plants(count.hundreds, one: "ett tre", several: "trær"),
            plants(count.tens, one: "1 busk", several: "busker"),
            plants(count.ones, one: "1 blomst", several: "blomster"),
        ].compactMap { $0 }
        guard let last = parts.last else { return "Hagen er tom." }
        guard parts.count > 1 else { return "Hagen: \(last)." }
        return "Hagen: " + parts.dropLast().joined(separator: ", ") + " og \(last)."
    }

    static let bundleTen = "Ti blomster ble én busk."
    static let bundleHundred = "Ti busker ble ett tre."

    /// "Du har klart alle oppgavene på Stolpeøya!"
    static func islandComplete(title: String) -> String {
        "Du har klart alle oppgavene på \(title)!"
    }

    /// "1 busk", "ett tre" or "4 busker"; nil when there is none.
    ///
    /// The sentence is only ever heard. The single tree is written out, because a Norwegian voice reads the
    /// digit 1 as "én" whatever follows: "én tre" has the wrong gender and sounds like the digits one and three.
    private static func plants(_ count: Int, one: String, several: String) -> String? {
        guard count > 0 else { return nil }
        return count == 1 ? one : "\(count) \(several)"
    }
}
