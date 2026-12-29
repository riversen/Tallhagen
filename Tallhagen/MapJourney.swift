import SwiftUI

// The living map (version 14): what is drawn on top of the island map when the child comes back
// from a finished task. Stars fly from their stone to the star total, the padlock opens over the
// next stone, and a finished island keeps its shore flowers and its pennant.
//
// All of it is decoration on a map that is already true: the stones, their stars and the star
// total show their final state from the first frame, and nothing here is an accessibility element
// or takes a touch. The replay is a one-shot: its clock exists only while a script runs, pauses
// while the map is covered or the scene is inactive and is removed when the script is over.

/// A place on the map that the replay flies from or to: a stone's star row, a stone, or the star total.
enum MapAnchor: Hashable { case stars(String), stone(String), total }

/// Collects the frames of the map's anchors for the overlay that draws the replay.
struct MapAnchorKey: PreferenceKey {
    static var defaultValue: [MapAnchor: Anchor<CGRect>] { [:] }

    static func reduce(value: inout [MapAnchor: Anchor<CGRect>], nextValue: () -> [MapAnchor: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    /// Reports the view's frame under `anchor`, so that the replay knows where to fly from and to.
    func mapAnchor(_ anchor: MapAnchor) -> some View {
        anchorPreference(key: MapAnchorKey.self, value: .bounds) { [anchor: $0] }
    }
}

/// Draws a replay on top of the map: the flying stars and the rising padlock.
///
/// A change of `token` starts `script`. The overlay also sounds the replay, because it keeps its time: the star cue
/// at every landing and the tick as the padlock opens; `onLanding` is called at every landing so that the star
/// total can answer. When calm nothing is drawn and nothing lands: the star cues follow one another a sixteenth
/// apart after the lead, and the tick keeps its time, which is when the opened stone is named. A replay ends at
/// once, with what it has not sounded yet, when the map is covered and when the app goes to the background. The
/// map disappears only when the transition is over, so what is still due asks the stage first whether another
/// screen has taken it.
struct MapJourneyOverlay: View {
    private let script: MapReplayScript?
    private let token: Int
    private let anchors: [MapAnchor: Anchor<CGRect>]
    private let onLanding: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.gardenStage) private var stage
    /// The replay that is drawn now; nil when none runs and always when calm.
    @State private var replay: MapReplay?
    @State private var replayCount = 0
    @State private var work: Task<Void, Never>?
    /// False while a task screen covers the map, so that no clock runs unseen.
    @State private var isOnScreen = false

    init(script: MapReplayScript?, token: Int, anchors: [MapAnchor: Anchor<CGRect>], onLanding: @escaping () -> Void) {
        self.script = script
        self.token = token
        self.anchors = anchors
        self.onLanding = onLanding
    }

    var body: some View {
        let calm = reduceMotion || GardenStage.isFrozen
        GeometryReader { proxy in
            if let replay {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: scenePhase != .active || !isOnScreen)) { context in
                    frame(of: replay.script, at: context.date.timeIntervalSince(replay.origin), in: proxy)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { isOnScreen = true }
        .onDisappear {
            // A tapped stone pushes its task: the replay ends at once.
            isOnScreen = false
            end()
        }
        .onChange(of: token) { start(calm: calm) }
        .onChange(of: scenePhase) { _, phase in
            // Away from the app the replay is over: stars that did not land while the child was looking must not
            // ring in a row when the app comes back.
            if phase == .background { end() }
        }
    }

    // MARK: Running a script

    private func start(calm: Bool) {
        end()
        guard let script else { return }
        replayCount += 1
        let id = replayCount
        let origin = Date()
        if !calm { replay = MapReplay(id: id, script: script, origin: origin) }

        // What sounds, in order: a star at each landing, the tick with the padlock.
        var moments: [(time: Double, isLanding: Bool)] = []
        for (index, flight) in script.flights.enumerated() {
            let time = calm ? Juice.arrivalLead + MapPace.firstCue + MapPace.calmGap * Double(index) : flight.landing
            moments.append((time: time, isLanding: true))
        }
        if let unlockAt = script.unlockAt { moments.append((time: unlockAt, isLanding: false)) }
        moments.sort { $0.time < $1.time }

        // The map has claimed the stage just before it changed the token.
        let epoch = stage?.epoch
        work = Task { @MainActor in
            var lastStar = Date.distantPast
            for moment in moments {
                var due = origin.addingTimeInterval(moment.time)
                // A star that came late does not crowd the next one, whose ring the cue's own shortest interval
                // would then swallow.
                if moment.isLanding { due = max(due, lastStar.addingTimeInterval(MapPace.closestStars)) }
                // Asked again here: a cancellation may come between the end of the wait and this turn.
                guard await MapPace.wait(until: due), !Task.isCancelled else { return }
                guard stage?.epoch == epoch else { return end() }
                if moment.isLanding {
                    SoundCuePlayer.shared.play(.star)
                    lastStar = Date()
                    if !calm { onLanding() }
                } else {
                    SoundCuePlayer.shared.play(.tick)
                }
            }
            // The clock goes when the script is over.
            guard await MapPace.wait(until: origin.addingTimeInterval(script.duration + 0.4)) else { return }
            if replay?.id == id { replay = nil }
            work = nil
        }
    }

    private func end() {
        work?.cancel()
        work = nil
        replay = nil
    }

    // MARK: One frame

    /// The stars that are in the air and the padlock, `time` seconds into the script.
    @ViewBuilder
    private func frame(of script: MapReplayScript, at time: Double, in proxy: GeometryProxy) -> some View {
        let bounds = CGRect(origin: .zero, size: proxy.size)
        if let total = anchors[.total] {
            let home = proxy[total]
            ForEach(Array(script.flights.enumerated()), id: \.offset) { index, flight in
                if time >= flight.launch, time < flight.landing, let stars = anchors[.stars(flight.nodeID)] {
                    let row = proxy[stars]
                    // A star whose stone is scrolled out of sight is not drawn; its cue and its landing remain.
                    if bounds.intersects(row) {
                        let progress = (time - flight.launch) / (flight.landing - flight.launch)
                        flyingStar(from: MapPace.star(index, in: row), to: CGPoint(x: home.midX, y: home.midY), progress: progress)
                    }
                }
            }
        }
        if let unlockAt = script.unlockAt, let nodeID = script.unlockedNodeID, let stone = anchors[.stone(nodeID)],
           time >= unlockAt, time < unlockAt + MapPace.padlock {
            let frame = proxy[stone]
            if bounds.intersects(frame) {
                risingPadlock(over: frame, progress: (time - unlockAt) / MapPace.padlock)
            }
        }
    }

    /// One star on its shallow arc: a quadratic curve whose control point lies 60 pt above the middle of the way,
    /// with a half turn.
    private func flyingStar(from start: CGPoint, to end: CGPoint, progress: Double) -> some View {
        let eased = MapPace.smooth(progress)
        let control = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2 - 60)
        let rest = 1 - eased
        let x = rest * rest * start.x + 2 * rest * eased * control.x + eased * eased * end.x
        let y = rest * rest * start.y + 2 * rest * eased * control.y + eased * eased * end.y
        return Image(systemName: "star.fill")
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(GardenStyle.orange)
            .rotationEffect(.degrees(180 * eased))
            // It lifts off at the size of the stars in the row and is gone as it reaches the star of the total.
            .scaleEffect(0.8 + 0.2 * min(1, progress / 0.25))
            .opacity(min(1, (1 - progress) / 0.12))
            .position(x: x, y: y)
    }

    /// The open padlock that leaves the stone: it rises 14 pt, turns 12 degrees and fades.
    private func risingPadlock(over stone: CGRect, progress: Double) -> some View {
        let eased = MapPace.smooth(progress)
        return Image(systemName: "lock.open.fill")
            .font(.system(size: 26, weight: .bold))
            .foregroundStyle(GardenStyle.muted)
            .rotationEffect(.degrees(12 * eased))
            .opacity(min(1, progress / 0.1) * (1 - MapPace.smooth((progress - 0.35) / 0.65)))
            .position(x: stone.midX, y: stone.midY - 14 * eased)
    }
}

/// A replay on its way: its script and the moment from which the script's times count.
private struct MapReplay {
    let id: Int
    let script: MapReplayScript
    let origin: Date
}

/// The figures of the replay that the script does not carry, and its small helpers.
private enum MapPace {
    /// How long the rising padlock is drawn.
    static let padlock = 0.60
    /// When calm, the first star cue comes this long after the lead and the others a sixteenth apart, which the
    /// cue's own shortest interval lets through.
    static let firstCue = 0.05, calmGap = 0.17
    /// Two star cues are never asked for closer together than this, in seconds.
    static let closestStars = SoundCue.star.minimumInterval + 0.01

