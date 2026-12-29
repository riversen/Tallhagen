import SwiftUI
import UIKit

struct HomeView: View {
    @AppStorage(StorageKey.learningLevel) private var storedLevel = LearningLevel.fallback.rawValue
    @AppStorage(StorageKey.speakNorwegian) private var voice = true
    @AppStorage(StorageKey.solvedTotal) private var solvedTotal = 0
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var narrator = NorwegianVoice.shared
    /// The window's stage: its one count-along, its celebrations and its guides' phrases. Every screen of
    /// the window finds it in the environment.
    @StateObject private var stage = GardenStage()
    @State private var showingSettings = false
    /// The level chooser opens by itself the first time, before anything is stored.
    @State private var showingChooser = UserDefaults.standard.object(forKey: StorageKey.learningLevel) == nil
    @AppStorage(StorageKey.islandStars) private var storedStars = ""
    /// The solved count that the garden last showed; nil until the home screen has appeared once. It lives in
    /// memory only: what was solved since grows in front of the child at the next homecoming, and nothing is
    /// replayed after a launch.
    @State private var seenSolved: Int?
    /// What grew since the home screen was last seen: the script that the garden replays. Setting it to nil
    /// ends a replay that is still running; the Settings sheet and the chooser do that when they open over
    /// the garden, and so does the next arrival that brings nothing new.
    @State private var homecoming: HomecomingScript?
    /// Rises with every homecoming: the garden starts its replay when this changes.
    @State private var homecomingToken = 0
    /// When the garden of the last homecoming stands still again.
    @State private var homecomingEnd = Date.distantPast
    /// True once the whole menu has been read in this sitting. With sound off, or while VoiceOver runs, nothing is
    /// read, and the menu keeps its turn for a later arrival. A sitting ends when the app goes to the background.
    @State private var hasNarratedMenu = false
    /// True once the level chooser hides the whole page, whose clocks then rest.
    @State private var pageIsCovered = false
    /// The width of the hero row, which decides how large the garden is drawn.
    @State private var heroWidth: CGFloat = 0

    /// The garden's place on the page, in the hero row or in the progress card: where a homecoming scrolls to.
    private static let gardenPlace = "garden"

    /// The least width of the map card's two figures side by side, at the current text size.
    @ScaledMetric(relativeTo: .subheadline) private var mapFiguresWidth: CGFloat = 230

    private var level: LearningLevel {
        LearningLevel.resolve(storedLevel)
    }

    private var mapProgress: MapProgress {
        MapProgress(serialized: storedStars)
    }

    /// The narrated menu: the four games, then the map.
    private var menuItems: [(id: String, phrase: String)] {
        GameKind.allCases.map { (id: $0.accessibilityIdentifier, phrase: $0.title) }
            + [(id: "home.map", phrase: GameCopy.mapTitle)]
    }

