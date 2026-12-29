import SwiftUI

// The guides as toys (version 14): a wrapper that draws a guide unchanged and adds whole-body
// motion, a small trick on a tap where no task runs and a bob on each note of the guide's own
// phrase. Always hidden from VoiceOver and never the way to do anything.
//
// Motion contract: every movement here is one play of the wrapper's single KeyframeAnimator,
// which runs once when its trigger changes and lasts less than a second; nothing repeats and no
// clock is created. When calm (Reduce Motion, or a frozen process) the animator is not created
// at all and the guide's happy face for a second stands in for a trick: the 0.4 s crossfade of
// eyes and halo that CreatureView keeps under Reduce Motion. A bob has no substitute.

/// The tricks a guide can do; each guide has three of them in a fixed rotation.
enum GuideTrick: CaseIterable {
    case hop, twirl, wiggle, peek, roll, loop, sway

    static func tricks(for creature: GardenCreature) -> [GuideTrick] {
        switch creature {
        case .snail: return [.hop, .peek, .wiggle]
        case .butterfly: return [.twirl, .sway, .hop]
        case .bee: return [.loop, .twirl, .hop]
        case .hedgehog: return [.hop, .roll, .wiggle]
        }
    }
}

// MARK: - Pose

/// The whole-body pose of a guide during a trick or a bob: scale about the feet, lift and slide in
/// points (a negative lift is up, a positive slide is to the right) and turn in degrees, clockwise.
private struct TrickPose {
    var scale = CGSize(width: 1, height: 1)
    var lift: CGFloat = 0
    var turn: Double = 0
    var slide: CGFloat = 0
}

private extension View {
    /// Moves a drawn guide as a whole. The order matters: the squash is about the feet, the turn
    /// about the middle of the body, and the travel comes last, so that a guide that rolls or
    /// twirls turns on the spot it has reached.
    func posed(_ pose: TrickPose, about pivot: UnitPoint) -> some View {
        scaleEffect(pose.scale, anchor: .bottom)
            .rotationEffect(.degrees(pose.turn), anchor: pivot)
            .offset(x: pose.slide, y: pose.lift)
    }
}

private extension GardenCreature {
    /// The middle of the drawn body inside the guide's square: what a turn goes about. The snail
    /// and the hedgehog sit low in their squares, so the middle of the square would swing them
    /// round a point above their backs.
    var pivot: UnitPoint {
        switch self {
        case .snail: return UnitPoint(x: 0.52, y: 0.58)
        case .butterfly: return .center
        case .bee: return UnitPoint(x: 0.50, y: 0.55)
        case .hedgehog: return UnitPoint(x: 0.51, y: 0.66)
        }
    }

    /// For the two guides that stand on the ground: how far their feet are below the pivot, as a
    /// share of the size. The two that fly have none.
    var footing: CGFloat? {
        switch self {
        case .snail: return 0.30
        case .hedgehog: return 0.26
        case .butterfly, .bee: return nil
        }
    }
}

// MARK: - Keyframes

/// What the animator plays next. `count` makes every cue a new trigger, also when the same
/// motion follows itself; the cue a wrapper starts with is never played.
private struct ToyCue: Equatable {
    enum Motion: Equatable {
        case trick(GuideTrick)
        case bob
    }

    var motion = Motion.bob
    var count = 0

    func next(_ motion: Motion) -> ToyCue {
        ToyCue(motion: motion, count: count + 1)
    }
}

/// One keyframe of a track as data, so that a motion reads as a table and its length can be
/// added up.
private enum Beat<Value: Animatable> {
    /// Starts the track at this value instead of the one it has.
    case from(Value)
    /// A straight line to the value: used to wait in place and to land exactly on it.
    case hold(Value, TimeInterval)
    /// A smooth curve to the value. Velocities are per second; without them the neighbouring
    /// keyframes decide, which gives an ease at both ends of a track and at every turning point.
    case curve(Value, TimeInterval, start: Value? = nil, end: Value? = nil)
    /// A spring to the value, cut off after the given time.
    case spring(Value, TimeInterval, Spring)

