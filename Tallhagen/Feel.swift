import SwiftUI

// The motion vocabulary of the singing garden (version 14): the shared springs as animations and
// the one-shot transforms that let real controls land, hop, pop, glow and unfold in place.
// Nothing here is an accessibility element, and every piece steps aside when calm.
//
// Calm means Reduce Motion or a frozen process (`GardenStage.isFrozen`). Every piece then leaves out
// its animator altogether; what remains is at most an opacity fade. Each one-shot ends inside the
// tier of the budget it belongs to (`Juice`), and none of them takes part in layout: all of it is
// transforms and overlays, so no reserved size and no frame that a screen computes can change.

/// The shared springs as animations; each returns nil when calm, like `Motion.spring`.
enum Feel {
    static func drop(_ calm: Bool) -> Animation? { animation(.drop, calm) }         // FeelSpring.drop
    static func place(_ calm: Bool) -> Animation? { animation(.place, calm) }       // FeelSpring.place
    static func pop(_ calm: Bool) -> Animation? { animation(.pop, calm) }
    static func countPulse(_ calm: Bool) -> Animation? { animation(.countPulse, calm) }
    static func cardDrop(_ calm: Bool) -> Animation? { animation(.cardDrop, calm) }
    static func wobble(_ calm: Bool) -> Animation? { animation(.wobble, calm) }

    private static func animation(_ spring: FeelSpring, _ calm: Bool) -> Animation? {
        calm ? nil : .spring(response: spring.response, dampingFraction: spring.damping)
    }
}

private extension FeelSpring {
    /// The spring as a keyframe takes it.
    var keyframeSpring: Spring { Spring(response: response, dampingRatio: damping) }

    /// The last part of every spring's time in a one-shot, in seconds: a straight line to the value itself.
    /// A spring that is only cut off stops a little short of its value, and the animator would keep that pose:
    /// the thing would be drawn a fraction of a point from its place, slightly soft, until it plays again.
    static let arrival = 0.02
}

extension View {
    /// One squash when a thing lands, at most 7 %.
    ///
    /// A thing that was dragged and let go (`momentum`) squashes to 1.06 x 0.93 about its bottom edge and returns
    /// on the drop spring; a thing that moved because of a tap squashes to 1.03 x 0.97 and returns without a
    /// bounce. It plays whenever `trigger` takes a value other than 0, and also when the view first appears with
    /// one, so a chip, a block or a card that is inserted as it lands can carry its own squash; 0 is rest.
    /// Give a value other than 0 to the thing that landed and to nothing else: a neighbour whose trigger leaves 0
    /// only because it has become the newest (the thing after it was taken back) would squash without having moved.
    func landing(trigger: Int, momentum: Bool) -> some View {
        modifier(Landing(trigger: trigger, momentum: momentum))
    }

    /// Follows the stage's solveToken.
    ///
    /// When a task is solved the view waits `order` x `gap` seconds, rises `lift` points and lands with a small
    /// squash. A view that is inserted by the solving step itself hops too. The hop ends at once when the stage
    /// is reset. Nothing happens without a stage, on a stage that is free of rewards, or when calm.
    func solvedHop(order: Int = 0, lift: CGFloat = 8, gap: Double = 0.34) -> some View {
        modifier(SolvedHop(order: order, lift: lift, gap: gap))
    }

    /// When a task is solved the view waits `order` x `gap` seconds, swells to `scale` and springs back.
    /// It follows the stage like `solvedHop`.
    func solvedPop(order: Int = 0, scale: CGFloat = 1.25, gap: Double = 0.34) -> some View {
        modifier(SolvedPop(order: order, scale: scale, gap: gap))
    }

    /// The calm substitute: an outline that fades.
    ///
    /// When a task is solved a 4 pt outline in `tint` comes in over 0.2 s, stays for 0.6 s and goes out over
    /// 0.4 s: opacity only. It is drawn only when calm, where it stands in for the hops and pops, unless `always`
    /// is true (a thing that has no hop of its own).
    func solvedGlow(tint: Color, cornerRadius: CGFloat = 22, always: Bool = false) -> some View {
        modifier(SolvedGlow(tint: tint, cornerRadius: cornerRadius, always: always))
    }

    /// 3 pt down, back on Feel.drop.
    ///
    /// The dip of a tray as a card lands on it, `delay` seconds after `trigger` takes a new value other than 0.
    func trayDip(trigger: Int, delay: Double = 0) -> some View {
        modifier(TrayDip(trigger: trigger, delay: delay))
    }