    /// The middle of star `index` in a row of three, where a flight lifts off.
    static func star(_ index: Int, in row: CGRect) -> CGPoint {
        let stars = Double(ChallengeRules.maximumStars)
        let place = Double(min(max(index, 0), ChallengeRules.maximumStars - 1))
        return CGPoint(x: row.minX + row.width * (place + 0.5) / stars, y: row.midY)
    }

    /// 0 at or below 0, 1 at or above 1, smooth in between.
    static func smooth(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// Sleeps until `date`; false when the task was cancelled meanwhile. The tolerance is stated, because the
    /// system's own would let a cue come late.
    static func wait(until date: Date) async -> Bool {
        let seconds = date.timeIntervalSinceNow
        if seconds > 0 { try? await Task.sleep(for: .seconds(seconds), tolerance: .milliseconds(5)) }
        return !Task.isCancelled
    }
}

// MARK: - A finished island

/// The five shore flowers of a finished island.
///
/// They stand whenever `isFinished` is true. An island that becomes finished while this view is alive keeps its
/// flowers back until `replayToken` changes, and then they scale in from their base, 60 ms apart: change the token
/// at the moment the island's bloom is due in a replay. Without that change they simply appear after a moment.
/// Place it as a view of the island's own stack, never inside an `overlay` or a `background` (see `IslandReveal`).
struct IslandBloom: View {
    private let isFinished: Bool
    private let replayToken: Int
    private let width: CGFloat
    private let height: CGFloat

