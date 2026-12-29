import SwiftUI

// The home garden (version 14): the child's solved count drawn as trees, bushes and flowers in
// three beds of five by two, with a digit plate under each bed. It grows in front of the child
// after a homecoming and plays its own count when tapped.
//
// The garden is a mirror of `solvedTotal` and nothing else: it stores nothing, promises nothing
// and names no goal. What VoiceOver and the tests read (the label of `home.garden`) comes from the
// stored count and is true from the first frame; only the drawing takes its time. A bed is a
// ten-frame: the back row fills from the left, then the front row, so five and ten are seen
// without counting. One bush shows its ten as ten blossoms and one tree as ten fruit, in two rows
// of five (flat discs of 2.6 pt, far below the size of a counted dot).
//
// The picture is one `Canvas` and has no idle motion. A clock exists only while a homecoming
// grows or a count plays; it pauses while the home screen is covered or the scene is inactive
// and is removed when the script is over.

/// The garden picture of the solved count, 288 x 164 pt times `scale`.
struct GardenPlot: View {
    static var showsDigits = true                          // lever: false leaves the beds without their digit plates

    /// The track on which the window's count-along counts the garden's plants: trees, then bushes, then flowers.
    fileprivate static let track = "home.garden"

    private let solved: Int
    private let homecoming: HomecomingScript?
    private let token: Int
    private let scale: CGFloat

