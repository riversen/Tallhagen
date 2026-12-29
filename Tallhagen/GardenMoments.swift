import Foundation

// The numbers behind the motion of the singing garden (version 14): how long each kind of moment
// may last, the springs the views share, and the pieces of a celebration as pure functions of
// time and a seed. Foundation only, so the checks sample all of it with plain swiftc.

/// The budget of every moment: the longest each tier may last, in seconds, and the pieces of each particle effect.
enum Juice {
    static let touch = 0.10, step = 0.35, ten = 0.60, solved = 1.20
    static let cardFinished = 4.0, islandFinished = 5.0
    static let countAlongCap = 5.0, cellAfterCountCap = 3.9, afterSentenceCap = 6.0
    static let cell = 1.36, cellRing = 0.8
    static let speechGapCap = 0.45
    static let arrivalLead = 0.45          // a homecoming or a map replay starts this long after its screen appears
    static let arrivalCap = 1.5            // the longest a sentence waits for an arrival's sounds, after the lead
    static let puffPieces = 16, breezePieces = 18, wavePieces = 24
}

/// A spring by response and damping fraction, with the figures the checks hold it to.
struct FeelSpring: Equatable {
    let response: Double, damping: Double

    /// The first overshoot as a fraction of the step: exp(-pi d / sqrt(1 - d^2)). A spring that does not ring has none.
    var overshoot: Double {
        guard damping < 1 else { return 0 }
        let d = max(0, damping)
        return exp(-Double.pi * d / (1 - d * d).squareRoot())
    }

    /// The frequency of the ringing in hertz: sqrt(1 - d^2) / response. A spring that does not ring has none.
    var ringHertz: Double {
        guard damping < 1, response > 0 else { return 0 }
        let d = max(0, damping)
        return (1 - d * d).squareRoot() / response
    }

    /// The last instant, sampled every millisecond up to 3 s, at which the closed-form step response
    /// 1 - e^(-d w t) (cos(w' t) + d / sqrt(1 - d^2) sin(w' t)), w = 2 pi / response, w' = w sqrt(1 - d^2),
    /// lies outside 1 plus or minus `tolerance`. (Not the decay envelope, which would give 0.355 s for countPulse.)
    func settleTime(within tolerance: Double) -> Double {
        var millisecond = 3_000
        while millisecond > 0 {
            if abs(stepResponse(at: Double(millisecond) / 1_000) - 1) > tolerance { break }
            millisecond -= 1
        }
        return Double(millisecond) / 1_000
    }

    /// Where the spring stands `time` seconds after a step from 0 to 1. The printed form holds while the spring
    /// rings; at and above a damping of 1 it is replaced by the forms without a sine, so no spring divides by zero.
    private func stepResponse(at time: Double) -> Double {
        guard response > 0 else { return 1 }
        let w = 2 * Double.pi / response
        let d = max(0, damping)
        if d < 1 {
            let root = (1 - d * d).squareRoot()
            return 1 - exp(-d * w * time) * (cos(w * root * time) + d / root * sin(w * root * time))
        }
        if d == 1 {
            return 1 - exp(-w * time) * (1 + w * time)
        }
        let root = (d * d - 1).squareRoot()
        let slow = exp(-(d - root) * w * time) * (d + root)
        let fast = exp(-(d + root) * w * time) * (d - root)
        return 1 - (slow - fast) / (2 * root)
    }

    static let drop = FeelSpring(response: 0.32, damping: 0.60)        //  9.5 %, 2.50 Hz, within 2 % after 0.302 s
    static let place = FeelSpring(response: 0.28, damping: 0.82)       //  1.1 %, 2.04 Hz, 0.174 s (Motion.spring)
    static let pop = FeelSpring(response: 0.32, damping: 0.60)
    static let countPulse = FeelSpring(response: 0.30, damping: 0.55)  // 12.6 %, 2.78 Hz, 0.278 s
    static let cardDrop = FeelSpring(response: 0.45, damping: 0.68)    //  5.4 %, 1.63 Hz, 0.430 s
    static let wobble = FeelSpring(response: 0.50, damping: 0.35)      // 30.9 %, 1.87 Hz, 0.873 s; toys only
}

/// A rectangle of the screen, in points, that a particle effect may draw in.
struct StageZone: Equatable { var minX, maxX, minY, maxY: Double }

/// The four motions of a solve's grass puff.
enum PuffKind: Int, CaseIterable { case puff, sway, hop, ripple }