    /// Cloud veil behind child-facing text that would otherwise sit on the scenery.
    private var veil: Color {
        GardenStyle.cloudVeil(opaque: reduceTransparency)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                GardenBackground(style: .home)

                ScrollViewReader { page in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 28) {
                            header
                            hero
                            journey
                            activities
                            progress
                        }
                        .padding(.horizontal, 26)
                        .padding(.vertical, 23)
                        .frame(maxWidth: 1030)
                        .frame(maxWidth: .infinity)
                    }
                    .onChange(of: homecomingToken) { showGarden(on: page) }
                    // A window that is turned or resized while the garden grows may take it out of view again.
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { _ in
                        if homecoming != nil, Date() < homecomingEnd { showGarden(on: page) }
                    }
                }
                // The stack's footer inset does not reach this page either, so without the clearance the page
                // would end under the grass, with the progress card, and at compact widths the garden in it,
                // half hidden behind the footer.
                .footerClearance()
            }
            // On the page alone: neither a pushed screen, nor the sheet, nor the chooser itself is covered.
            .environment(\.isCovered, pageIsCovered)
            .navigationDestination(for: GameKind.self) { game in
                switch game {
                case .build: BuildGameView()
                case .pair: PairGameView()
                case .split: SplitGameView()
                case .workshop: WorkshopView()
                }
            }
            .navigationDestination(for: MapRoute.self) { _ in
                IslandMapView()
            }
            .navigationDestination(for: MapNode.self) { node in
                ChallengePlayView(node: node)
            }
            .sheet(isPresented: $showingSettings) {
                // Full height only: iPadOS 26 honours a medium detent on iPad and would open
                // Settings as a small card that shows little more than the level picker
                // (iPadOS 17 and 18 ignored the detent at regular widths).
                SettingsView()
                    .presentationDetents([.large])
            }
            .fullScreenCover(isPresented: $showingChooser) {
                LevelChooserView()
                    .environment(\.gardenStage, stage)
                    .task {
                        // A clock that rests draws the rest pose, a jump that would be seen while the chooser is
                        // still rising. Counted from the chooser's own appearance, because at the first launch the
                        // page stands alone for a moment first.
                        try? await Task.sleep(for: .seconds(0.6))
                        guard !Task.isCancelled, showingChooser else { return }
                        pageIsCovered = true
                    }
            }
            .toolbar(.hidden, for: .navigationBar)
            .onAppear {
                if !showingChooser { arrive() }
            }
            .onChange(of: showingChooser) {
                if showingChooser {
                    // The chooser covers the garden, and a cover need not tell what lies under it that it has
                    // disappeared, as a pushed screen does. A homecoming that is still playing therefore ends
                    // here: nothing grows and no clock runs behind the chooser.
                    homecoming = nil
                } else {
                    // The clocks go on before the page comes into view under the leaving chooser.
                    pageIsCovered = false
                    // The chooser's voice ends where the chooser is left. Its cover is still on its way out
                    // when the menu begins here, so a stop that waited for the cover to go would cut the menu.
                    NorwegianVoice.shared.stop()
                    arrive()
                }
            }
            .onChange(of: showingSettings) {
                if showingSettings {
                    NorwegianVoice.shared.stop()
                    // The home screen does not disappear under a sheet, so a homecoming that is still playing
                    // would go on behind it. It ends here: the garden is at rest and silent before the count
                    // can be reset in the sheet.
                    homecoming = nil
                } else {
                    // A sheet does not make the home screen appear again, so this is where a count that was
                    // reset in Settings is taken as seen. A change of the count itself must not do that: the
                    // home screen stays alive under a game and would take every solved task as seen.
                    seenSolved = solvedTotal
                    homecoming = nil
                }
            }
        }
        // The sound control stays at the bottom of every screen in the stack, on the grass.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            GardenFooter {
                SoundToggleButton()
            }
        }
        // The footer first, then the overlay, then the stage: the order matters. The particles of a celebration
        // are drawn above the footer, whose grass is their ground, and the stage is handed over outside both,
        // so that it also reaches the footer's flowers, which nod to the guides' notes.
        .overlay {
            StageOverlay(stage: stage)
        }
        .environment(\.gardenStage, stage)
        .tint(GardenStyle.teal)
        // The next sitting hears the whole menu again. Asked on the stack itself, which is always in the window,
        // so that it does not matter which screen is in front when the app is left.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { hasNarratedMenu = false }
        }
    }

    /// Moves the page by the least that shows the whole garden, and not at all when it is in view, so that a
    /// homecoming is seen. The movement is over before the garden's first plant stirs.
    private func showGarden(on page: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: Juice.arrivalLead - 0.05)) {
            page.scrollTo(Self.gardenPlace)
        }
    }

    /// The home screen is in front again: it takes the stage and the music, lets the garden replay what was
    /// solved since it was last seen, and speaks. The whole menu is read once per sitting only, because the
    /// garden's song never starts under a sentence and would otherwise hardly be heard; later arrivals speak
    /// one sentence, and only when a ten or a hundred was bundled.
    private func arrive() {
        _ = stage.claim()                               // before anything starts: the leaving screen's reset can no longer touch it
        GardenMusic.shared.enter(.home)
        var line: String?
        var delay = 0.0
        if let seen = seenSolved, !GardenStage.isFrozen, let script = HomecomingScript.make(from: seen, to: solvedTotal) {
            homecoming = script
            homecomingToken += 1
            homecomingEnd = Date().addingTimeInterval(script.duration + 0.4)
            stage.note("home")
            line = script.spokenLine
            delay = voice ? script.narrationDelay : 0
        } else {
            homecoming = nil                            // the first appearance, nothing new, a lower count: the picture is simply current
        }
        seenSolved = solvedTotal
        if let line { VoiceOverAnnouncer.announce(line) }
        if !hasNarratedMenu {                           // the whole menu, once per sitting
            hasNarratedMenu = voice && !UIAccessibility.isVoiceOverRunning
            narrateMenu(after: delay, line: line)
        } else if let line {                            // later: only a bundle sentence, when there is one
            NorwegianVoice.shared.say(line, enabled: voice, after: delay)
        }
    }

    /// Reads "Velg en lek.", the four game names and the map; each card glows while it is named. `line`, the
    /// sentence of a homecoming, is spoken first, and `delay` lets the garden's notes sound before the voice.
    private func narrateMenu(after delay: TimeInterval, line: String?) {
        NorwegianVoice.shared.narrate(
            intro: [line, GameCopy.homeMenuIntro].compactMap { $0 }.joined(separator: " "),
            items: menuItems,
            enabled: voice,
            after: delay
        )
    }

    /// The card that opens Talløyene: the map of islands with its stars.
    private var journey: some View {
        let totalStars = mapProgress.totalStars(in: IslandMap.standard)
        let maximumStars = MapProgress.maximumStars(in: IslandMap.standard)
        let nextNode = mapProgress.nextNode(in: IslandMap.standard)
        return NavigationLink(value: MapRoute.map) {
            FirstThatFits {
                // The card's sentence may wrap, so what must fit is the row of figures beside the icon and
                // the arrow, which take 200 pt with the card's margins.
                MapCard(totalStars: totalStars, maximumStars: maximumStars, nextNode: nextNode)
                    .frame(idealWidth: 200 + mapFiguresWidth)
            } otherwise: {
                NarrowMapCard(totalStars: totalStars, maximumStars: maximumStars, nextNode: nextNode)
            }
        }
        .buttonStyle(BouncyButtonStyle())
        .simultaneousGesture(TapGesture().onEnded { SoundCuePlayer.shared.play(.paper, enabled: voice) })
        .narrationGlow(narrator.narratedItem == "home.map", tint: GardenStyle.blue)
        .accessibilityLabel("\(GameCopy.mapTitle). Reis fra øy til øy og samle stjerner. \(GameCopy.stars(totalStars)).")
        .accessibilityHint("Åpner kartet")
        .accessibilityIdentifier("home.map")
    }

    /// The brand and the Settings button. In a window too narrow for both in full, the button shows its gear
    /// alone, so that neither word breaks.
    private var header: some View {
        FirstThatFits {
            HStack {
                brand
                Spacer()
                settingsButton
            }
        } otherwise: {
            HStack {
                brand
                Spacer()
                settingsButton
                    .labelStyle(.iconOnly)
            }
        }
    }

    /// A wooden signboard at the garden gate (white on soil 5.56:1).
    private var brand: some View {
        Label("TALLHAGEN", systemImage: "leaf.fill")
            .font(.display(19))
            .tracking(2)
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(GardenStyle.soil, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(GardenStyle.soilDeep, lineWidth: 2)
            }
            .accessibilityLabel("Tallhagen")
            .accessibilityAddTraits(.isHeader)
    }

    private var settingsButton: some View {
        Button {
            showingSettings = true
        } label: {
            Label("Innstillinger", systemImage: "gearshape.fill")
                .font(.garden(.body, weight: .bold))
                .padding(.horizontal, 17)
                .frame(minHeight: 48)
                .background(.white, in: Capsule())
                .foregroundStyle(GardenStyle.ink)
                .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
        }
        .buttonStyle(BouncyButtonStyle())
        .accessibilityLabel("Innstillinger")
        .accessibilityHint("Velg nivå og lyd")
        .accessibilityIdentifier("home.settings")
    }

    private var hero: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 13) {
                Text("Tall er noe\nvi kan leke med!")
                    .font(.display(46))
                    .foregroundStyle(GardenStyle.ink)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Bygg, del og oppdag hvordan tall passer sammen.")
                    .font(.garden(.title3))
                    .foregroundStyle(GardenStyle.muted)
                    .fixedSize(horizontal: false, vertical: true)

                FirstThatFits {
                    HStack(spacing: 12) { levelControls }
                } otherwise: {
                    VStack(alignment: .leading, spacing: 12) { levelControls }
                }
            }
            .padding(24)
            .background(veil, in: RoundedRectangle(cornerRadius: 30))
            .overlay {
                RoundedRectangle(cornerRadius: 30)
                    .strokeBorder(GardenStyle.lightLine, lineWidth: 1.2)
            }

            Spacer(minLength: 0)

            // The garden of the solved count. At compact widths (Split View, Slide Over) the row has no
            // room for it, and it stands in the progress card instead.
            if horizontalSizeClass == .regular {
                GardenPlot(solved: solvedTotal, homecoming: homecoming, token: homecomingToken, scale: plotScale)
                    .id(Self.gardenPlace)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { heroWidth = $0 }
        .padding(.vertical, 8)
    }

    /// The chosen range and the button that opens the chooser: side by side, or one above the other where the
    /// text column is too narrow for both.
    @ViewBuilder
    private var levelControls: some View {
        Label(level.title, systemImage: "sparkles")
            .font(.garden(.callout, weight: .bold))
            .padding(.horizontal, 15)
            .padding(.vertical, 9)
            .foregroundStyle(GardenStyle.teal)
            .background(.white, in: Capsule())
            .accessibilityLabel("Valgt nivå: \(level.title)")
            .accessibilityIdentifier("home.level")

        SecondaryActionButton(
            label: "Velg tall",
            symbol: "square.grid.2x2.fill",
            tint: GardenStyle.teal,
            identifier: "home.chooseLevel"
        ) {
            NorwegianVoice.shared.stop()
            SoundCuePlayer.shared.play(.paper, enabled: voice)
            showingChooser = true
        }
    }

    /// The garden is drawn one and a half times as large where the hero row is wide enough to leave the text
    /// column its room: on every full-screen iPad in landscape and on the largest one in portrait. In a
    /// narrower row the large garden would make the column's second sentence wrap. The large garden hides
    /// the backdrop's sun, which stands behind this slot: the garden needs the room.
    private var plotScale: CGFloat {
        heroWidth >= 964 ? 1.5 : 1
    }

    private var activities: some View {
        VStack(alignment: .leading, spacing: 16) {
            // The heading stands above its button where the two do not fit side by side.
            FirstThatFits {
                HStack(spacing: 14) {
                    activitiesHeading
                    Spacer(minLength: 0)
                    readMenuButton
                }
            } otherwise: {
                VStack(alignment: .leading, spacing: 12) {
                    activitiesHeading
                    readMenuButton
                }
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 340, maximum: 500), spacing: 18)],
                spacing: 18
            ) {
                ForEach(GameKind.allCases) { game in
                    let isNarrated = narrator.narratedItem == game.accessibilityIdentifier
                    // Plain value for the Sendable transition closure below.
                    let keepsScale = reduceMotion
                    NavigationLink(value: game) {
                        GameCard(game: game, isNarrated: isNarrated)
                    }
                    .buttonStyle(BouncyButtonStyle())
                    .simultaneousGesture(TapGesture().onEnded { SoundCuePlayer.shared.play(.paper, enabled: voice) })
                    .narrationGlow(isNarrated, tint: game.tint)
                    .accessibilityLabel("\(game.title). \(game.subtitle)")
                    .accessibilityHint("Åpner leken")
                    .accessibilityIdentifier(game.accessibilityIdentifier)
                    // Cards settle in as they scroll into view (opacity only under Reduce Motion).
                    .scrollTransition(.interactive) { content, phase in
                        content
                            .opacity(phase.isIdentity ? 1 : 0.75)
                            .scaleEffect(keepsScale || phase.isIdentity ? 1 : 0.97)
                    }
                }
            }
        }
    }

    private var activitiesHeading: some View {
        Text("Velg en lek")
            .font(.garden(.title, weight: .heavy))
            .foregroundStyle(GardenStyle.ink)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(veil, in: Capsule())
            .accessibilityAddTraits(.isHeader)
    }

    private var readMenuButton: some View {
        SecondaryActionButton(
            label: "Les opp valgene",
            symbol: "speaker.wave.2.fill",
            tint: GardenStyle.teal,
            identifier: "home.readMenu",
            isSpeaking: narrator.narratedItem != nil
        ) {
            NorwegianVoice.shared.narrate(intro: GameCopy.homeMenuIntro, items: menuItems, enabled: true)
        }
    }

    /// The progress card: the sentence with the solved count, which stays the only statement of progress in
    /// words, over a strip of grass. At compact widths, where the hero row has no room for the garden, the
    /// garden stands here under the sentence.
    private var progress: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                progressStar

                VStack(alignment: .leading, spacing: 3) {
                    Text(GameCopy.tasksSolved(solvedTotal))
                        .font(.garden(.title3, weight: .bold))
                        .foregroundStyle(GardenStyle.ink)
                        .contentTransition(.numericText())
                        .accessibilityIdentifier("home.solvedTotal")
                    Text("Ingen tidsgrenser. Prøv så mange ganger du vil.")
                        .font(.garden(.subheadline))
                        .foregroundStyle(GardenStyle.muted)
                }
                Spacer()
            }
            .padding(21)

            if horizontalSizeClass == .regular {
                GardenMeadow(bloomCount: 0)
                    .frame(height: 28)
            } else {
                compactGarden
                    .padding(.bottom, 21)
                    .id(Self.gardenPlace)
            }
        }
        .background(.white, in: RoundedRectangle(cornerRadius: 22))
        .clipShape(RoundedRectangle(cornerRadius: 22))
    }

    /// The garden at compact widths: as wide as the card, and never larger than its own drawing. The reader
    /// is given the drawing's proportions, so the garden gets its scale from the width it finds and the card
    /// its height from the garden, in one layout pass.
    private var compactGarden: some View {
        GeometryReader { proxy in
            GardenPlot(
                solved: solvedTotal,
                homecoming: homecoming,
                token: homecomingToken,
                scale: min(1, proxy.size.width / GardenPlotLayout.width)
            )
        }
        .aspectRatio(GardenPlotLayout.width / GardenPlotLayout.height, contentMode: .fit)
        .frame(maxWidth: GardenPlotLayout.width)
    }

    @ViewBuilder
    private var progressStar: some View {
        let star = Image(systemName: "star.circle.fill")
            .font(.system(size: 30))
            .foregroundStyle(GardenStyle.orange)
            .accessibilityHidden(true)
        if reduceMotion {
            star
        } else {
            star.symbolEffect(.bounce, value: solvedTotal)
        }
    }
}