    /// Scale from 0.2, Feel.pop delayed 0.10 + 0.05 x index.
    ///
    /// One petal of a flower that opens: put it on the petal after its own offset and rotation, so that the petal
    /// grows out of the flower's middle. It unfolds when `isOpen` turns true and when it is inserted open.
    func petalUnfold(index: Int, isOpen: Bool) -> some View {
        modifier(PetalUnfold(index: index, isOpen: isOpen))
    }

    /// The completion card's entrance.
    ///
    /// The card falls 24 pt and grows from 0.86 on the card-drop spring when it appears. The drop is a transform
    /// that begins with the card's first frame: the layout is the final one from the start, so the buttons are
    /// where they will stay. Put it on the card itself, not on a layer that dims the screen behind it. When calm
    /// the card is simply there, and how it appears is the caller's.
    func cardDropIn() -> some View {
        modifier(CardDropIn())
    }
}

/// The outline that draws itself round ten things as they become one: 2.5 pt, trim 0 to 1 in 0.30 s, gone by 0.60 s.
///
/// It fills the space it is given (use it in an overlay) and draws whenever `trigger` takes a value other than 0,
/// also when it is inserted with one. When calm it does not draw itself: the whole outline fades in and out.
struct BundleOutline: View {
    private let trigger: Int
    private let tint: Color
    private let cornerRadius: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(trigger: Int, tint: Color, cornerRadius: CGFloat = 8) {
        self.trigger = trigger
        self.tint = tint
        self.cornerRadius = cornerRadius
    }

    /// How much of the outline is drawn, and how strongly.
    private struct Outline {
        var drawn = 0.0
        var opacity = 0.0
    }