/// One petal or leaf of a particle effect at one instant: its centre in points, its turn in degrees, its scale and
/// its opacity. A petal is a capsule of 5 x 11 pt in the petal colour `colour` (0 pink, 1 sun glow, 2 lilac,
/// 3 white); a leaf is a leaf shape of 7 x 14 pt in leaf green (4).
struct PuffPiece: Equatable { var x, y, turn, scale, alpha: Double; var isLeaf: Bool; var colour: Int }

/// Where the particle effects may draw and where each of their pieces is at a given time.
///
/// Every function is a pure function of its arguments: what looks random is mixed from the seed and the piece's
/// number, so a burst can be drawn again and the checks can sample it. An effect returns all of its pieces at every
/// time, in the same order; a piece that is not to be seen has an `alpha` of 0, which is true of every piece before
/// the effect begins and from its length on.
enum PuffField {
    /// How far inside its zone the centre of every piece stays. A petal is 11 pt long and a leaf 14 pt, so the
    /// whole shape lies inside the zone however it is turned.
    private static let margin = 8.0
    /// How long a solve's puff lasts, in seconds. The overlay's clock runs for the same time (`StageEffect`).
    private static let puffSeconds = 1.1
    /// How long the grass wave lasts, in seconds: three waves, each 0.6 s on its way from the edges to the capsule
    /// with every piece 0.9 s up and down, so that one wave is still sinking while the next sets off. The overlay's
    /// clock runs for the same time (`StageEffect`).
    private static let waveSeconds = 3.0
    private static let waveCount = 3

    /// The two wings of the grass strip, clear of the sound capsule: x 12 ... w/2 - 110 and w/2 + 110 ... w - 12;
    /// y from (h - bottomInset - footer + 6) to (h - 6). A wing narrower than 20 pt is dropped, and so is a strip
    /// too low to hold a piece.
    static func grassZones(width: Double, height: Double, bottomInset: Double, footer: Double = 92) -> [StageZone] {
        let top = height - bottomInset - footer + 6
        let bottom = height - 6
        guard bottom - top >= 2 * margin else { return [] }
        let wings = [
            StageZone(minX: 12, maxX: width / 2 - 110, minY: top, maxY: bottom),
            StageZone(minX: width / 2 + 110, maxX: width - 12, minY: top, maxY: bottom),
        ]
        return wings.filter { $0.maxX - $0.minX >= 20 }
    }

    /// The sky above the completion card: y 12 ... min(150, 0.18 h, cardTop - 8); nil when it would be less than 40 pt high.
    /// Nil too while the card's top is not known: only sky that is known to lie above the card is a zone.
    static func skyZone(width: Double, height: Double, cardTop: Double?) -> StageZone? {
        guard let cardTop else { return nil }
        let bottom = min(150, 0.18 * height, cardTop - 8)
        guard bottom - 12 >= 40, width - 24 >= 2 * margin else { return nil }
        return StageZone(minX: 12, maxX: width - 12, minY: 12, maxY: bottom)
    }

    /// The pieces of a solve's puff in the grass, which lasts 1.1 s.
    ///
    /// `puff` rises 26 to 38 pt, drifts up to 14 pt sideways, turns up to 200 degrees and fades with 1 - p squared;
    /// `sway` slides 30 pt along the grass and back, as a gust that runs from left to right; `hop` follows two low
    /// arcs of 20 pt; `ripple` rises and sinks in a wave that runs from the screen's edges to the sound capsule.
    static func pieces(_ kind: PuffKind, seed: UInt64, zones: [StageZone], at time: Double) -> [PuffPiece] {
        guard !zones.isEmpty else { return [] }
        let rooms = zones.map(Room.init)
        let span = Span(zones)
        var pieces: [PuffPiece] = []
        pieces.reserveCapacity(Juice.puffPieces)
        for index in 0..<Juice.puffPieces {
            let home = Home(piece: index, of: Juice.puffPieces, seed: seed, rooms: rooms, span: span)
            let pose: Pose
            switch kind {
            case .puff: pose = puff(home, seed: seed, index: index, time: time)
            case .sway: pose = sway(home, seed: seed, index: index, time: time)
            case .hop: pose = hop(home, seed: seed, index: index, time: time)
            case .ripple:
                pose = ripple(home, seed: seed, index: index, time: time, delay: (puffSeconds - 0.7) * home.rank,
                              life: 0.7, rise: 22 + 8 * unit(seed, index, 1))
            }
            pieces.append(piece(pose, in: home.room, index: index, place: home.place, seed: seed, over: !(time < puffSeconds)))
        }
        return pieces
    }