    var seconds: TimeInterval {
        switch self {
        case .from: return 0
        case .hold(_, let seconds), .curve(_, let seconds, _, _), .spring(_, let seconds, _): return seconds
        }
    }
}

@KeyframeTrackContentBuilder<Value>
private func keyframes<Value: Animatable>(_ beats: [Beat<Value>]) -> some KeyframeTrackContent<Value> {
    for beat in beats {
        switch beat {
        case .from(let value):
            MoveKeyframe(value)
        case .hold(let value, let seconds):
            LinearKeyframe(value, duration: seconds)
        case .curve(let value, let seconds, let start, let end):
            CubicKeyframe(value, duration: seconds, startVelocity: start, endVelocity: end)
        case .spring(let value, let seconds, let spring):
            SpringKeyframe(value, duration: seconds, spring: spring)
        }
    }
}

/// The four tracks of one trick or bob for a guide of a given size. Lengths: hop 0.77 s, twirl
/// 0.80, wiggle 0.72, peek 0.70, roll 0.96, loop 0.84, sway 0.72 and the bob 0.34, one eighth
/// note. Every track ends exactly at rest, because the animator keeps the pose a motion ends in,
/// and a track that the motion does not use comes to rest in 0.12 s, so a motion that cuts into
/// another one carries on from where the guide is and leaves nothing behind. Nothing here
/// swings faster than 3 Hz.
private struct Choreography: Keyframes {
    /// The spring that brings a squash home (response 0.30 s, damping 0.55): it rings at 2.8 Hz
    /// and overshoots by an eighth.
    private static let home = Spring(response: 0.30, dampingRatio: 0.55)
    /// A firmer spring for the short way home after a peek: 2.5 Hz, next to no overshoot, so
    /// that it is all but home when its 0.19 s are over.
    private static let firmHome = Spring(response: 0.24, dampingRatio: 0.8)
    /// How long an unused track takes to come to rest, and how long a roll and a loop settle.
    private static let settle = 0.12
    /// The end of a spring's time, in which it lands: see `sprung(to:in:on:)`.
    private static let landing = 0.02
    private static let rest = CGSize(width: 1, height: 1)

    private var scale: [Beat<CGSize>]
    private var lift: [Beat<CGFloat>]
    private var turn: [Beat<Double>]
    private var slide: [Beat<CGFloat>]