    @AppStorage(StorageKey.speakNorwegian) private var soundOn = true
    @Environment(\.gardenStage) private var stage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.scenePhase) private var scenePhase

    /// The count the still picture shows, and the one it showed before.
    @State private var shown: Int
    @State private var previous: Int
    /// Rises with every change of `shown`; `blend` follows it, at once or as a cross-fade.
    @State private var generation = 0
    @State private var blend = 0.0
    /// The homecoming that is growing now; nil while the picture is still.
    @State private var growth: PlotGrowth?
    @State private var growthCount = 0
    /// The token of the last homecoming's notes, so that nothing but those notes is ever cancelled here. It is
    /// kept after the picture has come to rest, because a last chord may still ring when the child moves on.
    @State private var toneToken: Int?
    @State private var pending: Task<Void, Never>?
    /// False while a pushed screen covers the home screen, so that no clock runs unseen.
    @State private var isOnScreen = false
    @State private var swayToken = 0

    /// `homecoming` is replayed when `token` changes; without one the picture simply shows `solved`.
    init(solved: Int, homecoming: HomecomingScript?, token: Int, scale: CGFloat = 1) {
        self.solved = solved
        self.homecoming = homecoming
        self.token = token
        self.scale = scale
        _shown = State(initialValue: solved)
        _previous = State(initialValue: solved)
    }

    var body: some View {
        let calm = reduceMotion || GardenStage.isFrozen
        let corner = RoundedRectangle(cornerRadius: 24 * scale, style: .continuous)
        Group {
            if let stage {
                PlotLights(counter: stage.counter) { lighting in
                    frames(lighting: lighting, calm: calm)
                }
            } else {
                frames(lighting: nil, calm: calm)
            }
        }
        .frame(width: GardenPlotLayout.width * scale, height: GardenPlotLayout.height * scale)
        .clipShape(corner)
        .overlay {
            // A white edge like the edge of a card, and the hairline of the home screen's panels round it, which
            // still shows where the picture ends when the sky is flat paper on paper.
            corner.strokeBorder(.white, lineWidth: 2.5 * scale)
            corner.strokeBorder(GardenStyle.lightLine, lineWidth: 1)
        }
        .contentShape(corner)
        .onTapGesture { tapped() }
        .onAppear { isOnScreen = true }
        .onDisappear {
            isOnScreen = false
            settle()
        }
        .onChange(of: token) { arrive(calm: calm) }
        .onChange(of: homecoming == nil) { _, isGone in
            if isGone { settle() }
        }
        .onChange(of: solved) {
            if growth == nil && pending == nil {
                // Without a homecoming a new count (a reset in Settings, another window) is simply shown, with a
                // short fade when it happens in front of the child.
                show(solved, fade: isOnScreen ? 0.2 : 0)
            } else if let homecoming, GardenCount(solved: homecoming.to) != GardenCount(solved: solved) {
                // A homecoming has its own end, but only while it still ends at the count: once the count has
                // moved on under it (another window), the picture goes straight to what is true now.
                settle()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel(label)
        .accessibilityIdentifier("home.garden")
        .countAction(Self.track) { countPlan }
    }

    private func frames(lighting: BeadLighting?, calm: Bool) -> some View {
        PlotFrames(
            shown: GardenCount(solved: shown),
            previous: GardenCount(solved: previous),
            generation: generation,
            blend: blend,
            growth: growth,
            lighting: lighting,
            calm: calm,
            flatSky: colorSchemeContrast == .increased,
            scale: scale,
            isPaused: scenePhase != .active || !isOnScreen,
            swayToken: swayToken,
            countBegan: settle
        )
    }

    /// What VoiceOver reads: the plants that are drawn. The picture has room for 999, so beyond that the
    /// sentence with the solved count itself follows, and the label still states the true number.
    private var label: String {
        let plants = GameCopy.garden(GardenCount(solved: solved))
        guard solved > GardenCount.maximum else { return plants }
        return plants + " " + GameCopy.tasksSolved(solved) + "."
    }

    /// The count of the plants that are drawn; nil when there is none.
    private var countPlan: TonePlan? {
        let count = GardenCount(solved: solved)
        guard count.plants > 0 else { return nil }
        return TonePlan.total(hundreds: count.hundreds, tens: count.tens, ones: count.ones)
    }

    // MARK: The still picture

    /// Shows `count`: at once, or as a cross-fade of `fade` seconds (opacity only, so it is also the calm way).
    private func show(_ count: Int, fade: Double) {
        guard count != shown else { return }
        previous = shown
        shown = count
        generation += 1
        let target = Double(generation)
        if fade > 0 {
            withAnimation(.easeInOut(duration: fade)) { blend = target }
        } else {
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) { blend = target }
        }
    }

    // MARK: The homecoming

    /// A new arrival: its notes start now (they begin with the arrival's lead), and the picture replays the
    /// script. When calm, the picture goes from the old count to the new one with a fade instead.
    private func arrive(calm: Bool) {
        settle()
        guard let script = homecoming else { return }
        growthCount += 1
        let id = growthCount
        // The picture's time begins now, before the notes are handed over, so that their answer finds it.
        if !calm { growth = PlotGrowth(id: id, script: script, origin: Date()) }
        let result = GardenMusic.shared.play(script.plan, automatic: true) { date in
            // The notes are heard a little after they are handed over. The picture follows them, unless it has
            // already begun to move.
            guard let date, let running = growth, running.id == id,
                  Date().timeIntervalSince(running.origin) < Juice.arrivalLead else { return }
            growth?.origin = date
        }
        if case .played(let played) = result { toneToken = played }
        if calm {
            show(script.from, fade: 0)
            pending = Task { @MainActor in
                // One turn later, so that the old picture is there to fade from.
                await Task.yield()
                guard !Task.isCancelled else { return }
                pending = nil
                show(solved, fade: 0.4)
            }
        } else {
            pending = Task { @MainActor in
                // The clock goes when the script is over and its last plant has come to rest.
                while let running = growth, running.id == id {
                    let left = running.origin.addingTimeInterval(script.duration + 0.4).timeIntervalSinceNow
                    if left <= 0 { break }
                    try? await Task.sleep(for: .seconds(left))
                    if Task.isCancelled { return }
                }
                guard growth?.id == id else { return }
                pending = nil
                growth = nil
                show(solved, fade: 0)
            }
        }
    }

    /// Ends a homecoming at once: the final picture, no clock, and its own notes faded out.
    private func settle() {
        pending?.cancel()
        pending = nil
        if let toneToken {
            GardenMusic.shared.cancelTones(toneToken)
        }
        toneToken = nil
        growth = nil
        show(solved, fade: 0)
    }

    // MARK: The tap

    /// A tap plays the plants that are drawn, and a second tap stops them. An empty garden has nothing to count:
    /// its tufts sway and the paper cue answers.
    private func tapped() {
        let count = GardenCount(solved: solved)
        guard count.plants > 0 else {
            swayToken += 1
            SoundCuePlayer.shared.play(.paper, enabled: soundOn)
            return
        }
        guard let counter = stage?.counter, let plan = countPlan else { return }
        if counter.runningTracks.contains(Self.track) {
            counter.cancel()
        } else {
            // What is counted must be what is seen, so a homecoming that is still growing is finished first.
            settle()
            counter.run(plan, start: .now, soundOn: soundOn, automatic: false)
        }
    }
}

// MARK: - Frames