    /// The pieces of the grass wave of a finished island: three waves in 3.0 s, each a ripple that runs from the
    /// screen's edges to the sound capsule and rises a little higher than the one before.
    static func wave(seed: UInt64, zones: [StageZone], at time: Double) -> [PuffPiece] {
        guard !zones.isEmpty else { return [] }
        let rooms = zones.map(Room.init)
        let span = Span(zones)
        let perWave = (Juice.wavePieces + waveCount - 1) / waveCount
        let run = 0.6, life = 0.9
        let gap = (waveSeconds - run - life) / Double(waveCount - 1)
        var pieces: [PuffPiece] = []
        pieces.reserveCapacity(Juice.wavePieces)
        for index in 0..<Juice.wavePieces {
            let wave = index / perWave
            // Each wave plants its pieces at places of its own.
            let waveSeed = seed &+ UInt64(wave + 1) &* 0xD6E8_FEB8_6659_FD93
            let home = Home(piece: index % perWave, of: perWave, seed: waveSeed, rooms: rooms, span: span)
            let pose = ripple(home, seed: waveSeed, index: index, time: time, delay: gap * Double(wave) + run * home.rank,
                              life: life, rise: 26 + 5 * Double(wave) + 4 * unit(waveSeed, index, 1))
            pieces.append(piece(pose, in: home.room, index: index, place: home.place + wave, seed: seed, over: !(time < waveSeconds)))
        }
        return pieces
    }

    /// The pieces of the breeze above the completion card, which crosses its band from left to right in `seconds`.
    ///
    /// Each piece drifts about four tenths of the band's width with a 10 pt sine wobble and turns as it goes; the
    /// pieces set off one after another, each a little further right, so the breeze as a whole crosses the band.
    static func breeze(seed: UInt64, zone: StageZone, seconds: Double, at time: Double) -> [PuffPiece] {
        guard seconds > 0 else { return [] }
        let room = Room(zone)
        let count = Double(Juice.breezePieces)
        let wobble = min(10, room.height / 2)
        var pieces: [PuffPiece] = []
        pieces.reserveCapacity(Juice.breezePieces)
        for index in 0..<Juice.breezePieces {
            let life = seconds * (0.50 + 0.14 * unit(seed, index, 1))
            let delay = (seconds - life) * (Double(index) + unit(seed, index, 2)) / count
            let p = progress(time, from: delay, lasting: life)
            let travel = room.width * (0.34 + 0.12 * unit(seed, index, 3))
            let start = room.minX + (room.width - travel) * (Double(index) + unit(seed, index, 4)) / count
            let level = room.minY + wobble + unit(seed, index, 5) * (room.height - 2 * wobble)
            let waves = unit(seed, index, 6) + (1 + 0.5 * unit(seed, index, 7)) * p
            let spin = (index % 2 == 0 ? 1.0 : -1.0) * (140 + 120 * unit(seed, index, 8))
            let pose = Pose(x: start + travel * p,
                            y: level + wobble * sin(2 * Double.pi * waves),
                            turn: 360 * unit(seed, index, 9) + spin * p,
                            scale: 0.85 + 0.15 * unit(seed, index, 10),
                            alpha: fade(p, in: 0.15, out: 0.20))
            pieces.append(piece(pose, in: room, index: index, place: index, seed: seed, over: !(time < seconds)))
        }
        return pieces
    }

    // MARK: The motions of the grass

    /// A petal that puffs up out of the grass: a quick rise that slows, a sideways drift and a turn.
    private static func puff(_ home: Home, seed: UInt64, index: Int, time: Double) -> Pose {
        let room = home.room
        let life = 0.80 + 0.12 * unit(seed, index, 1)
        let p = progress(time, from: (puffSeconds - life) * unit(seed, index, 2), lasting: life)
        let rise = min(26 + 12 * unit(seed, index, 3), room.height)
        let ground = room.maxY - unit(seed, index, 4) * min(0.3 * room.height, room.height - rise)
        let reach = min(14, room.width / 2)
        let start = room.minX + reach + home.along * (room.width - 2 * reach)
        let drift = (2 * unit(seed, index, 5) - 1) * reach
        return Pose(x: start + drift * p,
                    y: ground - rise * (1 - (1 - p) * (1 - p)),
                    turn: 360 * unit(seed, index, 6) + (2 * unit(seed, index, 7) - 1) * 200 * p,
                    scale: (0.5 + 0.5 * min(1, p / 0.15)) * (1 - 0.2 * p),
                    alpha: p > 0 ? 1 - p * p : 0)
    }