    /// - Parameter pose: where the guide is when the motion starts: at rest, or wherever the
    ///   motion it cuts into had taken it.
    init(_ motion: ToyCue.Motion, from pose: TrickPose, creature: GardenCreature, size: CGFloat) {
        // A full turn looks like none. A motion that cuts into a twirl or a roll starts from the
        // nearest angle that looks the same and so never unwinds more than half a turn.
        let angle = pose.turn.remainder(dividingBy: 360)
        scale = [.curve(Self.rest, Self.settle)]
        lift = [.curve(0, Self.settle)]
        turn = [.from(angle), .curve(0, Self.settle)]
        slide = [.curve(0, Self.settle)]

        switch motion {
        case .bob:
            // A nod of 3 pt, up in 0.08 s and home on the spring, so a phrase can bob on every note.
            let swollen = CGSize(width: 1.04, height: 1.04)
            scale = [.curve(swollen, 0.08)] + Self.sprung(to: Self.rest, in: 0.26, on: Self.home)
            lift = [.curve(-3, 0.08)] + Self.sprung(to: 0, in: 0.26, on: Self.home)

        case .trick(.hop):
            // Crouch, leap a fifth of the size and land with a squash. The given speeds make the
            // way up and the way down the two halves of a thrown arc.
            let height = 0.20 * size
            scale = [
                .curve(CGSize(width: 1.08, height: 0.90), 0.10),
                .curve(CGSize(width: 0.95, height: 1.08), 0.18),
                .curve(Self.rest, 0.16),
                .curve(CGSize(width: 1.06, height: 0.93), 0.08)
            ] + Self.sprung(to: Self.rest, in: 0.25, on: Self.home)
            lift = [
                .hold(0, 0.10),
                .curve(-height, 0.18, start: -2 * height / 0.18, end: 0),
                .curve(0, 0.16, start: 0, end: 2 * height / 0.16)
            ]

        case .trick(.twirl):
            // One full turn in the air, between 0.10 and 0.70 s, floating back down while it ends.
            // The turn is then counted from nought again, which shows nothing and leaves the guide
            // exactly as it stood.
            lift = [.curve(-0.15 * size, 0.25), .curve(0, 0.55)]
            turn = [.from(angle), .hold(0, 0.10), .curve(360, 0.60), .from(0), .hold(0, 0.10)]

        case .trick(.wiggle):
            // Two quick leans and a smaller third, 2.8 Hz.
            let leans: [(degrees: Double, seconds: TimeInterval)] = [(7, 0.18), (-7, 0.18), (4, 0.18), (0, 0.18)]
            turn = [.from(angle)] + leans.map { .curve($0.degrees, $0.seconds) }
            if let footing = creature.footing {
                // A guide on the ground rocks about its feet: its body travels with the lean.
                slide = leans.map { .curve(footing * size * CGFloat(sin($0.degrees * .pi / 180)), $0.seconds) }
            }

        case .trick(.peek):
            // Duck, wait a quarter of a second, pop up taller than before.
            let ducked = CGSize(width: 1.06, height: 0.82)
            scale = [
                .curve(ducked, 0.14),
                .hold(ducked, 0.25),
                .curve(CGSize(width: 0.97, height: 1.08), 0.12)
            ] + Self.sprung(to: Self.rest, in: 0.19, on: Self.firmHome)

        case .trick(.roll):
            // One turn to the right over three tenths of the size in 0.42 s and the same way back.
            // The turn follows the travel throughout, as on a wheel. The way back is a fiftieth of
            // the size short after its 0.42 s and glides home from there: that is the settling.
            let reach = 0.30 * size
            let short = reach / 15
            let glide = 2 * short / Self.settle
            let degrees = 360 / Double(reach)
            slide = [
                .curve(reach, 0.42),
                .curve(short, 0.42, start: 0, end: -glide),
                .curve(0, Self.settle, start: -glide, end: 0)
            ]
            turn = [
                .from(angle),
                .curve(360, 0.42),
                .curve(Double(short) * degrees, 0.42, start: 0, end: -Double(glide) * degrees),
                .curve(0, Self.settle, start: -Double(glide) * degrees, end: 0)
            ]

        case .trick(.loop):
            let circle = Self.circle(radius: 0.16 * size)
            slide = circle.slide
            lift = circle.lift

        case .trick(.sway):
            // To the right, further back to the left and home, leaning the way it goes.
            let reach = 0.12 * size
            slide = [.curve(reach, 0.18), .curve(-reach, 0.24), .curve(0, 0.30)]
            turn = [.from(angle), .curve(5, 0.18), .curve(-5, 0.24), .curve(0, 0.30)]
        }
    }

    var body: some Keyframes<TrickPose> {
        KeyframeTrack(\.scale) { keyframes(scale) }
        KeyframeTrack(\.lift) { keyframes(lift) }
        KeyframeTrack(\.turn) { keyframes(turn) }
        KeyframeTrack(\.slide) { keyframes(slide) }
    }

    /// The time until the last track has ended.
    var length: TimeInterval {
        let lengths = [
            scale.reduce(0) { $0 + $1.seconds },
            lift.reduce(0) { $0 + $1.seconds },
            turn.reduce(0) { $0 + $1.seconds },
            slide.reduce(0) { $0 + $1.seconds }
        ]
        return lengths.max() ?? 0
    }

    /// A spring to `value` that has arrived when its time is over. A spring that is only cut off
    /// stops a little short of its value, and the animator would keep that pose: a guide left a
    /// fraction of a point from its place is drawn resampled, slightly soft, until it moves
    /// again. So the end of the time is a straight line to the value itself.
    private static func sprung<Value: Animatable>(to value: Value, in seconds: TimeInterval,
                                                  on spring: Spring) -> [Beat<Value>] {
        [.spring(value, seconds - landing, spring), .hold(value, landing)]
    }