    /// Where the flowers stand, as fractions of the island's width and height, and how large they are. The last one
    /// stands on the grass between the resting guide and the sign and is the smallest, because that gap is narrow.
    private static let flowers: [(x: CGFloat, y: CGFloat, size: CGFloat)] = [
        (0.22, 0.86, 28), (0.38, 0.90, 28), (0.62, 0.88, 30), (0.74, 0.30, 26), (0.34, 0.28, 24),
    ]
    private static let tints = [GardenStyle.petalPink, GardenStyle.sunGlow, GardenStyle.lilac]

    init(isFinished: Bool, replayToken: Int, width: CGFloat, height: CGFloat) {
        self.isFinished = isFinished
        self.replayToken = replayToken
        self.width = width
        self.height = height
    }

    var body: some View {
        IslandReveal(isFinished: isFinished, replayToken: replayToken) { calm, bloom in
            if calm {
                flowers(BloomPose())
            } else {
                KeyframeAnimator(initialValue: BloomPose(), trigger: bloom) { pose in
                    flowers(pose)
                } keyframes: { _ in
                    KeyframeTrack(\.first) { BloomPose.keyframes(after: 0) }
                    KeyframeTrack(\.second) { BloomPose.keyframes(after: 0.06) }
                    KeyframeTrack(\.third) { BloomPose.keyframes(after: 0.12) }
                    KeyframeTrack(\.fourth) { BloomPose.keyframes(after: 0.18) }
                    KeyframeTrack(\.fifth) { BloomPose.keyframes(after: 0.24) }
                }
            }
        }
        .frame(width: width, height: height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func flowers(_ pose: BloomPose) -> some View {
        let sizes = [pose.first, pose.second, pose.third, pose.fourth, pose.fifth]
        return ZStack {
            ForEach(Array(Self.flowers.enumerated()), id: \.offset) { index, flower in
                GardenFlower(tint: Self.tints[index % Self.tints.count], size: flower.size)
                    .scaleEffect(sizes[index], anchor: .bottom)
                    .position(x: flower.x * width, y: flower.y * height)
            }
        }
        .frame(width: width, height: height)
    }
}

/// The size of each of the five shore flowers: 1 when it stands.
private struct BloomPose {
    var first = 1.0, second = 1.0, third = 1.0, fourth = 1.0, fifth = 1.0

    /// From nothing to full size on the pop spring, after a rest of `delay` seconds. The last 0.02 s are a
    /// straight line to full size itself: a spring that is only cut off stops a little short of it, and the
    /// flower would stand a fraction of a point too small, drawn slightly soft, for as long as the map is shown.
    @KeyframeTrackContentBuilder<Double>
    static func keyframes(after delay: Double) -> some KeyframeTrackContent<Double> {
        MoveKeyframe(0.01)
        LinearKeyframe(0.01, duration: delay + 0.001)
        SpringKeyframe(1, duration: 0.43, spring: Spring(response: FeelSpring.pop.response, dampingRatio: FeelSpring.pop.damping))
        LinearKeyframe(1, duration: 0.02)
    }
}

/// The yellow pennant on the sign of a finished island: a 14 x 10 pt triangle on a 2 x 16 pt stick.
///
/// It stands whenever `isFinished` is true and rises in 0.4 s under the same rule as the island's shore flowers:
/// when `replayToken` changes for an island that has just been finished. It stands on the sign's top edge when it
/// is the sign's neighbour in a stack aligned to the top trailing corner and is given no height there:
/// `ZStack(alignment: .topTrailing) { sign; IslandPennant(...).frame(height: 0, alignment: .bottom) }`. Never
/// place it inside an `overlay` or a `background` (see `IslandReveal`).
struct IslandPennant: View {
    private let isFinished: Bool
    private let replayToken: Int

    init(isFinished: Bool, replayToken: Int) {
        self.isFinished = isFinished
        self.replayToken = replayToken
    }

    var body: some View {
        IslandReveal(isFinished: isFinished, replayToken: replayToken) { calm, bloom in
            if calm {
                pennant
            } else {
                KeyframeAnimator(initialValue: 0.0, trigger: bloom) { drop in
                    pennant.offset(y: drop)
                } keyframes: { _ in
                    MoveKeyframe(16)
                    CubicKeyframe(0, duration: 0.4)
                }
            }
        }
        .frame(width: 16, height: 16)
        // Whatever is still below the sign's edge is not seen, so the pennant comes up from behind the sign.
        .clipped()
        .alignmentGuide(.top) { $0[.bottom] }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var pennant: some View {
        Canvas { context, _ in
            var flag = Path()
            flag.move(to: CGPoint(x: 2, y: 0.5))
            flag.addLine(to: CGPoint(x: 16, y: 5.5))
            flag.addLine(to: CGPoint(x: 2, y: 10.5))
            flag.closeSubpath()
            context.fill(flag, with: .color(GardenStyle.yellow))
            context.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: 2, height: 16), cornerRadius: 1), with: .color(GardenStyle.soil))
        }
        .frame(width: 16, height: 16)
    }
}

/// Shows the mark of a finished island, and keeps it back while a replay is still to bring it.
///
/// An island that was finished long ago simply has its mark, whatever its `replayToken` does. One that becomes
/// finished while this view is alive (the map stays in the stack under the task) waits for the token: the mark is
/// not seen before it grows, and it grows when the token changes. It waits two and a half seconds at the most and
/// never when calm, and it gives up when the map is covered again, so the mark of a finished island cannot stay away.
///
/// The wait is counted from the moment the map appears, which this view learns from its own `onAppear`. That
/// holds for a view of a stack. On iPadOS 17.0 the content of an `overlay` or a `background` is also told that
/// it appears when it is updated while a pushed screen covers it: a mark placed that way begins its wait under
/// the task screen, stands before the child is back, and does not grow at the token.
private struct IslandReveal<Content: View>: View {
    let isFinished: Bool
    let replayToken: Int
    /// Draws the mark; `bloom` rises each time the mark is to grow in front of the child.
    @ViewBuilder let content: (_ calm: Bool, _ bloom: Int) -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isWaiting = false
    @State private var bloom = 0
    @State private var isOnScreen = false
    @State private var patience: Task<Void, Never>?

    var body: some View {
        let calm = reduceMotion || GardenStage.isFrozen
        ZStack {
            if isFinished {
                content(calm, bloom)
                    .opacity(isWaiting && !calm ? 0 : 1)
            }
        }
        .onAppear {
            isOnScreen = true
            if isWaiting { waitBriefly() }
        }
        .onDisappear {
            isOnScreen = false
            stopWaiting()
        }
        .onChange(of: isFinished) { was, isNow in
            if isNow && !was && !calm {
                isWaiting = true
                if isOnScreen { waitBriefly() }
            } else {
                stopWaiting()
            }
        }
        .onChange(of: replayToken) {
            guard isWaiting else { return }
            stopWaiting()
            bloom += 1
        }
    }

    private func stopWaiting() {
        patience?.cancel()
        patience = nil
        isWaiting = false
    }

    private func waitBriefly() {
        patience?.cancel()
        patience = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            patience = nil
            withAnimation(.easeOut(duration: 0.4)) { isWaiting = false }
        }
    }
}