/// Shows `first` where its width fits, and `second` in a narrower window. At regular width `first` is always
/// shown and nothing is measured: measuring costs processor time at every tick of the page's clocks.
private struct FirstThatFits<First: View, Second: View>: View {
    let first: First
    let second: Second

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    init(@ViewBuilder _ first: () -> First, @ViewBuilder otherwise second: () -> Second) {
        self.first = first()
        self.second = second()
    }

    var body: some View {
        if horizontalSizeClass == .regular {
            first
        } else {
            ViewThatFits(in: .horizontal) {
                first
                second
            }
        }
    }
}

private struct GameCard: View {
    let game: GameKind
    /// True while the narrator names this game: the guide perks up under the icon.
    var isNarrated: Bool = false

    var body: some View {
        GameCardLayout {
            GameIcon(game: game, size: 78)
            CreatureView(creature: .forGame(game), mood: isNarrated ? .thinking : .idle, size: 64)
            words
        }
        .padding(22)
        .frame(maxWidth: .infinity, minHeight: 160, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 28))
        .overlay {
            RoundedRectangle(cornerRadius: 28)
                .strokeBorder(GardenStyle.lightLine, lineWidth: 1.1)
        }
        // A thin grass line in the game's colour for the guide to stand on.
        .overlay(alignment: .bottom) {
            Capsule()
                .fill(game.tint.opacity(0.18))
                .frame(height: 6)
                .padding(.horizontal, 22)
                .padding(.bottom, 12)
                .accessibilityHidden(true)
        }
    }

    /// Title, sentence and "Start". The title and the sentence may wrap between words, so neither counts for the
    /// width that this column asks for: the longest word of a title does, unseen under the title.
    private var words: some View {
        VStack(alignment: .leading, spacing: 9) {
            ZStack(alignment: .topLeading) {
                Text(Self.longestWord)
                    .lineLimit(1)
                    .hidden()
                Text(game.title)
                    .foregroundStyle(GardenStyle.ink)
                    .frame(idealWidth: 0)
            }
            .font(.garden(.title2, weight: .heavy))

            Text(game.subtitle)
                .font(.garden(.body))
                .foregroundStyle(GardenStyle.muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(idealWidth: 0)

            HStack(spacing: 6) {
                Text("Start")
                    .font(.garden(.subheadline, weight: .bold))
                    .foregroundStyle(GardenStyle.ink)
                Image(systemName: "arrow.right")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(game.tint)
            }
            .padding(.top, 6)
        }
    }

    /// The longest word of all four titles, so that the cards change their arrangement together.
    private static let longestWord: String = {
        let words = GameKind.allCases.flatMap { $0.title.components(separatedBy: " ") }
        return words.max { $0.count < $1.count } ?? ""
    }()
}