    /// The loop: one circle that starts and ends at the resting place, which is its lowest point,
    /// and runs to the left and up first, the way the guides that are drawn from the side face.
    /// Each stop is a place on the circle with the speed along it there; the curve between two
    /// stops stays close to the circle because it leaves and arrives along the tangent. The
    /// flight starts gently, cruises at 600 degrees a second and is 12 degrees short of home
    /// after 0.72 s; it glides through those while it settles.
    private static func circle(radius: CGFloat) -> (slide: [Beat<CGFloat>], lift: [Beat<CGFloat>]) {
        let stops: [(degrees: Double, seconds: TimeInterval, speed: Double)] = [
            (90, 0.225, 600), (180, 0.15, 600), (270, 0.15, 600), (348, 0.195, 200), (360, settle, 0)
        ]
        var slide: [Beat<CGFloat>] = []
        var lift: [Beat<CGFloat>] = []
        // The speed at the start, 200 degrees a second, points to the left along the ground.
        var slideSpeed = -radius * CGFloat(200 * Double.pi / 180)
        var liftSpeed: CGFloat = 0
        for stop in stops {
            let angle = stop.degrees * .pi / 180
            let speed = radius * CGFloat(stop.speed * .pi / 180)
            let slideSpeedThere = -speed * CGFloat(cos(angle))
            let liftSpeedThere = -speed * CGFloat(sin(angle))
            slide.append(.curve(-radius * CGFloat(sin(angle)), stop.seconds, start: slideSpeed, end: slideSpeedThere))
            lift.append(.curve(-radius * CGFloat(1 - cos(angle)), stop.seconds, start: liftSpeed, end: liftSpeedThere))
            slideSpeed = slideSpeedThere
            liftSpeed = liftSpeedThere
        }
        return (slide, lift)
    }
}

// MARK: - ToyCreature

/// A guide that can do tricks: draws `CreatureView` unchanged and moves it as a whole.
///
/// With `toy: true`, on a screen without a task, a tap plays the guide's next trick while the
/// stage plays a cell of its tune. Without it the wrapper only bobs: once for every note of a
/// phrase that the stage plays for this guide. Decoration either way: hidden from VoiceOver.
struct ToyCreature: View {
    /// How long a guide shows its happy face in place of a trick when calm: the whole budget of a tap.
    private static let cheerSeconds = 1.0