/// A homecoming on its way: its script and the moment from which the script's times count.
private struct PlotGrowth: Equatable {
    let id: Int
    let script: HomecomingScript
    var origin: Date
}

/// Observes the window's count-along in a view of its own, so that a step of a count draws the garden again and
/// nothing else on the home screen.
private struct PlotLights<Content: View>: View {
    @ObservedObject var counter: CountAlong
    @ViewBuilder let content: (BeadLighting?) -> Content

    var body: some View {
        content(counter.lighting[GardenPlot.track])
    }
}

/// Chooses what draws the garden: a clock while it grows or counts with motion, one animator with a trigger for
/// the tufts of an empty garden, and otherwise a still picture.
private struct PlotFrames: View {
    let shown: GardenCount
    let previous: GardenCount
    let generation: Int
    let blend: Double
    let growth: PlotGrowth?
    let lighting: BeadLighting?
    let calm: Bool
    let flatSky: Bool
    let scale: CGFloat
    let isPaused: Bool
    let swayToken: Int
    /// Called when a count begins while a homecoming still grows. A tap ends the homecoming before it counts; a
    /// count that is asked for in another way (the action that VoiceOver offers) must find the same picture, or
    /// plants would be sounded that are not drawn yet.
    let countBegan: () -> Void

    /// When the count's latest step began: the plants of that step nod from here.
    @State private var stepStart = Date.distantPast

    var body: some View {
        picture
            .onChange(of: lighting?.beat) { _, beat in
                guard beat != nil else { return }
                stepStart = Date()
                if growth != nil, lighting?.dims == true { countBegan() }
            }
    }

    @ViewBuilder
    private var picture: some View {
        if let growth {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: isPaused)) { context in
                PlotCanvas(frame: .growing(growth.script, at: context.date.timeIntervalSince(growth.origin)),
                           flatSky: flatSky, scale: scale)
            }
        } else if let lighting, !calm, !lighting.pulse.isEmpty {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: isPaused)) { context in
                PlotCanvas(frame: .counting(shown, pulse: lighting.pulse, age: context.date.timeIntervalSince(stepStart)),
                           flatSky: flatSky, scale: scale)
            }
        } else if shown.plants == 0, !calm {
            KeyframeAnimator(initialValue: TuftSway(), trigger: swayToken) { sway in
                still(waitingFrom: nil, tufts: sway)
            } keyframes: { _ in
                KeyframeTrack(\.first) { TuftSway.keyframes(after: 0) }
                KeyframeTrack(\.second) { TuftSway.keyframes(after: NumberTones.eighth) }
                KeyframeTrack(\.third) { TuftSway.keyframes(after: 2 * NumberTones.eighth) }
            }
        } else {
            // When calm, a count is shown by opacity instead of nods: the plants that are not counted yet wait at 0.55.
            still(waitingFrom: calm ? lighting.flatMap { $0.dims ? $0.lit : nil } : nil, tufts: TuftSway())
        }
    }

    private func still(waitingFrom: Int?, tufts: TuftSway) -> StillPlot {
        StillPlot(shown: shown, previous: previous, generation: generation, blend: blend,
                  waitingFrom: waitingFrom, tufts: tufts, flatSky: flatSky, scale: scale)
    }
}

/// How far each of the three tufts leans, in degrees.
private struct TuftSway {
    var first = 0.0, second = 0.0, third = 0.0

    /// One sway of 8 degrees and back, after a rest of `delay` seconds.
    @KeyframeTrackContentBuilder<Double>
    static func keyframes(after delay: Double) -> some KeyframeTrackContent<Double> {
        LinearKeyframe(0, duration: max(delay, 0.001))
        CubicKeyframe(8, duration: 0.10)
        CubicKeyframe(-4, duration: 0.12)
        CubicKeyframe(0, duration: 0.10)
    }
}

/// The picture while nothing grows. `blend` is animatable, so a change of the count can cross-fade inside the
/// one canvas: it runs from `generation - 1` (the previous count) to `generation` (the count that is shown).
private struct StillPlot: View, Animatable {
    let shown: GardenCount
    let previous: GardenCount
    let generation: Int
    var blend: Double
    let waitingFrom: Int?
    let tufts: TuftSway
    let flatSky: Bool
    let scale: CGFloat

    var animatableData: Double {
        get { blend }
        set { blend = newValue }
    }