    /// A petal that lies in the grass and slides along it and back, leaning into the slide.
    private static func sway(_ home: Home, seed: UInt64, index: Int, time: Double) -> Pose {
        let room = home.room
        let life = 0.85
        let p = progress(time, from: (puffSeconds - life) * home.across, lasting: life)
        let slide = min(30, room.width)
        let lift = min(6, room.height / 2)
        let ground = room.maxY - unit(seed, index, 1) * min(0.4 * room.height, room.height - lift)
        let swing = sin(Double.pi * p)
        return Pose(x: room.minX + home.along * (room.width - slide) + slide * swing,
                    y: ground - lift * swing,
                    turn: 360 * unit(seed, index, 2) + 40 * swing,
                    scale: 0.9 + 0.1 * unit(seed, index, 3),
                    alpha: fade(p, in: 0.12, out: 0.25))
    }

    /// A petal that hops twice along the grass, a quarter turn per hop; neighbours hop apart.
    private static func hop(_ home: Home, seed: UInt64, index: Int, time: Double) -> Pose {
        let room = home.room
        let life = 0.86
        let p = progress(time, from: (puffSeconds - life) * unit(seed, index, 1), lasting: life)
        let height = min(20, room.height)
        let stride = min(16, room.width / 4)
        let way = home.place % 2 == 0 ? 1.0 : -1.0
        let start = room.minX + (way > 0 ? 0 : 2 * stride) + home.along * (room.width - 2 * stride)
        let ground = room.maxY - unit(seed, index, 2) * min(0.25 * room.height, room.height - height)
        let hops = 2 * p
        let arc = hops < 1 ? hops : hops - 1
        return Pose(x: start + way * stride * hops,
                    y: ground - height * 4 * arc * (1 - arc),
                    turn: 360 * unit(seed, index, 3) + way * 90 * hops,
                    scale: 1,
                    alpha: fade(p, in: 0.10, out: 0.30))
    }

    /// A petal that rises out of the grass and sinks back while it leans and drifts towards the sound capsule:
    /// one piece of a wave.
    private static func ripple(_ home: Home, seed: UInt64, index: Int, time: Double, delay: Double, life: Double,
                               rise: Double) -> Pose {
        let room = home.room
        let p = progress(time, from: delay, lasting: life)
        let height = min(rise, room.height)
        let ground = room.maxY - unit(seed, index, 2) * min(0.2 * room.height, room.height - height)
        let drift = min(12, room.width / 2)
        let start = room.minX + (home.inward > 0 ? 0 : drift) + home.along * (room.width - drift)
        let swell = sin(Double.pi * p)
        return Pose(x: start + home.inward * drift * p,
                    y: ground - height * swell,
                    turn: 360 * unit(seed, index, 3) + home.inward * 45 * swell,
                    scale: 0.8 + 0.2 * swell,
                    alpha: fade(p, in: 0.15, out: 0.30))
    }

    // MARK: Places, time and chance

    /// Where and how one piece stands before it is told what it is.
    private struct Pose {
        var x, y, turn, scale, alpha: Double
    }

    /// Where the centre of a piece may lie: its zone without the margin. A zone too small for the margin leaves
    /// only its middle.
    private struct Room {
        let minX, maxX, minY, maxY: Double
        var width: Double { maxX - minX }
        var height: Double { maxY - minY }

        init(_ zone: StageZone) {
            let middleX = (zone.minX + zone.maxX) / 2
            let middleY = (zone.minY + zone.maxY) / 2
            minX = min(zone.minX + PuffField.margin, middleX)
            maxX = max(zone.maxX - PuffField.margin, middleX)
            minY = min(zone.minY + PuffField.margin, middleY)
            maxY = max(zone.maxY - PuffField.margin, middleY)
        }
    }

    /// From where to where all the zones of an effect reach, so that a wave knows where the screen's edges are and
    /// where the sound capsule lies between the wings.
    private struct Span {
        let left, right: Double
        var middle: Double { (left + right) / 2 }

        init(_ zones: [StageZone]) {
            var left = Double.infinity, right = -Double.infinity
            for zone in zones {
                left = min(left, zone.minX)
                right = max(right, zone.maxX)
            }
            self.left = left
            self.right = right
        }
    }