    private let creature: GardenCreature
    private let mood: CreatureMood
    private let size: CGFloat
    private let toy: Bool
    private let trickToken: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.gardenStage) private var stage
    /// What the animator plays; every new cue is one play.
    @State private var cue = ToyCue()
    /// When the trick that is playing is over. Until then a bob does not cut in.
    @State private var trickEnd = Date.distantPast
    /// True for a second after a trick was asked for while calm.
    @State private var isCheering = false
    /// Ends the happy face; cancelled by the next trick and when the guide leaves the screen.
    @State private var cheerTask: Task<Void, Never>?
    /// How many tricks the token has asked for. This rotation is the wrapper's own: the stage
    /// keeps the one for taps, together with the cells it plays for them.
    @State private var tokenTricks = 0
    /// False while another screen covers this one, so a hidden guide starts no motion.
    @State private var isOnScreen = false

    /// `trickToken`: a change plays the next trick without a cell (the map's replay).
    init(creature: GardenCreature, mood: CreatureMood, size: CGFloat, toy: Bool = false, trickToken: Int = 0) {
        self.creature = creature
        self.mood = mood
        self.size = size
        self.toy = toy
        self.trickToken = trickToken
    }

    var body: some View {
        let calm = reduceMotion || GardenStage.isFrozen
        // Only the stage can say which trick a tap gets, so without one nothing is there to take it.
        let takesTaps = toy && stage != nil
        ZStack {
            if calm {
                CreatureView(creature: creature, mood: shownMood, size: size)
            } else {
                AnimatedGuide(creature: creature, mood: shownMood, size: size, cue: cue)
            }
            if takesTaps {
                // `CreatureView` takes no touches, so the tap sits on a clear shape of its own.
                Color.clear
                    .frame(width: size, height: size)
                    .contentShape(Circle())
                    .onTapGesture { tapped(calm: calm) }
            }
        }
        .frame(width: size, height: size)
        .background {
            if !calm, let band = stage?.band {
                NoteListener(band: band, creature: creature, onNote: bob)
            }
        }
        .onChange(of: trickToken) { _, _ in
            tokenChanged(calm: calm)
        }
        .onAppear { isOnScreen = true }
        .onDisappear {
            isOnScreen = false
            cheerTask?.cancel()
            cheerTask = nil
            isCheering = false
        }
        .accessibilityHidden(true)
        .allowsHitTesting(takesTaps)
    }

    /// The happy face that stands in for a trick comes before the mood the screen asked for.
    private var shownMood: CreatureMood {
        isCheering ? .happy : mood
    }

    /// A tap on a toy. The stage keeps the rotation of the tricks and the gate against quick
    /// taps, and plays the cell that goes with the trick; inside the gate it answers nil and
    /// nothing happens here either.
    private func tapped(calm: Bool) {
        guard let stage, let index = stage.guideTapped(creature, soundOn: SoundCuePlayer.isSoundOn()) else { return }
        let tricks = GuideTrick.tricks(for: creature)
        guard tricks.indices.contains(index) else { return }
        play(tricks[index], calm: calm)
    }

    /// The token changed: the next trick of the wrapper's own rotation, without a sound.
    private func tokenChanged(calm: Bool) {
        guard isOnScreen, scenePhase == .active else { return }
        let tricks = GuideTrick.tricks(for: creature)
        guard !tricks.isEmpty else { return }
        let index = CelebrationPicker.rotation(tokenTricks, of: tricks.count)
        guard tricks.indices.contains(index) else { return }
        tokenTricks += 1
        play(tricks[index], calm: calm)
    }

    /// One trick: the motion, or when calm the happy face for a second in its place. Never both:
    /// a guide that turns happy plays `CreatureView`'s own hop or flight, which would be added to
    /// the trick and go on after the second that a tap may take.
    private func play(_ trick: GuideTrick, calm: Bool) {
        guard !calm else {
            cheer()
            return
        }
        let motion = ToyCue.Motion.trick(trick)
        cue = cue.next(motion)
        trickEnd = Date().addingTimeInterval(
            Choreography(motion, from: TrickPose(), creature: creature, size: size).length)
    }

    /// A note of a phrase that the stage plays for this guide. A trick is the motion of its own
    /// tap, so a note that falls into a trick gets no bob.
    private func bob() {
        guard isOnScreen, scenePhase == .active, Date() >= trickEnd else { return }
        cue = cue.next(.bob)
    }

    private func cheer() {
        isCheering = true
        cheerTask?.cancel()
        cheerTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(Self.cheerSeconds))
            guard !Task.isCancelled else { return }
            isCheering = false
        }
    }
}

/// The guide inside the one animator that moves it. Every new cue is one play: the animator asks
/// for the keyframes with the pose it is in at that moment, so a motion that cuts into another
/// one carries on from where the guide is.
private struct AnimatedGuide: View {
    let creature: GardenCreature
    let mood: CreatureMood
    let size: CGFloat
    let cue: ToyCue

    var body: some View {
        KeyframeAnimator(initialValue: TrickPose(), trigger: cue) { pose in
            CreatureView(creature: creature, mood: mood, size: size)
                .posed(pose, about: creature.pivot)
        } keyframes: { pose in
            Choreography(cue.motion, from: pose, creature: creature, size: size)
        }
    }
}

/// Follows the notes of the window's band for one guide. A view of its own, so that a note
/// re-evaluates this listener and nothing else; the guide's wrapper changes only when the note
/// is for it. The band names a guide only for the cells and tunes the stage starts, never for
/// the cell of a tap, so a tapped guide's trick is not joined by a bob, here or on a second
/// guide of the same kind.
private struct NoteListener: View {
    @ObservedObject var band: StageBand
    let creature: GardenCreature
    let onNote: () -> Void

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .onChange(of: band.guideNote) { _, _ in
                if band.playingGuide == creature { onNote() }
            }
    }
}