    var body: some View {
        let presence = min(max(blend - Double(generation - 1), 0), 1)
        var frame = PlotFrame(count: shown)
        if presence < 1 {
            frame.under = previous
            frame.presence = presence
        }
        frame.waitingFrom = waitingFrom
        frame.tufts = tufts
        return PlotCanvas(frame: frame, flatSky: flatSky, scale: scale)
    }
}

/// The one canvas: the picture's own 288 x 164 points, scaled as a whole.
private struct PlotCanvas: View {
    let frame: PlotFrame
    let flatSky: Bool
    let scale: CGFloat

    var body: some View {
        Canvas { context, _ in
            context.scaleBy(x: scale, y: scale)
            PlotPainter.draw(frame, in: &context, flatSky: flatSky, digits: GardenPlot.showsDigits)
        }
    }
}

// MARK: - One drawing

/// How one plant is drawn: its size about its base, its lean in degrees and its opacity.
private struct PlantLook {
    var scale = 1.0, lean = 0.0, opacity = 1.0
}

/// A plant on its way into a bundle: drawn away from its place in the bed.
private struct PlantTraveller {
    let bed: GardenPlotLayout.Bed
    let index: Int
    let x: Double, y: Double
    let look: PlantLook
}

/// Everything one drawing of the garden needs.
private struct PlotFrame {
    /// The plants and the digits that are shown.
    var count: GardenCount
    /// The count that fades out underneath, and how much of `count` is there (1: all of it).
    var under: GardenCount?
    var presence = 1.0
    /// The looks of single plants, by bed and place; a plant without an entry stands as it is.
    var looks: [GardenPlotLayout.Bed: [Int: PlantLook]] = [:]
    var travellers: [PlantTraveller] = []
    /// The outline round ten plants that become one.
    var outline: PlotOutline?
    var tufts = TuftSway()
    /// Plants from this place on (trees, then bushes, then flowers) wait at 0.55: the calm picture of a count.
    var waitingFrom: Int?

    /// The picture of a homecoming `time` seconds after its start.
    static func growing(_ script: HomecomingScript, at time: Double) -> PlotFrame {
        var frame = PlotFrame(count: script.count(at: time))
        let old = GardenCount(solved: script.from)
        var trees = old.hundreds, bushes = old.tens, flowers = old.ones
        for step in script.steps where time >= step.start {
            let age = time - step.start
            switch step.kind {
            case .sprout(let count):
                let look = PlantLook(scale: PlotMotion.sprout(age))
                for place in flowers..<(flowers + count) { frame.looks[.flowers, default: [:]][place] = look }
                flowers += count
            case .bushes(let count):
                let look = PlantLook(scale: PlotMotion.sprout(age))
                for place in bushes..<(bushes + count) { frame.looks[.bushes, default: [:]][place] = look }
                bushes += count
            case .bundleTen:
                // First the ten flowers stand under their outline; then they gather into the next free bush.
                let hold = step.length / 2
                if age < hold {
                    frame.outline = PlotOutline(bed: .flowers, opacity: min(1, age / PlotMotion.outlineIn))
                } else {
                    frame.gather(.flowers, into: .bushes, place: bushes, age: age - hold,
                                 outline: max(0, 1 - (age - hold) / PlotMotion.outlineOut))
                    flowers -= 10
                    bushes += 1
                }
            case .bundleHundred:
                // Ten bushes do the same in one step: the outline comes and goes while they gather into a tree.
                let rising = min(1, age / PlotMotion.outlineIn)
                let falling = max(0, 1 - (age - PlotMotion.outlineIn) / PlotMotion.outlineOut)
                frame.gather(.bushes, into: .trees, place: trees, age: age, outline: min(rising, falling))
                bushes -= 10
                trees += 1
            case .settle:
                // So much grew that nothing is counted out: the old picture gives way to the new one.
                frame.under = old
                frame.presence = PlotMotion.smooth(age / step.length)
            }
        }
        return frame
    }

    /// The picture of a count that plays: the plants of the step that sounds now nod and come back.
    static func counting(_ count: GardenCount, pulse: Range<Int>, age: Double) -> PlotFrame {
        var frame = PlotFrame(count: count)
        let lean = PlotMotion.nod(age)
        guard lean != 0 else { return frame }
        for position in pulse {
            guard let (bed, place) = frame.plant(at: position) else { continue }
            frame.looks[bed, default: [:]][place] = PlantLook(lean: lean)
        }
        return frame
    }