/// Places a game card's icon, guide and words. The words stand beside the two pictures as long as the width they
/// ask for fits there, and under them in a narrower card: in a compact window, and on a small iPad with large text.
/// A layout of its own rather than `ViewThatFits`, which would keep a second guide, with a clock of its own, for the
/// arrangement that is not shown.
private struct GameCardLayout: Layout {
    private static let spacing: CGFloat = 20

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? besideWidth(subviews)
        return CGSize(width: width, height: frames(width: width, subviews: subviews).map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews)) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    /// The least width of the card's content with the words beside the pictures.
    private func besideWidth(_ subviews: Subviews) -> CGFloat {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        return max(sizes[0].width, sizes[1].width) + sizes[2].width + 2 * Self.spacing
    }

    private func frames(width: CGFloat, subviews: Subviews) -> [CGRect] {
        let icon = subviews[0].sizeThatFits(.unspecified)
        let guide = subviews[1].sizeThatFits(.unspecified)
        if width >= besideWidth(subviews) {
            let column = max(icon.width, guide.width)
            let left = column + Self.spacing
            let words = subviews[2].sizeThatFits(ProposedViewSize(width: width - left - Self.spacing, height: nil))
            return [
                CGRect(origin: CGPoint(x: (column - icon.width) / 2, y: 0), size: icon),
                CGRect(origin: CGPoint(x: (column - guide.width) / 2, y: icon.height + 8), size: guide),
                CGRect(origin: CGPoint(x: left, y: 0), size: words),
            ]
        }
        let row = max(icon.height, guide.height)
        // The lower inset keeps "Start" clear of the grass line.
        var words = subviews[2].sizeThatFits(ProposedViewSize(width: width, height: nil))
        words.height += 8
        return [
            CGRect(origin: CGPoint(x: 0, y: (row - icon.height) / 2), size: icon),
            CGRect(origin: CGPoint(x: icon.width + 14, y: (row - guide.height) / 2), size: guide),
            CGRect(origin: CGPoint(x: 0, y: row + 14), size: words),
        ]
    }
}