    var body: some View {
        let calm = reduceMotion || GardenStage.isFrozen
        TriggerFollower(trigger: trigger) { plays in
            if calm {
                OpacityPulse(plays: plays, isLive: true, rise: 0.2, hold: 0.2, fall: 0.2) {
                    outline(drawn: 1)
                }
            } else {
                KeyframeAnimator(initialValue: Outline(), trigger: plays) { outline in
                    self.outline(drawn: outline.drawn)
                        .opacity(outline.opacity)
                } keyframes: { _ in
                    KeyframeTrack(\.drawn) {
                        LinearKeyframe(1.0, duration: 0.30, timingCurve: .easeInOut)
                        LinearKeyframe(1.0, duration: Juice.ten - 0.30)
                    }
                    KeyframeTrack(\.opacity) {
                        MoveKeyframe(1.0)
                        LinearKeyframe(1.0, duration: 0.45)
                        LinearKeyframe(0.0, duration: Juice.ten - 0.45)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The outline, inset by half its width so that nothing is drawn outside the space it was given.
    private func outline(drawn: Double) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .inset(by: 1.25)
            .trim(from: 0, to: drawn)
            .stroke(tint.opacity(0.9), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
    }
}

/// The completion card's stars: three outlines; earned stars pop and ring. `firstCue` is the delay of the first star
/// after the card appears, `spacing` the distance between stars: 0.25 and 0.22 s with motion; when calm the stars are
/// there at once and only their cues are timed: `firstCue` so that the chime has ended (1.1 s after the solve), `spacing` 0.17 s.
///
/// The row is as large as the stars of version 13 (46 pt, 14 pt apart) and the outlines never move, so the card
/// keeps its layout. Every star rings the same cue: a star always sounds the same, however many were earned.
/// A frozen process shows the stars and rings nothing. The counting ends when another screen, or the same task from
/// its start, takes the stage: the card is on its way out then, and disappears only when that transition is over.
struct CountedStars: View {
    private let stars: Int
    private let soundOn: Bool
    private let firstCue: Double
    private let spacing: Double

    @Environment(\.gardenStage) private var stage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How many of the earned stars have had their moment: their pop and their cue.
    @State private var counted = 0
    @State private var timetable: Task<Void, Never>?

    init(stars: Int, soundOn: Bool, firstCue: Double, spacing: Double) {
        self.stars = min(max(stars, 0), ChallengeRules.maximumStars)
        self.soundOn = soundOn
        self.firstCue = firstCue
        self.spacing = spacing
    }

    var body: some View {
        let calm = reduceMotion || GardenStage.isFrozen
        HStack(spacing: 14) {
            ForEach(0..<ChallengeRules.maximumStars, id: \.self) { index in
                let isEarned = index < stars && (calm || index < counted)
                Image(systemName: "star")
                    .foregroundStyle(GardenStyle.muted.opacity(0.35))
                    .overlay {
                        Image(systemName: "star.fill")
                            .foregroundStyle(GardenStyle.orange)
                            .scaleEffect(isEarned ? 1 : 0.3)
                            .opacity(isEarned ? 1 : 0)
                    }
            }
        }
        .font(.system(size: 46, weight: .semibold))
        .onAppear { count(calm: calm) }
        .onDisappear {
            timetable?.cancel()
            timetable = nil
        }
    }

    /// Lets the earned stars pop one by one, each with its cue. When calm the stars are there already and only
    /// the cues are timed. A row that comes back on screen goes on where it stopped.
    private func count(calm: Bool) {
        timetable?.cancel()
        timetable = nil
        let first = counted
        guard first < stars, !GardenStage.isFrozen else { return }
        let start = Date()
        let epoch = stage?.epoch
        timetable = Task { @MainActor in
            var lastStar = Date.distantPast
            for index in first..<stars {
                // Each star at its place in the timetable, but never so soon after the star before it that the
                // cue's own shortest interval would swallow its ring: a star that came late does not crowd the next.
                let due = max(start.addingTimeInterval(firstCue + spacing * Double(index - first)),
                              lastStar.addingTimeInterval(Self.closest))
                let wait = due.timeIntervalSinceNow
                if wait > 0 {
                    // The tolerance is stated, because the system's own would let a star come late.
                    try? await Task.sleep(for: .seconds(wait), tolerance: .milliseconds(5))
                }
                guard !Task.isCancelled, stage?.epoch == epoch else { return }
                withAnimation(Feel.pop(calm)) { counted = index + 1 }
                // The setting as it is now as well: sound may have been switched off while the stars are counted.
                SoundCuePlayer.shared.play(.star, enabled: soundOn && SoundCuePlayer.isSoundOn())
                lastStar = Date()
            }
        }
    }

    /// Two stars are never rung closer together than this, in seconds.
    private static let closest = SoundCue.star.minimumInterval + 0.01
}

// MARK: - Followers

/// Counts the plays of a one-shot that follows a trigger: one for every change of `trigger` to a value other than
/// 0, and one when the view appears with a value it has not shown before. So a view that is inserted in the very
/// step that triggers it plays as well, and a screen that comes back from under another does not play again.
private struct TriggerFollower<Content: View>: View {
    let trigger: Int
    @ViewBuilder let content: (_ plays: Int) -> Content
    @State private var plays = 0
    @State private var lastSeen = 0

    var body: some View {
        content(plays)
            .onAppear {
                if trigger != 0, trigger != lastSeen { plays += 1 }
                lastSeen = trigger
            }
            .onChange(of: trigger) { _, value in
                if value != 0 { plays += 1 }
                lastSeen = value
            }
    }
}

/// Follows the window's stage for one modifier of the solved moment. `plays` rises when a task is solved, also for
/// a view that is inserted by the solving step, which finds the solve's puff on stage when it appears. `isLive` is
/// true while the solved moment lasts: while the stage holds an effect, and after the puff's own end for as long as
/// the task stays solved (the stage hears of the outcome before it celebrates). A new puzzle and a new screen that
/// come while the puff is on stage take it away and end the solved phase in one turn, so the modifier lets go in
/// the same frame, while the puff's own end changes nothing: no timing decides which of the two it was. Once the
/// puff has gone the stage publishes nothing more for this solve, and `isLive` is not read again until the next
/// one. Nothing needs it then: every pose ends by itself, exactly at rest. Only this small view observes the
/// stage, so the activity around it is not evaluated again.
private struct SolvedFollower<Content: View>: View {
    @ObservedObject var stage: GardenStage
    @ViewBuilder let content: (_ plays: Int, _ isLive: Bool) -> Content
    @State private var plays = 0

    var body: some View {
        content(plays, stage.effect != nil || stage.phase == .solved)
            .onAppear {
                if case .puff = stage.effect { plays += 1 }
            }
            .onChange(of: stage.solveToken) {
                plays += 1
            }
    }
}

/// A one-shot opacity pulse: in over `rise`, there for `hold`, out over `fall`, once for every new value of
/// `plays`. It is state, an animated change and a timer, never an animator, so it is what remains when calm.
/// When `isLive` turns false while the pulse is on, it is cut at once.
private struct OpacityPulse<Content: View>: View {
    let plays: Int
    let isLive: Bool
    let rise, hold, fall: Double
    @ViewBuilder let content: Content
    @State private var isShown = false
    @State private var isCut = false
    @State private var began: Date?
    @State private var timetable: Task<Void, Never>?

    var body: some View {
        content
            .opacity(isShown ? 1 : 0)
            .opacity(isCut ? 0 : 1)
            .onChange(of: plays) { begin() }
            .onChange(of: isLive) { _, isLive in
                if !isLive { cut() }
            }
            .onDisappear { cut() }
    }

    private func begin() {
        timetable?.cancel()
        isCut = false
        began = Date()
        withAnimation(.easeOut(duration: rise)) { isShown = true }
        timetable = Task { @MainActor in
            try? await Task.sleep(for: .seconds(rise + hold))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: fall)) { isShown = false }
        }
    }

    private func cut() {
        guard let began, Date().timeIntervalSince(began) < rise + hold + fall else { return }
        timetable?.cancel()
        timetable = nil
        self.began = nil
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            isShown = false
            isCut = true
        }
    }
}

// MARK: - Modifiers

private struct Landing: ViewModifier {
    let trigger: Int
    let momentum: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let rest = CGSize(width: 1, height: 1)
    /// How long the squash takes; the return fills the rest of the step tier.
    private static let squashSeconds = 0.07

    func body(content: Content) -> some View {
        if reduceMotion || GardenStage.isFrozen {
            content
        } else {
            let squash = momentum ? CGSize(width: 1.06, height: 0.93) : CGSize(width: 1.03, height: 0.97)
            let spring = (momentum ? FeelSpring.drop : FeelSpring.place).keyframeSpring
            TriggerFollower(trigger: trigger) { plays in
                content.keyframeAnimator(initialValue: Self.rest, trigger: plays) { view, scale in
                    view.scaleEffect(scale, anchor: .bottom)
                } keyframes: { _ in
                    KeyframeTrack {
                        CubicKeyframe(squash, duration: Self.squashSeconds)
                        SpringKeyframe(Self.rest, duration: Juice.step - Self.squashSeconds - FeelSpring.arrival, spring: spring)
                        LinearKeyframe(Self.rest, duration: FeelSpring.arrival)
                    }
                }
            }
        }
    }
}

private struct SolvedHop: ViewModifier {
    let order: Int
    let lift: CGFloat
    let gap: Double
    @Environment(\.gardenStage) private var stage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The pose of a hop: squash and stretch about the bottom edge, and the offset (negative is up).
    private struct Pose {
        var scale = CGSize(width: 1, height: 1)
        var lift: CGFloat = 0
    }

    func body(content: Content) -> some View {
        if let stage, !(reduceMotion || GardenStage.isFrozen) {
            let wait = Double(max(order, 0)) * gap
            let lift = self.lift
            let spring = FeelSpring.drop.keyframeSpring
            SolvedFollower(stage: stage) { plays, isLive in
                content.keyframeAnimator(initialValue: Pose(), trigger: plays) { view, pose in
                    view.scaleEffect(isLive ? pose.scale : Pose().scale, anchor: .bottom)
                        .offset(y: isLive ? pose.lift : 0)
                } keyframes: { _ in
                    // Up in 0.14 s, stretched; down on the drop spring, which meets the ground 0.14 s later, where
                    // the squash is deepest; at rest 0.30 s after the top.
                    KeyframeTrack(\.lift) {
                        if wait > 0 {
                            LinearKeyframe(0, duration: wait)
                        } else {
                            MoveKeyframe(0)
                        }
                        CubicKeyframe(-lift, duration: 0.14)
                        SpringKeyframe(0, duration: 0.30 - FeelSpring.arrival, spring: spring)
                        LinearKeyframe(0, duration: FeelSpring.arrival)
                    }
                    KeyframeTrack(\.scale) {
                        if wait > 0 {
                            LinearKeyframe(Pose().scale, duration: wait)
                        } else {
                            MoveKeyframe(Pose().scale)
                        }
                        CubicKeyframe(CGSize(width: 0.97, height: 1.05), duration: 0.14)
                        CubicKeyframe(CGSize(width: 1.04, height: 0.96), duration: 0.14)
                        SpringKeyframe(Pose().scale, duration: 0.16 - FeelSpring.arrival, spring: spring)
                        LinearKeyframe(Pose().scale, duration: FeelSpring.arrival)
                    }
                }
            }
        } else {
            content
        }
    }
}

private struct SolvedPop: ViewModifier {
    let order: Int
    let scale: CGFloat
    let gap: Double
    @Environment(\.gardenStage) private var stage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if let stage, !(reduceMotion || GardenStage.isFrozen) {
            let wait = Double(max(order, 0)) * gap
            let scale = self.scale
            let spring = FeelSpring.pop.keyframeSpring
            SolvedFollower(stage: stage) { plays, isLive in
                content.keyframeAnimator(initialValue: CGFloat(1), trigger: plays) { view, size in
                    view.scaleEffect(isLive ? size : 1)
                } keyframes: { _ in
                    KeyframeTrack {
                        if wait > 0 {
                            LinearKeyframe(1, duration: wait)
                        } else {
                            MoveKeyframe(1)
                        }
                        CubicKeyframe(scale, duration: 0.07)
                        SpringKeyframe(1, duration: 0.30 - FeelSpring.arrival, spring: spring)
                        LinearKeyframe(1, duration: FeelSpring.arrival)
                    }
                }
            }
        } else {
            content
        }
    }
}

private struct SolvedGlow: ViewModifier {
    let tint: Color
    let cornerRadius: CGFloat
    let always: Bool
    @Environment(\.gardenStage) private var stage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let calm = reduceMotion || GardenStage.isFrozen
        content.overlay {
            if let stage, calm || always {
                SolvedFollower(stage: stage) { plays, isLive in
                    OpacityPulse(plays: plays, isLive: isLive, rise: 0.2, hold: 0.6, fall: 0.4) {
                        RoundedRectangle(cornerRadius: cornerRadius)
                            .strokeBorder(tint, lineWidth: 4)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}

private struct TrayDip: ViewModifier {
    let trigger: Int
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion || GardenStage.isFrozen {
            content
        } else {
            let wait = max(delay, 0)
            let spring = FeelSpring.drop.keyframeSpring
            TriggerFollower(trigger: trigger) { plays in
                content.keyframeAnimator(initialValue: CGFloat(0), trigger: plays) { view, dip in
                    view.offset(y: dip)
                } keyframes: { _ in
                    KeyframeTrack {
                        if wait > 0 {
                            LinearKeyframe(0, duration: wait)
                        } else {
                            MoveKeyframe(0)
                        }
                        CubicKeyframe(3, duration: 0.07)
                        SpringKeyframe(0, duration: Juice.step - 0.07 - FeelSpring.arrival, spring: spring)
                        LinearKeyframe(0, duration: FeelSpring.arrival)
                    }
                }
            }
        }
    }
}

private struct PetalUnfold: ViewModifier {
    let index: Int
    let isOpen: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isUnfolded = false

    func body(content: Content) -> some View {
        let calm = reduceMotion || GardenStage.isFrozen
        content
            .scaleEffect(calm || isUnfolded ? 1 : 0.2)
            .onAppear { unfold(isOpen, calm: calm) }
            .onChange(of: isOpen) { _, isOpen in unfold(isOpen, calm: calm) }
    }

    /// Opens the petal on the pop spring after its turn has come; a flower that closes folds at once.
    private func unfold(_ isOpen: Bool, calm: Bool) {
        if isOpen, !calm {
            withAnimation(Feel.pop(false)?.delay(0.10 + 0.05 * Double(max(index, 0)))) { isUnfolded = true }
        } else {
            isUnfolded = isOpen
        }
    }
}

private struct CardDropIn: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasLanded = false
    @State private var isShown = false

    func body(content: Content) -> some View {
        let calm = reduceMotion || GardenStage.isFrozen
        content
            .scaleEffect(calm || hasLanded ? 1 : 0.86)
            .offset(y: calm || hasLanded ? 0 : -24)
            .opacity(calm || isShown ? 1 : 0)
            .onAppear {
                // When calm the card is in place at once, and stays there should motion be switched on later.
                withAnimation(Feel.cardDrop(calm)) { hasLanded = true }
                withAnimation(calm ? nil : .easeOut(duration: 0.12)) { isShown = true }
            }
    }
}