    /// The bed and place of the plant that a count reaches at `position`: trees first, then bushes, then flowers.
    func plant(at position: Int) -> (GardenPlotLayout.Bed, Int)? {
        var place = position
        for (bed, plants) in [(GardenPlotLayout.Bed.trees, count.hundreds), (.bushes, count.tens), (.flowers, count.ones)] {
            if place < plants { return place >= 0 ? (bed, place) : nil }
            place -= plants
        }
        return nil
    }

    /// Ten plants of `bed` slide to `place` in the next bed and shrink to 0.4 (ease-in, 0.3 s), while the plant
    /// they become scales in there from 0.3 on the pop spring. Their outline closes in with them as it fades.
    private mutating func gather(_ bed: GardenPlotLayout.Bed, into target: GardenPlotLayout.Bed, place: Int, age: Double,
                                 outline opacity: Double) {
        let goal = GardenPlotLayout.base(target, index: place)
        let progress = min(max(age / PlotMotion.gather, 0), 1)
        let eased = progress * progress
        if progress < 1 {
            let look = PlantLook(scale: 1 - 0.6 * eased, opacity: 1 - PlotMotion.smooth((progress - 0.6) / 0.4))
            for index in 0..<10 {
                let start = GardenPlotLayout.base(bed, index: index)
                travellers.append(PlantTraveller(bed: bed, index: index,
                                                 x: start.x + (goal.x - start.x) * eased,
                                                 y: start.y + (goal.y - start.y) * eased, look: look))
            }
        }
        if opacity > 0 {
            outline = PlotOutline(bed: bed, opacity: opacity, pull: eased, towardsX: goal.x, towardsY: goal.y)
        }
        looks[target, default: [:]][place] = PlantLook(scale: 0.3 + 0.7 * PlotMotion.response(of: .pop, at: age))
    }
}

/// The outline round the ten plants of a bed that become one: its opacity, and how far it has closed in on the
/// place of the plant they become (0: round the whole bed).
private struct PlotOutline {
    let bed: GardenPlotLayout.Bed
    let opacity: Double
    var pull = 0.0
    var towardsX = 0.0, towardsY = 0.0
}

/// The curves of the garden's motion, as plain functions of time so that a frame can be drawn for any instant.
private enum PlotMotion {
    /// The outline round ten plants fades in and out in these times; the plants gather in `gather` seconds.
    static let outlineIn = 0.12, outlineOut = 0.2, gather = 0.3

    /// A new plant's size, `age` seconds after it broke through: from 0.1 about its base with a damped overshoot,
    /// at rest after 0.3 s.
    static func sprout(_ age: Double) -> Double {
        guard age > 0 else { return 0.1 }
        guard age < 0.6 else { return 1 }
        return 0.1 + 0.9 * (1 - exp(-9 * age) * cos(14 * age))
    }

    /// The lean of a plant that nods on its note: 8 degrees and back within 0.3 s.
    static func nod(_ age: Double) -> Double {
        guard age > 0, age < 0.3 else { return 0 }
        return 8 * sin(.pi * age / 0.3)
    }

    /// The step response of a spring: from 0 towards 1 with the spring's own overshoot.
    static func response(of spring: FeelSpring, at time: Double) -> Double {
        guard time > 0, spring.response > 0 else { return 0 }
        let damping = min(max(spring.damping, 0), 0.999)
        let root = (1 - damping * damping).squareRoot()
        let speed = 2 * Double.pi / spring.response
        return 1 - exp(-damping * speed * time) * (cos(root * speed * time) + damping / root * sin(root * speed * time))
    }

    /// 0 at or below 0, 1 at or above 1, smooth in between.
    static func smooth(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        return t * t * (3 - 2 * t)
    }
}

// MARK: - Painting

/// Draws the garden in its own 288 x 164 points, in the style of the garden's other plants: flat fills, a thin
/// `leafDeep` outline, no gradients and no faces.
private enum PlotPainter {
    /// Daisies and tulips alternate in the colours of the garden's flower beds.
    private static let daisyPetals: [Color] = [GardenStyle.petalPink, Color.white.opacity(0.95), GardenStyle.lilac]
    private static let tulipPetals: [Color] = [GardenStyle.petalRed, GardenStyle.lilac, GardenStyle.orangeSoft]
    /// The blossoms of a bush have one colour, which changes from bush to bush.
    private static let blossoms: [Color] = [GardenStyle.petalPink, Color.white.opacity(0.95), GardenStyle.sunGlow, GardenStyle.lilac]