/// The map card for a window in which the figures of `MapCard` do not fit beside its icon: the same content with
/// the icon and the arrow above the words, and the figures one above the other where even that is too narrow.
private struct NarrowMapCard: View {
    let totalStars: Int
    let maximumStars: Int
    let nextNode: MapNode?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                MapIcon(size: 78)
                Spacer()
                Image(systemName: "arrow.right")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(GardenStyle.blue)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(GameCopy.mapTitle)
                    .font(.garden(.title2, weight: .heavy))
                    .foregroundStyle(GardenStyle.ink)
                Text("Reis fra øy til øy og samle stjerner.")
                    .font(.garden(.body))
                    .foregroundStyle(GardenStyle.muted)
                    .fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) { figures }
                    VStack(alignment: .leading, spacing: 8) { figures }
                }
                .padding(.top, 2)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 28))
        .overlay {
            RoundedRectangle(cornerRadius: 28)
                .strokeBorder(GardenStyle.lightLine, lineWidth: 1.1)
        }
    }

    @ViewBuilder
    private var figures: some View {
        figure("\(totalStars) av \(maximumStars)", symbol: "star.fill", tint: GardenStyle.orange)
        if let nextNode {
            figure("Neste: \(nextNode.number)", symbol: "flag.fill", tint: GardenStyle.blue)
        }
    }

    private func figure(_ text: String, symbol: String, tint: Color) -> some View {
        Label {
            Text(text)
                .font(.garden(.subheadline, weight: .bold))
                .foregroundStyle(GardenStyle.ink)
                .monospacedDigit()
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(tint)
        }
    }
}

private struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(StorageKey.learningLevel) private var storedLevel = LearningLevel.fallback.rawValue
    @AppStorage(StorageKey.speakNorwegian) private var speakNorwegian = true
    /// The garden's music, under the sound switch: off, it takes the music away and leaves speech, cues and
    /// count notes alone.
    @AppStorage(StorageKey.musicOn) private var musicOn = true
    @AppStorage(StorageKey.solvedTotal) private var solvedTotal = 0
    @AppStorage(StorageKey.islandStars) private var storedStars = ""
    @State private var confirmingReset = false
    @State private var confirmingMapReset = false

    private var level: LearningLevel {
        LearningLevel.resolve(storedLevel)
    }

    private var mapStars: Int {
        MapProgress(serialized: storedStars).totalStars(in: IslandMap.standard)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    // Bound to the resolved level, so an unknown stored value still shows
                    // the level the app actually uses, and choosing a segment normalises it.
                    Picker(
                        "Nivå",
                        selection: Binding(
                            get: { LearningLevel.resolve(storedLevel) },
                            set: { storedLevel = $0.rawValue }
                        )
                    ) {
                        ForEach(LearningLevel.allCases) { level in
                            Text(level.title).tag(level)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("settings.level")

                    Text("Valgt: \(level.title). \(level.detail). Oppgavene i lekene går opp til \(level.maximum).")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings.levelDetail")
                } header: {
                    Text("Hvor store tall?")
                } footer: {
                    Text("Nivået kan endres når som helst. Antall løste oppgaver beholdes.")
                }

                Section {
                    Text("\(GameCopy.stars(mapStars)) av \(MapProgress.maximumStars(in: IslandMap.standard)) mulige")
                        .font(.subheadline)
                        .accessibilityIdentifier("settings.mapStars")
                    Button(role: .destructive) {
                        confirmingMapReset = true
                    } label: {
                        Label("Nullstill stjerner og låser på Talløyene", systemImage: "map")
                    }
                    .disabled(mapStars == 0)
                    .accessibilityIdentifier("settings.resetMap")
                } header: {
                    Text(GameCopy.mapTitle)
                } footer: {
                    Text("Stjernene åpner neste oppgave på kartet. Nullstilling låser alt unntatt den første oppgaven igjen; antall løste oppgaver beholdes.")
                }

                Section {
                    Toggle("Les opp på norsk", isOn: $speakNorwegian)
                        .accessibilityIdentifier("settings.speech")
                    // Disabled while sound is off, which shows that the sound switch is the master.
                    Toggle("Musikk", isOn: $musicOn)
                        .disabled(!speakNorwegian)
                        .accessibilityIdentifier("settings.music")
                    Text("Appen leser opp menyer, oppgaver og svar med iPadens norske tale. Dempede lyder og toner følger med når barnet velger noe, teller eller løser en oppgave, og hagen spiller lavmælt musikk som viker for talen. «Les opp på norsk» og lydknappen nederst på skjermen slår lyden av og på. Leseknappene, for eksempel «Les opp oppgaven», leser likevel opp når barnet trykker på dem. «Musikk» slår bare musikken av og på.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Lyd")
                }

                Section {
                    Text(GameCopy.tasksSolved(solvedTotal))
                        .font(.subheadline)
                        .accessibilityIdentifier("settings.solvedTotal")
                    Button(role: .destructive) {
                        confirmingReset = true
                    } label: {
                        Label("Nullstill antall løste oppgaver", systemImage: "arrow.counterclockwise")
                    }
                    .disabled(solvedTotal == 0)
                    .accessibilityIdentifier("settings.reset")
                } header: {
                    Text("Fremgang")
                } footer: {
                    Text("Tellingen lagres på denne iPaden. Hagen på startsiden viser den samme tellingen.")
                }

                if !PrivacyPolicy.address.isEmpty {
                    // Plain text, neither a link nor selectable, so a child cannot leave the app from here:
                    // selectable text would offer Share on a long press, and Settings has no parental gate.
                    Section {
                        // The address gets a line of its own, so it never breaks after "https://".
                        // Text(verbatim:) keeps it plain: in a string literal SwiftUI would make it a link.
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Appen samler ikke inn opplysninger. Personvernerklæring:")
                            Text(verbatim: PrivacyPolicy.address)
                        }
                        .font(.subheadline)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("settings.privacy")
                    } header: {
                        Text("Personvern")
                    }
                }

                Section {
                    Text("Ingen reklame, abonnement, konto eller nettforbindelse. Fremgang lagres på denne iPaden.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Om Tallhagen")
                }
            }
            .navigationTitle("Innstillinger")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Ferdig") { dismiss() }
                        .accessibilityIdentifier("settings.done")
                }
            }
            // Either switch reports to the one place that reacts to the two stored sound values, as the sound
            // button does: with sound off, speech, cues, count notes and music stop at once, and the music
            // alone follows its own switch.
            .onChange(of: speakNorwegian) { SoundSwitch.changed() }
            .onChange(of: musicOn) { SoundSwitch.changed() }
            .confirmationDialog(
                "Vil du sette antall løste oppgaver til 0? Blomstene, buskene og trærne i hagen forsvinner også.",
                isPresented: $confirmingReset,
                titleVisibility: .visible
            ) {
                Button("Nullstill", role: .destructive) {
                    solvedTotal = 0
                }
                Button("Avbryt", role: .cancel) {}
            }
            .confirmationDialog(
                "Vil du låse alle oppgavene på Talløyene igjen og fjerne stjernene?",
                isPresented: $confirmingMapReset,
                titleVisibility: .visible
            ) {
                Button("Nullstill Talløyene", role: .destructive) {
                    storedStars = ""
                }
                Button("Avbryt", role: .cancel) {}
            }
        }
    }
}

