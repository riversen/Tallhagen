import SwiftUI

// Talløyene: the map of garden islands in a pond. Islands run from left to right in a
// horizontal scroll (landscape first; portrait scrolls the same way), each hosted by one of the
// four guides and carrying its numbered stepping stones: a padlock while locked, the number
// once open, and the earned stars underneath once complete. Stepping-stone paths join the
// nodes and the islands. The map is textless apart from the island names on their signs and
// the title; every node is spoken through its accessibility label and the narration. Content
// and unlock rules live in MathLogic.swift (`IslandMap`, `MapProgress`), the places of the stones
// and of the guide in GardenLedger.swift (`MapStops`).
//
// The map remembers what it last showed. When the child comes back from a task, what was gained is
// replayed on top of a map that already shows its final state (MapJourney.swift); this file keeps
// the time of what the map itself moves: the opened number, the guide's trick, the island's bloom.

/// Navigation value for the map itself (nodes navigate by `MapNode`).
enum MapRoute: Hashable {
    case map
}

struct IslandMapView: View {
    @AppStorage(StorageKey.islandStars) private var storedStars = ""
    @AppStorage(StorageKey.speakNorwegian) private var voice = true
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.gardenStage) private var stage
    @ObservedObject private var narrator = NorwegianVoice.shared

    /// True once the welcome has been read in this visit to the map; later appearances name only the next stone.
    /// With sound off, or while VoiceOver runs, nothing is read, and the welcome keeps its turn.
    @State private var hasNarrated = false
    /// The progress that the map last showed; nil until it has appeared once. It lives in memory only, so
    /// nothing is replayed at the first appearance of a visit.
    @State private var seenProgress: MapProgress?
    /// What was gained since then, for the overlay that draws it, and the token that starts it.
    @State private var replay: MapReplayScript?
    @State private var replayToken = 0
    /// The moments of a replay that the map's own views answer; cancelled when the map is left or covered.
    @State private var timetable: Task<Void, Never>?
    /// What the timetable raises: the pop of a stone's number by stone, the guide's trick by island, and the bloom.
    /// The counts only ever rise, because a view plays for every change of its own.
    @State private var numberPops: [String: Int] = [:]
    @State private var guideTricks: [String: Int] = [:]
    @State private var bloomToken = 0
    /// How many flying stars have reached the total: its star bounces for each.
    @State private var landings = 0
    /// The stage's epoch while the map holds it.
    @State private var stageEpoch = 0
    /// How far the row of islands is scrolled, so that the map does not move on by itself under a child who has
    /// moved it. Never read while drawing: the map is not drawn again when it is scrolled.
    @State private var rowOffset: CGFloat = 0
    /// True while the row glides from a finished island to the next one.
    @State private var rowGlides = false
    /// How long an island that has just been finished stays in the middle after its bloom has begun, in seconds.
    private static let bloomShown = 1.4

    private let map = IslandMap.standard

    private var progress: MapProgress { MapProgress(serialized: storedStars) }
    private var islandWidth: CGFloat { horizontalSizeClass == .compact ? 300 : 360 }

    /// Islands with more than four stones grow, so the stones keep the spacing of a four-stone
    /// island (about 70 pt, 58 in the compact width class) and never overlap.
    private func width(of island: Island) -> CGFloat {
        let pitch: CGFloat = horizontalSizeClass == .compact ? 58 : 70
        return max(islandWidth, CGFloat(max(island.nodes.count - 1, 1)) * pitch / CGFloat(MapStops.spanFraction))
    }

    var body: some View {
        ZStack {
            GardenBackground(style: .game(GardenStyle.blue))

            VStack(alignment: .leading, spacing: 0) {
                strip
                    .padding(.horizontal, 26)
                    .padding(.top, 23)
                    .padding(.bottom, 12)

                // The pond sits in the middle of whatever height is left (the safe central
                // area), so portrait and landscape both centre the island row.
                Spacer(minLength: 0)

                ScrollViewReader { scroller in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .center, spacing: 0) {
                            ForEach(map.islands) { island in
                                IslandView(
                                    island: island,
                                    map: map,
                                    progress: progress,
                                    isFirst: island.id == map.islands.first?.id,
                                    isLast: island.id == map.islands.last?.id,
                                    width: width(of: island),
                                    narratedNodeID: narratedNodeID,
                                    guideWalks: horizontalSizeClass == .regular,
                                    guideTrick: guideTricks[island.id, default: 0],
                                    bloomToken: bloomToken,
                                    numberPops: numberPops
                                )
                                .id(island.id)
                            }
                        }
                        .padding(.horizontal, 26)
                        .padding(.vertical, 18)
                        .background {
                            PondBand()
                                .padding(.horizontal, 10)
                        }
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .scrollView).minX } action: { rowOffset = $0 }
                    }
                    .onAppear {
                        // Before the map takes its new progress as seen: an island that was finished just now is
                        // held in the middle, where the child sees it bloom.
                        if let seen = seenProgress, !GardenStage.isFrozen,
                           let bloomed = MapReplayScript.make(from: seen, to: progress, in: map)?.bloomIslandID {
                            scroller.scrollTo(bloomed, anchor: .center)
                        } else if let island = nextIsland {
                            scroller.scrollTo(island.id, anchor: .center)
                        }
                    }
                    // The lightest tap would stop the glide for good, half way to the next island. A stone still
                    // takes its tap meanwhile.
                    .scrollDisabled(rowGlides)
                    .task(id: replayToken) { await moveOnAfterBloom(scroller) }
                }

                Spacer(minLength: 0)
            }
        }
        .overlayPreferenceValue(MapAnchorKey.self) { anchors in
            MapJourneyOverlay(script: replay, token: replayToken, anchors: anchors) { landings += 1 }
        }
        .footerClearance()
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { arrive() }
        .onDisappear {
            endTimetable()
            stage?.reset(ifEpoch: stageEpoch)
        }
        .onChange(of: scenePhase) { _, phase in
            // Away from the app the replay is over, as it is for the overlay that draws it.
            if phase == .background { endTimetable() }
        }
    }

    /// The map is in front, for the first time in a visit or again after a task: it takes the stage and the
    /// music, replays what was gained since it was last seen, and speaks. The welcome is read once per visit only,
    /// because the island's song never starts under a sentence and would otherwise hardly be heard.
    private func arrive() {
        // Before anything starts: the leaving screen's reset can no longer touch it.
        let epoch = stage?.claim()
        stageEpoch = epoch ?? 0
        endTimetable()

        let current = progress
        // The song of the island the child is sent to; with everything finished, the last island's.
        if let island = current.nextNode(in: map).flatMap({ map.island(containing: $0) }) ?? map.islands.last {
            let song = GardenSong.forIsland(id: island.id)
            GardenMusic.shared.enter(.map(song))
            GardenMusic.shared.prepare(guide: song)
        }

        var script: MapReplayScript?
        if let seen = seenProgress, !GardenStage.isFrozen {
            script = MapReplayScript.make(from: seen, to: current, in: map)
        }
        seenProgress = current
        replay = script
        if let script {
            replayToken += 1
            stage?.note("replay")
            follow(script, epoch: epoch)
        }

        if hasNarrated {
            // The stone is named as its padlock opens, or at once when none does.
            NorwegianVoice.shared.narrate(intro: nil, items: nextStone, enabled: voice, after: script?.nameAt ?? 0)
        } else {
            // Like the stone's name, a welcome that comes with a replay waits for the padlock.
            hasNarrated = voice && !UIAccessibility.isVoiceOverRunning
            narrate(enabled: voice, after: script?.nameAt ?? 0)
        }
    }

    /// Raises the map's tokens at the script's times: the opened stone's number pops as its padlock rises, the
    /// guide does a trick at its new stop, and a finished island blooms with a wave in the grass. The flying
    /// stars, the padlock and every sound of the replay are the overlay's.
    private func follow(_ script: MapReplayScript, epoch: Int?) {
        var moments: [(time: Double, act: () -> Void)] = []
        if let nodeID = script.unlockedNodeID, let time = script.unlockAt {
            moments.append((time: time, act: { numberPops[nodeID, default: 0] += 1 }))
        }
        if let islandID = script.trickIslandID, let time = script.trickAt {
            moments.append((time: time, act: { guideTricks[islandID, default: 0] += 1 }))
        }
        if let time = script.bloomAt {
            moments.append((time: time, act: {
                bloomToken += 1
                stage?.islandBloomed()
            }))
        }
        moments.sort { $0.time < $1.time }

        let origin = Date()
        timetable = Task { @MainActor in
            for moment in moments {
                let wait = origin.addingTimeInterval(moment.time).timeIntervalSinceNow
                if wait > 0 { try? await Task.sleep(for: .seconds(wait), tolerance: .milliseconds(5)) }
                // The map disappears only about half a second after a tapped stone's task has taken the stage, so
                // the epoch says sooner than the cancellation that the map is no longer in front.
                guard !Task.isCancelled, stage?.epoch == epoch else { return }
                moment.act()
            }
        }
    }

    /// The island of the next open stone; nil with everything finished.
    private var nextIsland: Island? {
        progress.nextNode(in: map).flatMap { map.island(containing: $0) }
    }

    /// Takes the map from an island that has bloomed to the island of the next open stone, unless the child has moved
    /// the map meanwhile or has left it. After the last island there is nowhere to go.
    private func moveOnAfterBloom(_ scroller: ScrollViewProxy) async {
        guard let bloomAt = replay?.bloomAt, let island = nextIsland else { return }
        let epoch = stage?.epoch
        // The map stands still from the end of the transition on, and no finger can have reached it before.
        try? await Task.sleep(for: .seconds(Juice.arrivalLead))
        let held = rowOffset
        try? await Task.sleep(for: .seconds(bloomAt + Self.bloomShown - Juice.arrivalLead))
        guard !Task.isCancelled, stage?.epoch == epoch, abs(rowOffset - held) < 1 else { return }
        guard !reduceMotion else { return scroller.scrollTo(island.id, anchor: .center) }
        rowGlides = true
        defer { rowGlides = false }
        // The row lets go of the finger first, then it moves.
        try? await Task.sleep(for: .seconds(0.05))
        guard !Task.isCancelled, stage?.epoch == epoch else { return }
        withAnimation(.easeInOut(duration: 0.6)) { scroller.scrollTo(island.id, anchor: .center) }
        try? await Task.sleep(for: .seconds(0.65))
    }

    private func endTimetable() {
        timetable?.cancel()
        timetable = nil
    }

    /// Back, title, the star total and the read-aloud button: one row on a full-screen iPad,
    /// two rows in a narrow window (Slide Over, a third of Split View), so the back button
    /// never leaves the screen. Three where large text or a very narrow window would otherwise
    /// break the star total over several lines.
    private var strip: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                backButton
                title
                Spacer(minLength: 0)
                starTotal
                readButton
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    backButton
                    title
                    Spacer(minLength: 0)
                }
                HStack(spacing: 14) {
                    starTotal
                    readButton
                    Spacer(minLength: 0)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    backButton
                    title
                    Spacer(minLength: 0)
                }
                starTotal
                readButton
            }
        }
    }

    private var backButton: some View {
        Button {
            NorwegianVoice.shared.stop()
            SoundCuePlayer.shared.play(.paper)
            dismiss()
        } label: {
            Image(systemName: "arrow.left")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(GardenStyle.ink)
                .frame(width: 56, height: 48)
                .background(.white, in: Capsule())
                .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
        }
        .buttonStyle(BouncyButtonStyle())
        .accessibilityLabel("Tilbake")
        .accessibilityHint("Går tilbake til startsiden")
        .accessibilityIdentifier("map.back")
    }

    private var title: some View {
        Text(GameCopy.mapTitle)
            .font(.display(34))
            .foregroundStyle(GardenStyle.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("map.title")
    }

    private var starTotal: some View {
        Label {
            Text("\(progress.totalStars(in: map)) av \(MapProgress.maximumStars(in: map))")
                .font(.garden(.body, weight: .bold))
                .foregroundStyle(GardenStyle.ink)
                .monospacedDigit()
                .contentTransition(.numericText())
        } icon: {
            totalStar
                .mapAnchor(.total)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 48)
        .background(.white, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(GameCopy.stars(progress.totalStars(in: map))) av \(MapProgress.maximumStars(in: map)) mulige")
        .accessibilityIdentifier("map.stars")
    }

    /// The star of the total: where the replay's stars land, with a bounce for each.
    @ViewBuilder
    private var totalStar: some View {
        let star = Image(systemName: "star.fill")
            .foregroundStyle(GardenStyle.orange)
        if reduceMotion {
            star
        } else {
            star.symbolEffect(.bounce, value: landings)
        }
    }

    private var readButton: some View {
        SecondaryActionButton(
            label: "Les opp",
            symbol: "speaker.wave.2.fill",
            tint: GardenStyle.blue,
            identifier: "map.readIntro",
            isSpeaking: narrator.narratedItem != nil
        ) {
            narrate(enabled: true)
        }
    }

    private var narratedNodeID: String? {
        guard let item = narrator.narratedItem, item.hasPrefix("map.node.") else { return nil }
        return String(item.dropFirst("map.node.".count))
    }

    /// The next open node as the narrator names it; empty when every node is complete.
    private var nextStone: [(id: String, phrase: String)] {
        guard let next = progress.nextNode(in: map) else { return [] }
        return [(id: "map.node.\(next.id)", phrase: GameCopy.mapNode(number: next.number, title: next.activity.title))]
    }

    /// "Velkommen til Talløyene…" and then the next open node, which glows while it is named.
    private func narrate(enabled: Bool, after delay: TimeInterval = 0) {
        NorwegianVoice.shared.narrate(intro: GameCopy.mapIntro, items: nextStone, enabled: enabled, after: delay)
    }
}

/// The pond the islands stand in: pale water with a few thin ripples (capsules, never dots).
private struct PondBand: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 70, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [GardenStyle.skyTop, GardenStyle.skyPale],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay {
                Canvas { context, size in
                    var index = 0
                    var x: CGFloat = 40
                    while x < size.width - 40 {
                        let y = 24 + CGFloat((index * 37) % 5) * 12 + (index % 2 == 0 ? 0 : size.height - 90)
                        let ripple = Path(roundedRect: CGRect(x: x, y: y, width: 34, height: 4), cornerRadius: 2)
                        context.fill(ripple, with: .color(.white.opacity(0.55)))
                        x += 150 + CGFloat((index * 53) % 60)
                        index += 1
                    }
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 70, style: .continuous)
                    .strokeBorder(GardenStyle.sand.opacity(0.9), lineWidth: 6)
            }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

/// One island: sand rim, two layers of grass, the guide, the sign and the nodes on a gentle
/// wave, joined by dotted stepping-stone paths that continue to the neighbouring islands.
private struct IslandView: View {
    let island: Island
    let map: IslandMap
    let progress: MapProgress
    let isFirst: Bool
    let isLast: Bool
    let width: CGFloat
    let narratedNodeID: String?
    /// True where the stones stand far enough apart for the guide to stand above one of them.
    let guideWalks: Bool
    /// Rises when the guide is to do a trick by itself.
    let guideTrick: Int
    /// Rises when an island that has just been finished is to bloom.
    let bloomToken: Int
    /// How often each stone's number has popped, by the stone's identifier.
    let numberPops: [String: Int]

    private let height = CGFloat(MapStops.islandHeight)

    private var isFinished: Bool { MapStops.isFinished(island, progress: progress) }

    private func nodeCentre(_ index: Int) -> CGPoint {
        let centre = MapStops.stoneCentre(index: index, count: island.nodes.count, width: Double(width))
        return CGPoint(x: centre.x, y: centre.y)
    }

    /// The guide stands above the island's next open stone. It rests by the sign on an island that is not reached
    /// yet or is finished, and where the stones stand too close together. One view for both places, so that the
    /// guide keeps its rotation of tricks when it moves.
    private var guide: some View {
        let stop = guideWalks ? MapStops.guideStop(for: island, progress: progress, in: map) : nil
        let centre = stop.map { MapStops.guideCentre(stone: $0, count: island.nodes.count, width: Double(width)) }
        return ToyCreature(
            creature: island.guide.creature,
            mood: .idle,
            size: centre == nil ? 72 : CGFloat(MapStops.guideSize),
            toy: true,
            trickToken: guideTrick
        )
        .position(centre.map { CGPoint(x: $0.x, y: $0.y) } ?? CGPoint(x: width * 0.16, y: height * 0.26))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ground

            // Stepping stones: round dots along the way, including the bridges to the neighbours.
            Path { path in
                let centres = island.nodes.indices.map(nodeCentre)
                if !isFirst, let first = centres.first {
                    path.move(to: CGPoint(x: -10, y: first.y))
                    path.addLine(to: first)
                }
                for (from, to) in zip(centres, centres.dropFirst()) {
                    path.move(to: from)
                    path.addLine(to: to)
                }
                if !isLast, let last = centres.last {
                    path.move(to: last)
                    path.addLine(to: CGPoint(x: width + 10, y: last.y))
                }
            }
            .stroke(GardenStyle.sandDeep.opacity(0.75), style: StrokeStyle(lineWidth: 6, lineCap: .round, dash: [0.1, 14]))
            .accessibilityHidden(true)

            IslandSign(island: island, isFinished: isFinished, bloomToken: bloomToken)
                .position(x: width * 0.56, y: height * 0.17)

            // Before the stones, so that a stone always wins a tap, and after the sign, because a leap from an
            // upper stone reaches the sign's lower edge and would pass behind it.
            guide

            ForEach(Array(island.nodes.enumerated()), id: \.element.id) { index, node in
                MapNodeButton(
                    node: node,
                    stars: progress.stars(for: node),
                    isUnlocked: progress.isUnlocked(node, in: map),
                    isNext: progress.nextNode(in: map) == node,
                    isNarrated: narratedNodeID == node.id,
                    numberPop: numberPops[node.id, default: 0]
                )
                .position(x: nodeCentre(index).x, y: nodeCentre(index).y + 12)
            }
        }
        .frame(width: width, height: height)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Øy \(island.number): \(island.title)")
    }

    private var ground: some View {
        ZStack {
            Ellipse()
                .fill(GardenStyle.sand)
                .overlay { Ellipse().strokeBorder(GardenStyle.sandDeep.opacity(0.5), lineWidth: 1.5) }
                .frame(width: width * 0.92, height: height * 0.74)
                .position(x: width / 2, y: height * 0.56)
            Ellipse()
                .fill(GardenStyle.hillMid)
                .frame(width: width * 0.84, height: height * 0.62)
                .position(x: width / 2, y: height * 0.54)
            Ellipse()
                .fill(GardenStyle.hillNear)
                .frame(width: width * 0.66, height: height * 0.4)
                .position(x: width * 0.52, y: height * 0.5)
            GardenFlower(tint: GardenStyle.petalPink, size: 30)
                .position(x: width * 0.09, y: height * 0.62)
            GardenFlower(tint: GardenStyle.lilac, size: 26)
                .position(x: width * 0.9, y: height * 0.36)
            GardenFlower(tint: GardenStyle.sunGlow, size: 28)
                .position(x: width * 0.86, y: height * 0.8)
            IslandBloom(isFinished: isFinished, replayToken: bloomToken, width: width, height: height)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// The island's wooden sign: its number in a disc and its name (white on soil, 5.56:1). A finished
/// island has a pennant on it.
private struct IslandSign: View {
    let island: Island
    let isFinished: Bool
    let bloomToken: Int

    var body: some View {
        // The pennant is the board's neighbour and not its overlay: on iPadOS 17.0 the content of an overlay
        // is told that it appears while a task still covers the map, and the pennant would not be seen to rise.
        ZStack(alignment: .topTrailing) {
            board
            IslandPennant(isFinished: isFinished, replayToken: bloomToken)
                .frame(height: 0, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }

    private var board: some View {
        HStack(spacing: 10) {
            Text("\(island.number)")
                .font(.display(18))
                .foregroundStyle(GardenStyle.soilDeep)
                .frame(width: 30, height: 30)
                .background(GardenStyle.sand, in: Circle())
            Text(island.title)
                .font(.garden(.subheadline, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(GardenStyle.soil, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(GardenStyle.soilDeep, lineWidth: 2)
        }
    }
}

/// One stepping stone: a padlock while locked, the number once open (with the activity's glyph
/// at its shoulder), and the stars underneath once complete. The next node to play glows softly.
private struct MapNodeButton: View {
    let node: MapNode
    let stars: Int
    let isUnlocked: Bool
    let isNext: Bool
    let isNarrated: Bool
    /// Rises when the padlock opens over the stone in a replay: the number pops.
    let numberPop: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tint: Color { node.activity.tint }

    var body: some View {
        NavigationLink(value: node) {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(isUnlocked ? Color.white : GardenStyle.lightLine)
                    Circle()
                        .strokeBorder(isUnlocked ? tint : GardenStyle.muted.opacity(0.45), lineWidth: 4)
                    if isUnlocked {
                        Text("\(node.number)")
                            .font(.display(30))
                            .monospacedDigit()
                            .foregroundStyle(GardenStyle.ink)
                            .modifier(NumberPop(trigger: numberPop))
                            .transition(.scale.combined(with: .opacity))
                    } else {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(GardenStyle.muted)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .frame(width: 68, height: 68)
                .mapAnchor(.stone(node.id))
                .background {
                    if isNext && !reduceMotion {
                        NextNodeHalo(tint: tint)
                    } else if isNext {
                        Circle().fill(tint.opacity(0.22)).frame(width: 92, height: 92)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if isUnlocked {
                        ActivityGlyph(activity: node.activity, size: 30)
                            .offset(x: 10, y: -8)
                    }
                }
                .shadow(color: .black.opacity(0.10), radius: 6, y: 3)

                StarRow(stars: stars, size: 15)
                    .mapAnchor(.stars(node.id))
                    .opacity(stars > 0 ? 1 : 0)
            }
            .frame(width: 90)
            .animation(Motion.spring(reduceMotion), value: isUnlocked)
        }
        .buttonStyle(BouncyButtonStyle())
        .disabled(!isUnlocked)
        // An open stone answers with the paper slide, a locked one with the soft knock.
        .simultaneousGesture(TapGesture().onEnded { SoundCuePlayer.shared.play(isUnlocked ? .paper : .knock) })
        .narrationGlow(isNarrated, tint: tint, cornerRadius: 44)
        .accessibilityLabel(label)
        .accessibilityHint(isUnlocked ? "Åpner oppgaven" : "")
        .accessibilityIdentifier("map.node.\(node.id)")
    }

    private var label: String {
        var text = GameCopy.mapNode(number: node.number, title: node.activity.title)
        if !isUnlocked {
            text += " " + GameCopy.mapLocked(number: node.number)
        } else if stars > 0 {
            text += " " + GameCopy.stars(stars) + "."
        }
        return text
    }
}

/// The number of a stone that has just opened: from 0.6 to its full size on the pop spring, once for every
/// change of `trigger`. When calm the number is simply there.
private struct NumberPop: ViewModifier {
    let trigger: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion || GardenStage.isFrozen {
            content
        } else {
            content.keyframeAnimator(initialValue: 1.0, trigger: trigger) { number, scale in
                number.scaleEffect(scale)
            } keyframes: { _ in
                MoveKeyframe(0.6)
                SpringKeyframe(1, duration: 0.43, spring: Spring(response: FeelSpring.pop.response, dampingRatio: FeelSpring.pop.damping))
                // A spring that is only cut off stops a little short of its value: the last step is the value itself.
                LinearKeyframe(1, duration: 0.02)
            }
        }
    }
}

/// A slow breathing halo behind the node to play next (1.6 s period, scale 1 to 1.1).
///
/// Driven by a timeline clock that pauses while the map is covered or the scene is inactive,
/// like the garden's other idle motion. It must never be a `PhaseAnimator` without a trigger:
/// on iPadOS 17.0 such an animator keeps cycling at full speed once its screen is popped or
/// covered and blocks the main thread, which froze the app after leaving the map in versions
/// 8 to 13 (found in version 14, when the UI tests first ran on an iOS 17.0 simulator).
private struct NextNodeHalo: View {
    let tint: Color

    @Environment(\.scenePhase) private var scenePhase
    @State private var isOnScreen = false

    private var isPaused: Bool { scenePhase != .active || !isOnScreen }

    var body: some View {
        TimelineView(.animation(minimumInterval: GardenTuning.frameInterval, paused: isPaused)) { context in
            let t = isPaused ? 0 : context.date.timeIntervalSinceReferenceDate
            Circle()
                .fill(tint.opacity(0.22))
                .frame(width: 92, height: 92)
                .scaleEffect(1.05 - 0.05 * cos(2 * .pi * t / 1.6))
        }
        .onAppear { isOnScreen = true }
        .onDisappear { isOnScreen = false }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// Three stars: filled orange for earned ones, light outlines for the rest.
struct StarRow: View {
    let stars: Int
    var size: CGFloat = 16

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<ChallengeRules.maximumStars, id: \.self) { index in
                Image(systemName: index < stars ? "star.fill" : "star")
                    .font(.system(size: size, weight: .semibold))
                    .foregroundStyle(index < stars ? GardenStyle.orange : GardenStyle.muted.opacity(0.45))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The small picture that says which activity a node holds: the game's own icon, or two bars.
struct ActivityGlyph: View {
    let activity: MapActivity
    var size: CGFloat = 30

    var body: some View {
        ZStack {
            Circle().fill(.white)
            Circle().strokeBorder(GardenStyle.lightLine, lineWidth: 1)
            if let game = activity.gameKind {
                GameIcon(game: game, size: size * 0.78)
            } else if case .placeValue = activity {
                BlockGlyph(tint: activity.tint, size: size * 0.6)
            } else if case .balance = activity {
                BalanceGlyph(tint: activity.tint, size: size * 0.62)
            } else {
                BarGlyph(tint: activity.tint, size: size * 0.6)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Two trays on a post: the icon of the balance activities.
struct BalanceGlyph: View {
    let tint: Color
    var size: CGFloat = 20

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.08)
                .fill(tint)
                .frame(width: size * 0.12, height: size * 0.7)
                .offset(y: size * 0.1)
            Capsule()
                .fill(tint)
                .frame(width: size, height: size * 0.12)
                .offset(y: -size * 0.25)
            RoundedRectangle(cornerRadius: size * 0.06)
                .fill(tint.opacity(0.75))
                .frame(width: size * 0.3, height: size * 0.18)
                .offset(x: -size * 0.33, y: -size * 0.08)
            RoundedRectangle(cornerRadius: size * 0.06)
                .fill(tint.opacity(0.75))
                .frame(width: size * 0.3, height: size * 0.18)
                .offset(x: size * 0.33, y: -size * 0.08)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A tens rod beside a unit square: the icon of the place-value activities.
struct BlockGlyph: View {
    let tint: Color
    var size: CGFloat = 20

    var body: some View {
        HStack(alignment: .bottom, spacing: size * 0.14) {
            RoundedRectangle(cornerRadius: size * 0.08)
                .fill(tint)
                .frame(width: size * 0.3, height: size)
                .overlay {
                    VStack(spacing: 0) {
                        ForEach(0..<4, id: \.self) { _ in
                            Rectangle().fill(.white.opacity(0.5)).frame(height: 1)
                            Spacer(minLength: 0)
                        }
                    }
                    .padding(.top, size * 0.2)
                }
            RoundedRectangle(cornerRadius: size * 0.08)
                .fill(tint.opacity(0.75))
                .frame(width: size * 0.3, height: size * 0.3)
        }
        .frame(width: size, height: size, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

/// Two short bars side by side: the icon of the bar activities.
struct BarGlyph: View {
    let tint: Color
    var size: CGFloat = 20

    var body: some View {
        HStack(alignment: .bottom, spacing: size * 0.12) {
            RoundedRectangle(cornerRadius: size * 0.1)
                .fill(tint)
                .frame(width: size * 0.36, height: size * 0.6)
            RoundedRectangle(cornerRadius: size * 0.1)
                .fill(tint.opacity(0.7))
                .frame(width: size * 0.36, height: size)
        }
        .frame(width: size, height: size, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

/// The home card that opens the map: a small drawn map, the title, the star total.
struct MapCard: View {
    let totalStars: Int
    let maximumStars: Int
    let nextNode: MapNode?

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            MapIcon(size: 78)

            VStack(alignment: .leading, spacing: 8) {
                Text(GameCopy.mapTitle)
                    .font(.garden(.title2, weight: .heavy))
                    .foregroundStyle(GardenStyle.ink)
                Text("Reis fra øy til øy og samle stjerner.")
                    .font(.garden(.body))
                    .foregroundStyle(GardenStyle.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 14) {
                    Label {
                        Text("\(totalStars) av \(maximumStars)")
                            .font(.garden(.subheadline, weight: .bold))
                            .foregroundStyle(GardenStyle.ink)
                            .monospacedDigit()
                    } icon: {
                        Image(systemName: "star.fill")
                            .foregroundStyle(GardenStyle.orange)
                    }
                    if let nextNode {
                        Label {
                            Text("Neste: \(nextNode.number)")
                                .font(.garden(.subheadline, weight: .bold))
                                .foregroundStyle(GardenStyle.ink)
                        } icon: {
                            Image(systemName: "flag.fill")
                                .foregroundStyle(GardenStyle.blue)
                        }
                    }
                }
                .padding(.top, 2)
            }

            Spacer(minLength: 0)

            Image(systemName: "arrow.right")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(GardenStyle.blue)
        }
        .padding(22)
        .frame(maxWidth: .infinity, minHeight: 130, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 28))
        .overlay {
            RoundedRectangle(cornerRadius: 28)
                .strokeBorder(GardenStyle.lightLine, lineWidth: 1.1)
        }
    }
}

/// Three small islands in a pond with a dotted path between them: the map's own icon.
struct MapIcon: View {
    var size: CGFloat = 66

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.29)
                .fill(GardenStyle.skyTop.opacity(0.7))
            Canvas { context, canvasSize in
                let w = canvasSize.width
                let h = canvasSize.height
                let islands = [CGPoint(x: 0.26 * w, y: 0.62 * h), CGPoint(x: 0.56 * w, y: 0.36 * h), CGPoint(x: 0.78 * w, y: 0.68 * h)]
                var path = Path()
                path.move(to: islands[0])
                path.addLine(to: islands[1])
                path.addLine(to: islands[2])
                context.stroke(path, with: .color(GardenStyle.sandDeep.opacity(0.8)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [0.1, 6]))
                for (index, centre) in islands.enumerated() {
                    let radius = w * (index == 1 ? 0.15 : 0.13)
                    let rim = CGRect(x: centre.x - radius - 2, y: centre.y - radius * 0.7 - 2, width: 2 * radius + 4, height: 1.4 * radius + 4)
                    context.fill(Path(ellipseIn: rim), with: .color(GardenStyle.sand))
                    let grass = CGRect(x: centre.x - radius, y: centre.y - radius * 0.7, width: 2 * radius, height: 1.4 * radius)
                    context.fill(Path(ellipseIn: grass), with: .color(index == 1 ? GardenStyle.hillNear : GardenStyle.hillMid))
                }
            }
            .padding(size * 0.1)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