    /// A flower as tall as its 15 pt place allows; a blossom or a fruit, far below the size of a counted dot.
    private static let flowerSize = 16.0, discSize = 2.6
    /// Where the sky ends at its lowest and where the grass begins.
    private static let skyline = 62.0, grassLine = 88.0

    static func draw(_ frame: PlotFrame, in context: inout GraphicsContext, flatSky: Bool, digits: Bool) {
        ground(in: &context, flatSky: flatSky)
        tufts(frame.tufts, in: &context)
        guard let under = frame.under, frame.presence < 1 else {
            picture(frame, in: &context, digits: digits)
            return
        }
        // A cross-fade: both pictures are added up in one layer, each with its share, and the sum is laid on the
        // ground. A plant that stands in both is whole throughout; only what comes or goes is faint.
        context.drawLayer { sum in
            var old = sum
            old.opacity = 1 - frame.presence
            old.drawLayer { layer in picture(PlotFrame(count: under), in: &layer, digits: digits) }
            var new = sum
            new.opacity = frame.presence
            new.blendMode = .plusLighter
            new.drawLayer { layer in picture(frame, in: &layer, digits: digits) }
        }
    }

    /// The plants of a frame, the outline of a bundle and the digit plates.
    private static func picture(_ frame: PlotFrame, in context: inout GraphicsContext, digits: Bool) {
        plants(frame, in: &context)
        if let outline = frame.outline, outline.opacity > 0 {
            self.outline(outline, in: &context)
        }
        if digits { plates(frame.count, in: &context) }
    }

    // MARK: Ground

    /// Sky, a back ridge, grass and the three beds of bare soil.
    private static func ground(in context: inout GraphicsContext, flatSky: Bool) {
        let width = GardenPlotLayout.width, height = GardenPlotLayout.height
        let whole = Path(CGRect(x: 0, y: 0, width: width, height: height))
        if flatSky {
            context.fill(whole, with: .color(GardenStyle.paper))
        } else {
            context.fill(whole, with: .linearGradient(
                Gradient(colors: [GardenStyle.skyPale, GardenStyle.skyGlow]),
                startPoint: .zero,
                endPoint: CGPoint(x: 0, y: skyline + 6)
            ))
        }

        // The back ridge: its crest touches the skyline a third of the way across and falls a little to both sides.
        var ridge = Path()
        ridge.move(to: CGPoint(x: 0, y: skyline + 6.5))
        ridge.addCurve(
            to: CGPoint(x: width, y: skyline + 4),
            control1: CGPoint(x: 0.30 * width, y: skyline - 10),
            control2: CGPoint(x: 0.70 * width, y: skyline + 12)
        )
        ridge.addLine(to: CGPoint(x: width, y: height))
        ridge.addLine(to: CGPoint(x: 0, y: height))
        ridge.closeSubpath()
        context.fill(ridge, with: .color(GardenStyle.hillMid))

        // The near grass meets the ridge in the gentle wave of the garden's meadow.
        var grass = Path()
        grass.move(to: CGPoint(x: 0, y: grassEdge(0)))
        var x = 0.0
        while x < width {
            x = min(x + 6, width)
            grass.addLine(to: CGPoint(x: x, y: grassEdge(x)))
        }
        grass.addLine(to: CGPoint(x: width, y: height))
        grass.addLine(to: CGPoint(x: 0, y: height))
        grass.closeSubpath()
        context.fill(grass, with: .color(GardenStyle.hillNear))

        // One patch of bare soil per bed with a shallow hollow for each of its ten places, five by two: a bed is
        // seen as a frame of ten also where nothing grows yet. The three patches share their top and bottom
        // edges, like the columns of a place-value table.
        let top = GardenPlotLayout.base(.trees, index: 0).y - 4
        for bed in GardenPlotLayout.Bed.allCases {
            let first = GardenPlotLayout.base(bed, index: 0), second = GardenPlotLayout.base(bed, index: 1)
            let front = GardenPlotLayout.base(bed, index: 5)
            let pitch = second.x - first.x
            let left = first.x - pitch / 2 + 0.5, width = 5 * pitch - 1
            let soil = Path(roundedRect: CGRect(x: left, y: top, width: width, height: front.y + 3.5 - top), cornerRadius: 6)
            context.fill(soil, with: .color(GardenStyle.soilLight))
            context.stroke(soil, with: .color(GardenStyle.soil), lineWidth: 1)
            for place in 0..<10 {
                let base = GardenPlotLayout.base(bed, index: place)
                let hollow = Path(roundedRect: CGRect(x: base.x - pitch / 2 + 2, y: base.y - 1, width: pitch - 4, height: 3), cornerRadius: 1.5)
                context.fill(hollow, with: .color(GardenStyle.soil.opacity(0.32)))
            }
        }
    }