/// Original, text-free icons for the four activities, drawn with plain shapes so they stay
/// crisp at any size and need no artwork files. Each one shows the game's own idea with dots:
/// a tower of pieces, a dot looking for its missing friend, a group split in two, and a
/// plus/minus workshop.
struct GameIcon: View {
    let game: GameKind
    var size: CGFloat = 66

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.29)
                .fill(game.tint.opacity(0.12))
            drawing
                .frame(width: size * 0.64, height: size * 0.64)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var drawing: some View {
        switch game {
        case .build: buildIcon
        case .pair: pairIcon
        case .split: splitIcon
        case .workshop: workshopIcon
        }
    }

    private var dot: CGFloat { size * 0.085 }

    /// Three stacked pieces, each holding its dots.
    private var buildIcon: some View {
        VStack(spacing: size * 0.04) {
            piece(dots: 1, width: size * 0.26)
            piece(dots: 2, width: size * 0.42)
            piece(dots: 3, width: size * 0.58)
        }
    }

    private func piece(dots: Int, width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: size * 0.06)
            .fill(game.tint)
            .frame(width: width, height: size * 0.16)
            .overlay {
                HStack(spacing: size * 0.04) {
                    ForEach(0..<dots, id: \.self) { _ in
                        Circle().fill(.white).frame(width: dot, height: dot)
                    }
                }
            }
    }

    /// A dot and the dashed outline of the friend it is looking for, joined by a plus.
    private var pairIcon: some View {
        HStack(spacing: size * 0.05) {
            Circle()
                .fill(game.tint)
                .frame(width: size * 0.24, height: size * 0.24)
            Image(systemName: "plus")
                .font(.system(size: size * 0.16, weight: .heavy))
                .foregroundStyle(game.tint)
            Circle()
                .strokeBorder(game.tint, style: StrokeStyle(lineWidth: size * 0.035, dash: [size * 0.06, size * 0.045]))
                .frame(width: size * 0.24, height: size * 0.24)
        }
    }

    /// Six dots with a dashed cut between the two groups.
    private var splitIcon: some View {
        HStack(spacing: size * 0.07) {
            dotColumn(count: 2)
            dotColumn(count: 2)
            Rectangle()
                .fill(.clear)
                .frame(width: size * 0.035, height: size * 0.5)
                .overlay {
                    Path { path in
                        path.move(to: CGPoint(x: size * 0.0175, y: 0))
                        path.addLine(to: CGPoint(x: size * 0.0175, y: size * 0.5))
                    }
                    .stroke(game.tint, style: StrokeStyle(lineWidth: size * 0.035, lineCap: .round, dash: [size * 0.06, size * 0.06]))
                }
            dotColumn(count: 2)
        }
    }

    private func dotColumn(count: Int) -> some View {
        VStack(spacing: size * 0.06) {
            ForEach(0..<count, id: \.self) { _ in
                Circle().fill(game.tint).frame(width: size * 0.15, height: size * 0.15)
            }
        }
    }

    /// Plus and minus keys under a row of dots: the workshop's two controls.
    private var workshopIcon: some View {
        VStack(spacing: size * 0.08) {
            HStack(spacing: size * 0.05) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle().fill(game.tint).frame(width: size * 0.13, height: size * 0.13)
                }
            }
            HStack(spacing: size * 0.06) {
                key("minus")
                key("plus")
            }
        }
    }

    private func key(_ symbol: String) -> some View {
        RoundedRectangle(cornerRadius: size * 0.07)
            .fill(game.tint)
            .frame(width: size * 0.26, height: size * 0.2)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.13, weight: .heavy))
                    .foregroundStyle(.white)
            }
    }
}