    /// The home of one piece of a grass effect. The pieces take the zones in turn and share each zone's width
    /// between them, so a burst is spread along the grass and never falls in one heap.
    private struct Home {
        let room: Room
        /// The piece's place along its zone: 0 at the left end, 1 at the right.
        let along: Double
        /// Its place between the edge of the screen (0) and the sound capsule (1).
        let rank: Double
        /// Which way the sound capsule lies: 1 to the right, -1 to the left.
        let inward: Double
        /// Its place across all the zones: 0 at the far left, 1 at the far right.
        let across: Double
        /// Its turn among the pieces of its zone, counted on from zone to zone.
        let place: Int

        init(piece: Int, of count: Int, seed: UInt64, rooms: [Room], span: Span) {
            let room = rooms[piece % rooms.count]
            let places = (count + rooms.count - 1) / rooms.count
            let along = (Double(piece / rooms.count) + 0.2 + 0.6 * PuffField.unit(seed, piece, 0)) / Double(places)
            let x = room.minX + along * room.width
            self.room = room
            self.along = along
            place = piece / rooms.count + 2 * (piece % rooms.count)
            inward = (room.minX + room.maxX) / 2 <= span.middle ? 1 : -1
            rank = inward > 0 ? along : 1 - along
            across = span.right > span.left ? (x - span.left) / (span.right - span.left) : 0
        }
    }

    /// Makes the piece of a pose: a leaf for every third piece and a petal for the others, kept inside its room
    /// whatever the pose says, and unseen once its effect is over. `place` is the piece's turn within its own zone:
    /// the petal colours follow it, so every zone shows all four of them, and the seed says which comes first.
    private static func piece(_ pose: Pose, in room: Room, index: Int, place: Int, seed: UInt64, over: Bool) -> PuffPiece {
        let isLeaf = index % 3 == 2
        return PuffPiece(x: min(max(pose.x, room.minX), room.maxX),
                         y: min(max(pose.y, room.minY), room.maxY),
                         turn: pose.turn,
                         scale: pose.scale,
                         alpha: over ? 0 : min(max(pose.alpha, 0), 1),
                         isLeaf: isLeaf,
                         colour: isLeaf ? 4 : (place + Int(seed % 4)) % 4)
    }

    /// How far a piece has come, 0 ... 1, when it sets off `delay` seconds into its effect and moves for `life` seconds.
    private static func progress(_ time: Double, from delay: Double, lasting life: Double) -> Double {
        guard life > 0, time > delay else { return 0 }
        return min((time - delay) / life, 1)
    }

    /// An opacity that comes in over the first `rise` of a piece's way and goes out over the last `fall` of it.
    private static func fade(_ p: Double, in rise: Double, out fall: Double) -> Double {
        min(1, p / rise) * min(1, (1 - p) / fall)
    }

    /// A value from 0 up to, not including, 1 for one property of one piece: the seed, the piece's number and the
    /// property's number mixed as SplitMix64 does. No random source and no hash value is involved, so the same
    /// burst is the same on every launch.
    private static func unit(_ seed: UInt64, _ piece: Int, _ property: UInt64) -> Double {
        var z = seed &+ (UInt64(truncatingIfNeeded: piece) &* 16 &+ property &+ 1) &* 0x9E37_79B9_7F4A_7C15
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / 9_007_199_254_740_992
    }
}

/// Picks the next puff, trick or cell from a running count, so that nothing is random.
enum CelebrationPicker {
    /// The motion of the puff for the child's solved total: the kind whose raw value is
    /// `[0, 1, 2, 3, 1, 0, 3, 2, 0, 2, 1, 3][total % 12]`, so it is never the same twice in a row.
    static func kind(forSolved total: Int) -> PuffKind {
        let order = [0, 1, 2, 3, 1, 0, 3, 2, 0, 2, 1, 3]
        return PuffKind(rawValue: order[rotation(total, of: order.count)]) ?? .puff
    }

    /// The place of a running count in a cycle of `size`, `count % size`: tricks and toy cells. A count below zero
    /// keeps its place in the cycle, and a cycle without members has only the place 0.
    static func rotation(_ count: Int, of size: Int) -> Int {
        guard size > 0 else { return 0 }
        return ((count % size) + size) % size
    }
}

/// Decides whether the process is frozen: then nothing starts by itself and every picture is repeatable.
enum GardenStillness {
    /// True for the launch argument "-stillGarden" and for the unit-test host (environment key XCTestConfigurationFilePath).
    static func isRequested(arguments: [String], environment: [String: String]) -> Bool {
        arguments.contains("-stillGarden") || environment["XCTestConfigurationFilePath"] != nil
    }
}