    private static func grassEdge(_ x: Double) -> Double {
        grassLine + 1.6 * sin(x / 34) + 0.8 * sin(x / 9 + 1)
    }

    /// Three tufts of grass, two between the beds and one further back, where no plant ever stands: all that
    /// grows in an empty garden.
    private static func tufts(_ sway: TuftSway, in context: inout GraphicsContext) {
        let places: [(x: Double, y: Double, size: Double, lean: Double)] = [
            (103, 107, 14, sway.first), (204, 107, 13, sway.second), (264, 99, 11, sway.third),
        ]
        for place in places {
            GardenFlower.drawTuft(in: &context, base: CGPoint(x: place.x, y: place.y), size: place.size, sway: .degrees(place.lean))
        }
    }

    // MARK: Plants

    /// Every plant of the frame, bed by bed, the back row before the front row; then the plants on their way
    /// into a bundle.
    private static func plants(_ frame: PlotFrame, in context: inout GraphicsContext) {
        var position = 0
        let beds: [(GardenPlotLayout.Bed, Int)] = [(.trees, frame.count.hundreds), (.bushes, frame.count.tens), (.flowers, frame.count.ones)]
        for (bed, count) in beds {
            for place in 0..<min(max(count, 0), 10) {
                var look = frame.looks[bed]?[place] ?? PlantLook()
                if let waitingFrom = frame.waitingFrom, position >= waitingFrom { look.opacity *= 0.55 }
                let base = GardenPlotLayout.base(bed, index: place)
                plant(bed, place: place, x: base.x, y: base.y, look: look, in: &context)
                position += 1
            }
        }
        for traveller in frame.travellers {
            plant(traveller.bed, place: traveller.index, x: traveller.x, y: traveller.y, look: traveller.look, in: &context)
        }
    }

    private static func plant(_ bed: GardenPlotLayout.Bed, place: Int, x: Double, y: Double, look: PlantLook,
                              in context: inout GraphicsContext) {
        guard look.opacity > 0, look.scale > 0 else { return }
        func draw(in context: inout GraphicsContext) {
            context.translateBy(x: x, y: y)
            context.rotate(by: .degrees(look.lean))
            context.scaleBy(x: look.scale, y: look.scale)
            switch bed {
            case .trees: tree(in: &context)
            case .bushes: bush(place, in: &context)
            case .flowers: flower(place, in: &context)
            }
        }
        var plant = context
        if look.opacity < 1 {
            // A faint plant is drawn as a whole and then made faint, or the outlines inside it would show through.
            plant.opacity = context.opacity * look.opacity
            plant.drawLayer { layer in draw(in: &layer) }
        } else {
            draw(in: &plant)
        }
    }

    /// A daisy or a tulip from the garden's own flowers, rooted at the origin.
    private static func flower(_ place: Int, in context: inout GraphicsContext) {
        let colour = (place / 2) % 3
        if place % 2 == 0 {
            GardenFlower.drawDaisy(in: &context, base: .zero, size: flowerSize, petal: daisyPetals[colour], sway: .zero)
        } else {
            GardenFlower.drawTulip(in: &context, base: .zero, size: flowerSize, petal: tulipPetals[colour], sway: .zero)
        }
    }

    /// A bush, 18 x 15 pt, rooted at the origin: three overlapping leaf ellipses with one outline round all of
    /// them, and its ten as ten blossoms in two rows of five.
    private static func bush(_ place: Int, in context: inout GraphicsContext) {
        let lobes = [
            Path(ellipseIn: CGRect(x: -8, y: -12.6, width: 8.8, height: 12.1)),
            Path(ellipseIn: CGRect(x: -0.8, y: -12.6, width: 8.8, height: 12.1)),
            Path(ellipseIn: CGRect(x: -6.2, y: -14, width: 12.4, height: 13.2)),
        ]
        // Stroked first and filled afterwards, only the outer half of each stroke stays: one outline for the whole bush.
        for lobe in lobes { context.stroke(lobe, with: .color(GardenStyle.leafDeep), lineWidth: 2) }
        for lobe in lobes { context.fill(lobe, with: .color(GardenStyle.leaf)) }
        tenDiscs(rows: [-8.7, -4.9], spacing: 3.2, colour: blossoms[place % blossoms.count], in: &context)
    }