/// First-launch choice of number range, built for children who cannot read much yet:
/// three big cards showing the number and its dots, read aloud one by one with a glow.
/// Reachable again from the home screen's "Velg tall" button.
///
/// The chooser does not stop its own voice when it goes: its cover is still on its way out when
/// the home screen begins to read its menu, and a stop from here would cut that menu off. The home
/// screen stops the chooser's voice itself, in the moment a level is chosen.
struct LevelChooserView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(StorageKey.learningLevel) private var storedLevel = LearningLevel.fallback.rawValue
    @AppStorage(StorageKey.speakNorwegian) private var voice = true
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.gardenStage) private var stage
    @ObservedObject private var narrator = NorwegianVoice.shared

    private static let tints: [LearningLevel: Color] = [
        .practice: GardenStyle.teal, .advanced: GardenStyle.purple, .hundred: GardenStyle.orange,
    ]

    var body: some View {
        ZStack {
            GardenBackground(style: .chooser)

            ScrollView {
                VStack(spacing: 26) {
                    // Title and instruction on one cloud veil, with the butterfly looking on.
                    VStack(spacing: 10) {
                        Text("Hvor store tall?")
                            .font(.display(44))
                            .foregroundStyle(GardenStyle.ink)
                            .multilineTextAlignment(.center)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("start.title")

                        Text("Trykk på det du vil leke med.")
                            .font(.garden(.title3))
                            .foregroundStyle(GardenStyle.muted)
                            .multilineTextAlignment(.center)
                    }
                    .padding(24)
                    .frame(maxWidth: 620)
                    .background(GardenStyle.cloudVeil(opaque: reduceTransparency), in: RoundedRectangle(cornerRadius: 30))
                    .overlay {
                        RoundedRectangle(cornerRadius: 30)
                            .strokeBorder(GardenStyle.lightLine, lineWidth: 1.2)
                    }
                    .overlay(alignment: .trailing) {
                        if horizontalSizeClass == .regular {
                            // No task runs here, so the butterfly is a toy: a tap gets a trick and a few
                            // notes of its tune. It stands on the veil, clear of every control.
                            ToyCreature(creature: .butterfly, mood: .idle, size: 56, toy: true)
                                .offset(x: 12, y: -16)
                        }
                    }

                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 22) {
                            choices(withPosts: true)
                        }
                        VStack(spacing: 18) {
                            choices(withPosts: false)
                        }
                    }

                    SecondaryActionButton(
                        label: "Les opp valgene",
                        symbol: "speaker.wave.2.fill",
                        tint: GardenStyle.teal,
                        identifier: "start.readChoices",
                        isSpeaking: narrator.narratedItem != nil
                    ) {
                        narrate(enabled: true)
                    }
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 30)
                .frame(maxWidth: 980)
                .frame(maxWidth: .infinity)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            GardenFooter {
                SoundToggleButton()
            }
        }
        .onAppear {
            _ = stage?.claim()
            GardenMusic.shared.enter(.chooser)
            narrate(enabled: voice)
        }
        .onChange(of: narrator.narratedItem) { _, item in
            // While the voice names a card, the card shows its range as tens: its dots pulse ten by ten,
            // two, four or ten times. A wave runs to its end, also when the name is said sooner.
            guard let item,
                  let level = LearningLevel.starterChoices.first(where: { Self.identifier(for: $0) == item }) else { return }
            stage?.counter.wave(TonePlan.tensWave(track: item, tens: level.maximum / 10))
        }
    }

    /// The three cards; in the side-by-side row each one stands on a small wooden post.
    @ViewBuilder
    private func choices(withPosts: Bool) -> some View {
        ForEach(LearningLevel.starterChoices) { level in
            let tint = Self.tints[level] ?? GardenStyle.teal
            Button {
                choose(level)
            } label: {
                LevelChoiceCard(level: level, tint: tint)
            }
            .buttonStyle(BouncyButtonStyle())
            .narrationGlow(narrator.narratedItem == Self.identifier(for: level), tint: tint, cornerRadius: 30)
            .padding(.bottom, withPosts ? 22 : 0)
            .background(alignment: .bottom) {
                if withPosts {
                    Capsule()
                        .fill(GardenStyle.soilLight)
                        .overlay {
                            Capsule().strokeBorder(GardenStyle.soilDeep.opacity(0.6), lineWidth: 1.5)
                        }
                        .frame(width: 12, height: 28)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityLabel("\(level.title). Tall fra 1 til \(level.maximum).")
            .accessibilityHint("Velger dette tallområdet")
            .accessibilityIdentifier(Self.identifier(for: level))
        }
    }

    static func identifier(for level: LearningLevel) -> String {
        "start.level.\(level.rawValue)"
    }

    private func choose(_ level: LearningLevel) {
        storedLevel = level.rawValue
        TouchFeedback.success()
        SoundCuePlayer.shared.play(.paper, enabled: voice)
        dismiss()
    }

    private func narrate(enabled: Bool) {
        NorwegianVoice.shared.narrate(
            intro: GameCopy.levelChooserIntro,
            items: LearningLevel.starterChoices.map { (id: Self.identifier(for: $0), phrase: GameCopy.levelChoice($0)) },
            enabled: enabled
        )
    }
}

/// One range to pick: the biggest number, its dots at a glance, and the short label.
private struct LevelChoiceCard: View {
    let level: LearningLevel
    let tint: Color

    var body: some View {
        VStack(spacing: 14) {
            Text("\(level.maximum)")
                .font(.display(64))
                .monospacedDigit()
                .foregroundStyle(tint)
            // The frame of the chooser's wave. Its track is the card's own identifier, which is also what
            // the voice reports while it names the card.
            CountedFrame(LevelChooserView.identifier(for: level), plan: { nil }) { lighting in
                BeadGroup(
                    count: level.maximum,
                    tint: tint,
                    diameter: level.dotColumns > 5 ? 9 : 11,
                    maxColumns: level.dotColumns,
                    lighting: lighting
                )
            }
            Text(level.title)
                .font(.garden(.title3, weight: .bold))
                .foregroundStyle(GardenStyle.ink)
        }
        .frame(width: 236)
        .padding(.vertical, 24)
        .padding(.horizontal, 12)
        .background(.white, in: RoundedRectangle(cornerRadius: 30))
        .overlay {
            RoundedRectangle(cornerRadius: 30)
                .strokeBorder(GardenStyle.lightLine, lineWidth: 1.2)
        }
    }
}