    /// A tree, 18 x 38 pt, rooted at the origin: a soil trunk under a crown of two ellipses, and its ten tens as
    /// ten fruit in two rows of five.
    private static func tree(in context: inout GraphicsContext) {
        // A long trunk and a compact crown: a tree of the back row still shows its trunk above the crown of the
        // tree that stands in front of it, so two rows are seen as two rows.
        var trunk = Path()
        trunk.move(to: CGPoint(x: 0, y: -0.5))
        trunk.addLine(to: CGPoint(x: 0, y: -20))
        context.stroke(trunk, with: .color(GardenStyle.soilDeep), style: StrokeStyle(lineWidth: 4.6, lineCap: .round))
        context.stroke(trunk, with: .color(GardenStyle.soil), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))

        let lower = Path(ellipseIn: CGRect(x: -8, y: -30.5, width: 16, height: 14))
        let upper = Path(ellipseIn: CGRect(x: -6.2, y: -37, width: 12.4, height: 12.5))
        context.stroke(lower, with: .color(GardenStyle.leafDeep), lineWidth: 2)
        context.stroke(upper, with: .color(GardenStyle.leafDeep), lineWidth: 2)
        context.fill(lower, with: .color(GardenStyle.hillNear))
        context.fill(upper, with: .color(GardenStyle.hillMid))
        tenDiscs(rows: [-25.3, -21.3], spacing: 3.1, colour: GardenStyle.petalRed, in: &context)
    }

    /// Ten flat discs in two rows of five about the plant's middle line.
    private static func tenDiscs(rows: [Double], spacing: Double, colour: Color, in context: inout GraphicsContext) {
        for row in rows {
            for column in -2...2 {
                let disc = CGRect(x: Double(column) * spacing - discSize / 2, y: row - discSize / 2, width: discSize, height: discSize)
                context.fill(Path(ellipseIn: disc), with: .color(colour))
            }
        }
    }

    // MARK: Marks

    /// The outline round the ten plants of a bed that become one: a rounded yellow line, as round a ten elsewhere
    /// in the app.
    private static func outline(_ outline: PlotOutline, in context: inout GraphicsContext) {
        let first = GardenPlotLayout.base(outline.bed, index: 0), second = GardenPlotLayout.base(outline.bed, index: 1)
        let front = GardenPlotLayout.base(outline.bed, index: 5)
        let pitch = second.x - first.x
        let keep = 1 - outline.pull
        // Every edge moves towards the place where the plants gather, by the share they have covered themselves.
        let minX = outline.towardsX + (first.x - pitch / 2 - 1.5 - outline.towardsX) * keep
        let maxX = outline.towardsX + (first.x + 4.5 * pitch + 1.5 - outline.towardsX) * keep
        let minY = outline.towardsY + (first.y - 17.5 - outline.towardsY) * keep
        let maxY = outline.towardsY + (front.y + 4 - outline.towardsY) * keep
        let rect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        context.stroke(Path(roundedRect: rect, cornerRadius: 8 * keep),
                       with: .color(GardenStyle.yellow.opacity(0.9 * outline.opacity)), lineWidth: 2)
    }

    /// A white plate with its digit under every bed whose place, or a higher place, is not zero.
    private static func plates(_ count: GardenCount, in context: inout GraphicsContext) {
        let digits = [(GardenPlotLayout.Bed.trees, count.hundreds), (.bushes, count.tens), (.flowers, count.ones)]
        var leading = true
        for (bed, digit) in digits {
            if digit != 0 { leading = false }
            guard !leading else { continue }
            let centre = GardenPlotLayout.plate(bed)
            let plate = Path(roundedRect: CGRect(x: centre.x - 11, y: centre.y - 8, width: 22, height: 16), cornerRadius: 5)
            context.fill(plate, with: .color(.white))
            context.stroke(plate, with: .color(GardenStyle.lightLine), lineWidth: 1)
            context.draw(
                Text(verbatim: String(digit)).font(.display(13)).foregroundStyle(GardenStyle.ink),
                at: CGPoint(x: centre.x, y: centre.y)
            )
        }
    }
}
