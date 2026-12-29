import SwiftUI

// Plassverdi: base-ten blocks for 11–9999. Ones are small squares, tens are the brown rods of
// the number bars, hundreds are 10 x 10 tiles and thousands are cubes drawn with a top and a
// side face, all at one scale (`PlaceBlockStyle.unit`). The workspace has one column per
// place; ten blocks of a place regroup into one of the next with a short carrying animation,
// and tapping a rod in a take-away task breaks it into ten units (borrowing). Tapping a tray
// bin is the first-class alternative to dragging a block from it. Rules live in
// MathLogic.swift (`PlaceValueBlocks`, `PlaceValuePuzzle`), state in GameSessions.swift
// (`PlaceValueSession`). Original drawings: plain blocks, no faces, no third-party likeness.

enum PlaceBlockStyle {
    /// Side of one unit block, and the thickness of a rod.
    static let unit: CGFloat = 11
    static let rodLength: CGFloat = unit * 10
    static let tileSide: CGFloat = unit * 10
    /// Depth of the cube's top and side faces.
    static let cubeDepth: CGFloat = 26
    /// Gap between blocks in a stack, and the offset between fanned tiles and cubes.
    static let gap: CGFloat = 3
    /// Fanned tiles and cubes step 12 pt, so every edge can be counted in a reading task.
    static let fan: CGFloat = 12
    /// A ten-frame of loose ones: two columns of five unit squares.
    static let frameWidth: CGFloat = unit * 2 + gap
    static let frameHeight: CGFloat = unit * 5 + gap * 4
    /// Gap between two ten-frames of ones.
    static let frameGap: CGFloat = 8

    /// Where one of `count` loose ones stands, from the bottom leading corner of the first ten-frame: each
    /// frame has two columns of five, and a column's blocks rest on its bottom.
    static func offset(ofOne index: Int, of count: Int) -> CGSize {
        let frame = index / 10
        let half = index % 10 / 5
        let inHalf = min(5, count - frame * 10 - half * 5)
        return CGSize(
            width: CGFloat(frame) * (frameWidth + frameGap) + CGFloat(half) * (unit + gap),
            height: -CGFloat(inHalf - 1 - index % 5) * (unit + gap)
        )
    }

    /// Width a place's blocks can ever need, so a column never changes width during a task and
    /// the layout never switches under the child's finger: nine blocks, or two ten-frames of
    /// ones when a take-away task has broken a ten.
    static func columnWidth(for unit: PlaceValueUnit, task: PlaceValueTask) -> CGFloat {
        switch unit {
        case .ones: return task == .takeAway ? frameWidth * 2 + frameGap : frameWidth
        case .tens: return Self.unit * 9 + 5 * 8
        case .hundreds, .thousands: return size(of: unit).width + fan * 8
        }
    }

    static func colour(for unit: PlaceValueUnit) -> Color {
        switch unit {
        case .ones: return BarPalette.colour(for: 1)
        case .tens: return BarPalette.colour(for: 10)
        case .hundreds: return GardenStyle.teal
        case .thousands: return BarPalette.colour(for: 7)
        }
    }

    /// Size of one block's drawing.
    static func size(of unit: PlaceValueUnit) -> CGSize {
        switch unit {
        case .ones: return CGSize(width: Self.unit, height: Self.unit)
        case .tens: return CGSize(width: Self.unit, height: rodLength)
        case .hundreds: return CGSize(width: tileSide, height: tileSide)
        case .thousands: return CGSize(width: tileSide + cubeDepth, height: tileSide + cubeDepth)
        }
    }
}

/// One base-ten block.
struct PlaceBlockView: View {
    let unit: PlaceValueUnit

    private var colour: Color { PlaceBlockStyle.colour(for: unit) }
    private var line: Color { Color.white.opacity(unit == .tens ? 0.75 : 0.45) }

    var body: some View {
        let size = PlaceBlockStyle.size(of: unit)
        Group {
            switch unit {
            case .ones:
                RoundedRectangle(cornerRadius: 2.5)
                    .fill(colour)
                    .overlay { RoundedRectangle(cornerRadius: 2.5).strokeBorder(Color.white.opacity(0.6), lineWidth: 1) }
            case .tens:
                RoundedRectangle(cornerRadius: 3)
                    .fill(colour)
                    .overlay { gridLines(columns: 1, rows: 10, size: size) }
                    .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(GardenStyle.ink.opacity(0.3), lineWidth: 1) }
            case .hundreds:
                RoundedRectangle(cornerRadius: 4)
                    .fill(colour)
                    .overlay { gridLines(columns: 10, rows: 10, size: size) }
                    .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(GardenStyle.ink.opacity(0.6), lineWidth: 1.5) }
            case .thousands:
                CubeDrawing(colour: colour)
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
    }

    private func gridLines(columns: Int, rows: Int, size: CGSize) -> some View {
        Path { path in
            for column in 1..<columns {
                let x = size.width * CGFloat(column) / CGFloat(columns)
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
            }
            for row in 1..<rows {
                let y = size.height * CGFloat(row) / CGFloat(rows)
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }
        }
        .stroke(line, lineWidth: 1)
    }
}

/// A thousand: a front face with a 10 x 10 grid, a lighter top face and a darker side face.
private struct CubeDrawing: View {
    let colour: Color

    var body: some View {
        let side = PlaceBlockStyle.tileSide
        let depth = PlaceBlockStyle.cubeDepth
        ZStack(alignment: .bottomLeading) {
            // Top face.
            Path { path in
                path.move(to: CGPoint(x: 0, y: depth))
                path.addLine(to: CGPoint(x: depth, y: 0))
                path.addLine(to: CGPoint(x: side + depth, y: 0))
                path.addLine(to: CGPoint(x: side, y: depth))
                path.closeSubpath()
            }
            .fill(colour.opacity(0.65))
            .overlay {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: depth))
                    path.addLine(to: CGPoint(x: depth, y: 0))
                    path.addLine(to: CGPoint(x: side + depth, y: 0))
                    path.addLine(to: CGPoint(x: side, y: depth))
                    path.closeSubpath()
                }
                .stroke(GardenStyle.ink.opacity(0.3), lineWidth: 1)
            }
            // Side face.
            Path { path in
                path.move(to: CGPoint(x: side, y: depth))
                path.addLine(to: CGPoint(x: side + depth, y: 0))
                path.addLine(to: CGPoint(x: side + depth, y: side))
                path.addLine(to: CGPoint(x: side, y: side + depth))
                path.closeSubpath()
            }
            .fill(colour)
            .overlay {
                // Darker side face (no iOS 18 colour mixing needed).
                Path { path in
                    path.move(to: CGPoint(x: side, y: depth))
                    path.addLine(to: CGPoint(x: side + depth, y: 0))
                    path.addLine(to: CGPoint(x: side + depth, y: side))
                    path.addLine(to: CGPoint(x: side, y: side + depth))
                    path.closeSubpath()
                }
                .fill(Color.black.opacity(0.28))
            }
            .overlay {
                Path { path in
                    path.move(to: CGPoint(x: side, y: depth))
                    path.addLine(to: CGPoint(x: side + depth, y: 0))
                    path.addLine(to: CGPoint(x: side + depth, y: side))
                    path.addLine(to: CGPoint(x: side, y: side + depth))
                    path.closeSubpath()
                }
                .stroke(GardenStyle.ink.opacity(0.3), lineWidth: 1)
            }
            // Front face with the grid.
            RoundedRectangle(cornerRadius: 3)
                .fill(colour)
                .overlay {
                    Path { path in
                        for index in 1..<10 {
                            let offset = side * CGFloat(index) / 10
                            path.move(to: CGPoint(x: offset, y: 0))
                            path.addLine(to: CGPoint(x: offset, y: side))
                            path.move(to: CGPoint(x: 0, y: offset))
                            path.addLine(to: CGPoint(x: side, y: offset))
                        }
                    }
                    .stroke(Color.white.opacity(0.4), lineWidth: 1)
                }
                .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(GardenStyle.ink.opacity(0.6), lineWidth: 1.5) }
                .frame(width: side, height: side)
                .offset(y: 0)
        }
        .frame(width: side + depth, height: side + depth, alignment: .bottomLeading)
    }
}

/// A tray bin: tap to add one block of its place, or drag a block out of it.
private struct TrayBin: View {
    let unit: PlaceValueUnit
    let tint: Color
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                PlaceBlockView(unit: unit)
                    .scaleEffect(unit == .ones ? 2 : (unit == .tens ? 0.8 : 0.55))
                    .frame(width: 80, height: 90)
                Text(unit.singular)
                    .font(.garden(.subheadline, weight: .bold))
                    .foregroundStyle(GardenStyle.ink)
            }
            .frame(minWidth: 96, minHeight: 136)
            .padding(8)
            .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 18))
            .overlay {
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(tint.opacity(0.35), lineWidth: 1.5)
            }
            .opacity(isEnabled ? 1 : 0.5)
        }
        .buttonStyle(BouncyButtonStyle())
        .disabled(!isEnabled)
        .accessibilityLabel("Brikke: \(unit.singular)")
        .accessibilityHint("Trykk for å legge én \(unit.singular) på arbeidsplassen, eller dra den dit")
        .accessibilityIdentifier("place.tray.\(unit.rawValue)")
    }
}

/// A number to pick in a reading task.
private struct NumeralChoiceCard: View {
    let number: Int
    let tint: Color
    let isTried: Bool

    var body: some View {
        VStack(spacing: 6) {
            Text(verbatim: String(number))
                .font(.display(40))
                .monospacedDigit()
                .foregroundStyle(GardenStyle.ink)
                .opacity(isTried ? 0.65 : 1)
            if isTried {
                Label("Prøvd", systemImage: "xmark.circle")
                    .font(.garden(.footnote, weight: .bold))
                    .foregroundStyle(GardenStyle.ink)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 84)
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 21))
        .overlay {
            RoundedRectangle(cornerRadius: 21)
                .strokeBorder(tint.opacity(0.35), lineWidth: 1.5)
        }
        .accessibilityElement(children: .ignore)
        // Verbatim, as the number is drawn: a localized text would group the thousands as the iPad's region does,
        // and the comma or point of another region means something else in Norwegian.
        .accessibilityLabel(Text(verbatim: "Tallet \(number)"))
    }
}

/// A block while its column is counted: the blocks of the step swell a little, a loose one more than the others,
/// because a few hundredths of so small a square cannot be seen. The blocks that are still to be counted wait in
/// a lighter tone, so that the count can also be followed without sound; when calm this is all that is seen,
/// and nothing swells. Tiles and cubes lie on each other, so a waiting one has white paper under it: paler, but
/// not see-through, or the middle of a fan would stay dark and its edges could not be told apart.
/// Only a count is shown, not the flourish of the solve: there the whole column hops.
private struct SteppedBlock: ViewModifier {
    let unit: PlaceValueUnit
    let index: Int
    let lighting: BeadLighting?
    let calm: Bool

    func body(content: Content) -> some View {
        let count = lighting.flatMap { $0.dims ? $0 : nil }
        let isStepped = count?.pulse.contains(index) ?? false
        let isWaiting = count.map { index >= $0.lit } ?? false
        content
            .opacity(isWaiting ? (calm ? 0.45 : 0.35) : 1)
            .background {
                if count != nil, unit == .hundreds || unit == .thousands {
                    // There at once, while the block above it still fades to its lighter tone.
                    FannedBlockShape(unit: unit)
                        .fill(.white)
                        .opacity(isWaiting ? 1 : 0)
                        .transition(.identity)
                }
            }
            .scaleEffect(isStepped && !calm ? (unit == .ones ? 1.25 : 1.06) : 1)
            // Without a lighting there is no animation: a cancelled count is cleared in one screen update.
            .animation(lighting == nil ? nil : (calm ? .easeOut(duration: 0.2) : Feel.countPulse(calm)), value: lighting?.beat)
    }
}

/// The whole outline of a tile or a cube, with the corners of its drawing.
private struct FannedBlockShape: Shape {
    let unit: PlaceValueUnit

    func path(in rect: CGRect) -> Path {
        guard unit == .thousands else { return Path(roundedRect: rect, cornerRadius: 4) }
        let side = PlaceBlockStyle.tileSide
        let depth = PlaceBlockStyle.cubeDepth
        var path = Path(roundedRect: CGRect(x: 0, y: depth, width: side, height: side), cornerRadius: 3)
        // Top and side face.
        path.addLines([
            CGPoint(x: 0, y: depth), CGPoint(x: depth, y: 0), CGPoint(x: side + depth, y: 0),
            CGPoint(x: side + depth, y: side), CGPoint(x: side, y: side + depth), CGPoint(x: side, y: depth)
        ])
        path.closeSubpath()
        return path
    }
}

/// Lets a column's digit pop once when the count of its blocks ends. The digit is a part of the answer, so it
/// follows the count only while the task is solved.
private struct CountedDigitPop: ViewModifier {
    let track: String
    let isSolved: Bool

    @Environment(\.gardenStage) private var stage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if let stage, !(reduceMotion || GardenStage.isFrozen) {
            Follower(counter: stage.counter, track: track, isSolved: isSolved, content: content)
        } else {
            content
        }
    }

    /// The part that watches the count-along, so that a step draws the digit again and nothing around it.
    private struct Follower<Digit: View>: View {
        @ObservedObject var counter: CountAlong
        let track: String
        let isSolved: Bool
        let content: Digit
        @State private var plays = 0

        var body: some View {
            content
                .keyframeAnimator(initialValue: CGFloat(1), trigger: plays) { digit, scale in
                    // A new puzzle takes the digit back at once.
                    digit.scaleEffect(isSolved ? scale : 1)
                } keyframes: { _ in
                    // Up, back on the spring of `Feel.pop`, and a last straight line that ends exactly at rest.
                    KeyframeTrack {
                        CubicKeyframe(1.15, duration: 0.07)
                        SpringKeyframe(1, duration: 0.26, spring: Spring(response: FeelSpring.pop.response, dampingRatio: FeelSpring.pop.damping))
                        LinearKeyframe(1, duration: 0.02)
                    }
                }
                .onChange(of: counter.pops[track] ?? 0) {
                    if isSolved { plays += 1 }
                }
        }
    }
}

/// The place-value activity of a map node.
struct PlaceValueView: View {
    let task: PlaceValueTask
    let level: PlaceValueLevel

    @AppStorage(StorageKey.speakNorwegian) private var voice = true
    @AppStorage(StorageKey.solvedTotal) private var solvedTotal = 0
    @Environment(\.challengeHost) private var challenge
    @Environment(\.gardenStage) private var stage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var session: PlaceValueSession
    /// The blocks before the last carry, shown for a moment so the ten blocks are seen before
    /// they become one; nil otherwise.
    @State private var beforeCarry: PlaceValueBlocks?
    @State private var isDropTargeted = false
    /// Rises with every carry that is previewed: the outline round the ten blocks draws itself once for each.
    @State private var carryToken = 0
    /// The block that the last placing step brought, until a block is taken away or broken, or a new puzzle comes.
    @State private var landed: LandedBlock?
    /// Rises with every block that lands.
    @State private var landToken = 0

    /// A block by its place and its position in that place's pile.
    private struct LandedBlock: Equatable {
        let unit: PlaceValueUnit
        let index: Int
    }

    init(task: PlaceValueTask, level: PlaceValueLevel) {
        self.task = task
        self.level = level
        _session = State(initialValue: PlaceValueSession(task: task, level: level))
    }

    private var tint: Color { GardenStyle.soil }
    private var shownBlocks: PlaceValueBlocks { beforeCarry ?? session.blocks }
    private var calm: Bool { reduceMotion || GardenStage.isFrozen }

    /// Columns on the workspace: the level's places, highest first.
    private var columns: [PlaceValueUnit] {
        level.units.reversed()
    }

    /// The count of the solution, from the highest place down. Nil while the task is open: the number of blocks
    /// is then what the child is working out.
    private var solvedPlan: TonePlan? {
        session.isSolved ? SessionTones.place(before: session, after: session, outcome: .solved) : nil
    }

    /// The name under which a place's blocks are counted.
    private func track(_ unit: PlaceValueUnit) -> String {
        "place.column.\(unit.rawValue)"
    }

    var body: some View {
        GameScaffold(
            title: "Plassverdi",
            subtitle: subtitle,
            tint: tint,
            creature: .hedgehog,
            mood: session.isSolved ? .happy : (session.hasStarted ? .thinking : .idle),
            progress: session.task == .show ? Double(session.number) / Double(max(session.target, 1)) : (session.isSolved ? 1 : 0)
        ) {
            taskPanel

            if session.task == .show {
                ViewThatFits(in: .horizontal) {
                    // One flat list of arrangements: iPadOS 17.0 never lets go of what a ViewThatFits inside
                    // another one builds at every layout pass.
                    HStack(alignment: .top, spacing: 20) {
                        tray(stacked: false)
                        workspace { columnsRow }
                    }
                    VStack(spacing: 18) {
                        tray(stacked: false)
                        workspace { columnsRow }
                    }
                    VStack(spacing: 18) {
                        tray(stacked: false)
                        workspace { scrollingColumns }
                    }
                    VStack(spacing: 18) {
                        tray(stacked: true)
                        workspace { columnsRow }
                    }
                    VStack(spacing: 18) {
                        tray(stacked: true)
                        workspace { scrollingColumns }
                    }
                }
            } else {
                workspace {
                    ViewThatFits(in: .horizontal) {
                        columnsRow
                        // Four places are a little too wide for an iPad mini in portrait.
                        columnsRow(tight: true)
                        scrollingColumns
                    }
                }
            }

            if session.task == .read {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 220), spacing: 14)], spacing: 14) {
                    ForEach(session.choices, id: \.self) { choice in
                        let tried = session.triedChoices.contains(choice)
                        Button {
                            answer(choice)
                        } label: {
                            NumeralChoiceCard(number: choice, tint: tint, isTried: tried)
                        }
                        .buttonStyle(BouncyButtonStyle())
                        .disabled(session.isSolved)
                        .accessibilityHint(Text(verbatim: tried ? "Du har prøvd dette tallet" : "Trykk for å svare \(choice)"))
                        .accessibilityIdentifier("place.choice.\(choice)")
                    }
                }
            }

            if let feedback = session.feedback {
                StatusMessage(text: feedback, isSuccess: session.isSolved)
            }

            if session.isSolved {
                BigActionButton(
                    label: "Neste oppgave",
                    symbol: "arrow.right.circle.fill",
                    tint: tint,
                    identifier: "game.next",
                    hint: "Lager en ny oppgave",
                    sound: .paper,
                    action: startNewPuzzle
                )
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) {
                        readPromptButton
                        hintButton
                        Spacer(minLength: 0)
                        if session.task == .takeAway { restoreButton }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        readPromptButton
                        hintButton
                        if session.task == .takeAway { restoreButton }
                    }
                }
            }
        }
        .onAppear(perform: speakPromptIfEnabled)
    }

    private var subtitle: String {
        switch session.task {
        case .show: return "Legg brikker på arbeidsplassen til tallet er bygget. Ti like brikker blir til én større."
        case .read: return "Tell brikkene og velg tallet de viser."
        case .takeAway: return "Trykk på enerne for å ta bort. Trykk på en tier for å veksle den i ti enere."
        }
    }

    // MARK: Task

    private var taskPanel: some View {
        WhitePanel {
            VStack(spacing: 10) {
                switch session.task {
                case .show:
                    Text("Vis tallet")
                        .font(.garden(.title3, weight: .semibold))
                        .foregroundStyle(GardenStyle.muted)
                    Text(verbatim: String(session.target))
                        .font(.display(64))
                        .monospacedDigit()
                        .foregroundStyle(GardenStyle.purple)
                        .accessibilityLabel(session.prompt)
                        .accessibilityIdentifier("place.target")
                case .read:
                    Text("Hvilket tall viser brikkene?")
                        .font(.garden(.title2, weight: .bold))
                        .foregroundStyle(GardenStyle.ink)
                        .multilineTextAlignment(.center)
                        .accessibilityLabel(session.prompt)
                        .accessibilityIdentifier("place.target")
                        .countAction(track(level.units.last ?? .ones), plan: { solvedPlan })
                case .takeAway:
                    Text("Ta bort")
                        .font(.garden(.title3, weight: .semibold))
                        .foregroundStyle(GardenStyle.muted)
                    HStack(spacing: 14) {
                        Text(verbatim: String(session.target))
                            .font(.display(56))
                            .monospacedDigit()
                            .foregroundStyle(GardenStyle.purple)
                        Text("−")
                            .font(.display(40))
                            .foregroundStyle(GardenStyle.ink)
                        Text(verbatim: String(session.target - session.answer))
                            .font(.display(56))
                            .monospacedDigit()
                            .foregroundStyle(GardenStyle.teal)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(session.prompt)
                    .accessibilityIdentifier("place.target")
                    Text(verbatim: "Tatt bort: \(session.target - session.number) av \(session.target - session.answer)")
                        .font(.garden(.subheadline, weight: .semibold))
                        .foregroundStyle(GardenStyle.muted)
                        .monospacedDigit()
                        .accessibilityIdentifier("place.removed")
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Tray and workspace

    private func tray(stacked: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Brikker")
                .font(.garden(.subheadline, weight: .bold))
                .foregroundStyle(GardenStyle.muted)
                .accessibilityAddTraits(.isHeader)
            if stacked {
                VStack(spacing: 10) { bins }
            } else {
                HStack(alignment: .top, spacing: 10) { bins }
            }
        }
    }

    @ViewBuilder
    private var bins: some View {
        ForEach(columns, id: \.self) { unit in
            let bin = TrayBin(unit: unit, tint: tint, isEnabled: !session.isSolved) {
                add(unit)
            }
            if session.isSolved {
                bin
            } else {
                bin.draggable("place.\(unit.rawValue)")
            }
        }
    }

    private var columnsRow: some View {
        columnsRow(tight: false)
    }

    /// The columns side by side. The tight row has the same blocks with less air between and around them: with it
    /// four places stand whole in the 692 pt that the smallest iPad has in portrait, also at the largest text.
    private func columnsRow(tight: Bool) -> some View {
        HStack(alignment: .bottom, spacing: tight ? 6 : 14) {
            ForEach(columns, id: \.self) { unit in
                column(unit, margin: tight ? 5 : 8)
                    .solvedHop(order: columns.firstIndex(of: unit) ?? 0, lift: 6, gap: 0.15)
            }
        }
        .padding(tight ? 8 : 16)
    }

    /// The columns keep their widths for the whole task; only a window narrower than nine blocks of each place
    /// side by side (Split View) makes the row scroll sideways. The ideal width of nought lets a `ViewThatFits`
    /// choose the scrolling row for the width of what stands above it.
    private var scrollingColumns: some View {
        ScrollView(.horizontal) { columnsRow }.frame(idealWidth: 0)
    }

    private func workspace<Columns: View>(@ViewBuilder columns: () -> Columns) -> some View {
        VStack(spacing: 10) {
            columns()
            .frame(maxWidth: .infinity, minHeight: PlaceBlockStyle.rodLength + 90)
            .background(.white, in: RoundedRectangle(cornerRadius: 24))
            .overlay {
                RoundedRectangle(cornerRadius: 24)
                    .strokeBorder(isDropTargeted ? tint : GardenStyle.lightLine, style: StrokeStyle(lineWidth: isDropTargeted ? 3 : 1.2, dash: isDropTargeted ? [10, 6] : []))
            }
            .solvedGlow(tint: tint, cornerRadius: 24)
            .dropDestination(for: String.self) { items, _ in
                guard let item = items.first, item.hasPrefix("place."),
                      let raw = Int(item.dropFirst("place.".count)), let unit = PlaceValueUnit(rawValue: raw)
                else { return false }
                return add(unit) != .rejected
            } isTargeted: { targeted in
                isDropTargeted = targeted && session.task == .show && !session.isSolved
            }

            if session.task != .read {
                Text(verbatim: "Ditt tall: \(session.number)")
                    .font(.display(26))
                    .monospacedDigit()
                    .foregroundStyle(GardenStyle.ink)
                    .contentTransition(.numericText())
                    .accessibilityIdentifier("place.number")
                    .countAction(track(level.units.last ?? .ones), plan: { solvedPlan })
            }
        }
    }

    /// One place on the workspace: its name and digit above the stacked blocks. In show and
    /// take-away tasks the whole column is a button: it takes one block away (ones, or any
    /// place while showing) or breaks a block into ten smaller ones (take away). `margin` is the air on either
    /// side of the widest pile the place can hold.
    private func column(_ unit: PlaceValueUnit, margin: CGFloat) -> some View {
        let count = shownBlocks[unit]
        // Only the place that is about to carry ever holds ten blocks in the preview.
        let isBundling = (beforeCarry?[unit] ?? 0) >= PlaceValueUnit.regroupCount
        let content = VStack(spacing: 8) {
            // In a reading task the digits above the columns would spell the answer, so the
            // child counts the blocks; VoiceOver still hears the count in the column label.
            if session.task != .read {
                Text(verbatim: String(count))
                    .font(.display(28))
                    .monospacedDigit()
                    .foregroundStyle(count > 0 ? PlaceBlockStyle.colour(for: unit) : GardenStyle.muted)
                    .contentTransition(.numericText())
                    // Not before a digit that the solving step changes has turned into its new value, which in a
                    // carry it does when the preview ends.
                    .solvedPop(order: beforeCarry == nil ? 1 : 2)
                    .modifier(CountedDigitPop(track: track(unit), isSolved: session.isSolved))
            }
            Text(unit.title)
                .font(.garden(.caption, weight: .bold))
                .foregroundStyle(GardenStyle.muted)
            CountedFrame(track(unit), plan: { solvedPlan }) { lighting in
                blocks(unit, count: count, lighting: lighting)
            }
            .overlay {
                if isBundling {
                    // A little air round the blocks, and gone with the preview, not a frame later.
                    BundleOutline(trigger: carryToken, tint: PlaceBlockStyle.colour(for: unit))
                        .padding(-5)
                        .transition(.identity)
                }
            }
            .frame(maxWidth: .infinity, minHeight: PlaceBlockStyle.rodLength + 10, alignment: .bottom)
        }
        .frame(minWidth: PlaceBlockStyle.columnWidth(for: unit, task: session.task) + 2 * margin, maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(PlaceBlockStyle.colour(for: unit).opacity(0.07), in: RoundedRectangle(cornerRadius: 16))

        return Group {
            if session.task == .read {
                content
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(columnLabel(unit, count: count))
            } else {
                Button {
                    tapColumn(unit)
                } label: {
                    content
                }
                .buttonStyle(BouncyButtonStyle())
                .disabled(session.isSolved || count == 0)
                .accessibilityLabel(columnLabel(unit, count: count))
                .accessibilityHint(columnHint(unit))
            }
        }
        .accessibilityIdentifier("place.column.\(unit.rawValue)")
    }

    private func columnLabel(_ unit: PlaceValueUnit, count: Int) -> String {
        "\(unit.title): \(count)"
    }

    private func columnHint(_ unit: PlaceValueUnit) -> String {
        switch session.task {
        case .show: return "Trykk for å ta bort én \(unit.singular)"
        case .takeAway: return unit == .ones ? "Trykk for å ta bort én ener" : "Trykk for å veksle én \(unit.singular) i ti mindre brikker"
        case .read: return ""
        }
    }

    /// The blocks of one place, stacked so that even nine fit: rods side by side, loose ones in
    /// ten-frames (two columns of five, filled from the bottom, at the same size as a rod's unit
    /// cells, so ten ones are exactly as big as the rod they become), tiles and cubes fanned.
    /// Every block is a direct child of its pile, also a one in the second ten-frame, so that each
    /// of the ten blocks of a broken one has a transition of its own.
    @ViewBuilder
    private func blocks(_ unit: PlaceValueUnit, count: Int, lighting: BeadLighting?) -> some View {
        switch unit {
        case .ones:
            let frames = max(1, (count + 9) / 10)
            ZStack(alignment: .bottomLeading) {
                ForEach(0..<count, id: \.self) { index in
                    let offset = PlaceBlockStyle.offset(ofOne: index, of: count)
                    let side = PlaceBlockStyle.unit
                    block(unit, index: index, lighting: lighting)
                        .offset(offset)
                        // The block grows from its own bottom edge, wherever in the pile it stands.
                        .transition(blockTransition(
                            anchor: UnitPoint(x: 0.5 + offset.width / side, y: 1 + offset.height / side),
                            order: unfoldOrder(unit, index: index, count: count)
                        ))
                }
            }
            .frame(
                width: CGFloat(frames) * PlaceBlockStyle.frameWidth + CGFloat(frames - 1) * PlaceBlockStyle.frameGap,
                height: PlaceBlockStyle.frameHeight,
                alignment: .bottomLeading
            )
        case .tens:
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(0..<count, id: \.self) { index in
                    block(unit, index: index, lighting: lighting)
                        .transition(blockTransition(order: unfoldOrder(unit, index: index, count: count)))
                }
            }
        case .hundreds, .thousands:
            let fan = PlaceBlockStyle.fan
            ZStack(alignment: .bottomLeading) {
                ForEach(0..<count, id: \.self) { index in
                    block(unit, index: index, lighting: lighting)
                        .offset(x: CGFloat(index) * fan, y: -CGFloat(index) * fan)
                        .transition(blockTransition(order: unfoldOrder(unit, index: index, count: count)))
                }
            }
            .frame(
                width: PlaceBlockStyle.size(of: unit).width + CGFloat(max(count - 1, 0)) * fan,
                height: PlaceBlockStyle.size(of: unit).height + CGFloat(max(count - 1, 0)) * fan,
                alignment: .bottomLeading
            )
        }
    }

    /// One block of a pile, with the swell of its count and, for the block that has just arrived, its landing.
    private func block(_ unit: PlaceValueUnit, index: Int, lighting: BeadLighting?) -> some View {
        PlaceBlockView(unit: unit)
            .modifier(SteppedBlock(unit: unit, index: index, lighting: lighting, calm: calm))
            .landing(trigger: landed == LandedBlock(unit: unit, index: index) ? landToken : 0, momentum: false)
    }

    /// The turn of a block among the ten that a broken block has just become; nil for every other block.
    private func unfoldOrder(_ unit: PlaceValueUnit, index: Int, count: Int) -> Int? {
        guard session.lastBorrow?.previous == unit else { return nil }
        let order = index - (count - PlaceValueUnit.regroupCount)
        return order >= 0 ? order : nil
    }

    /// Blocks scale in where they arrive (from the tray, from a carry, from a broken block) and
    /// slide off towards the next place up when they leave (a carry, or a block taken away).
    /// The ten blocks of a broken one come 0.03 s apart, as their notes do.
    /// Plain under Reduce Motion.
    private func blockTransition(anchor: UnitPoint = .bottom, order: Int?) -> AnyTransition {
        if reduceMotion { return .identity }
        var insertion = AnyTransition.scale(scale: 0.4, anchor: anchor).combined(with: .opacity)
        if let order, !calm {
            insertion = insertion.animation(Motion.spring(reduceMotion)?.delay(0.03 * Double(order)))
        }
        return .asymmetric(
            insertion: insertion,
            removal: .offset(x: -36, y: -10).combined(with: .opacity)
        )
    }

    // MARK: Buttons

    private var readPromptButton: some View {
        SecondaryActionButton(label: "Les opp oppgaven", symbol: "speaker.wave.2.fill", tint: tint, identifier: "game.readPrompt", action: readPromptAloud)
    }

    private var hintButton: some View {
        SecondaryActionButton(label: "Få et hint", symbol: "lightbulb.fill", tint: tint, identifier: "place.hint", action: showHint)
    }

    private var restoreButton: some View {
        SecondaryActionButton(label: "Legg tilbake", symbol: "arrow.uturn.backward", tint: tint, identifier: "place.restore", action: restoreLast)
    }

    // MARK: Actions

    @discardableResult
    private func add(_ unit: PlaceValueUnit) -> AnswerOutcome {
        guard beforeCarry == nil else { return .ignored }
        let before = session
        let outcome = withAnimation(Motion.spring(reduceMotion)) {
            let outcome = session.add(unit)
            if outcome == .progress || outcome == .solved {
                // A block that sets off a carry becomes a part of the next one, which lands when the preview ends.
                if session.lastCarries.isEmpty {
                    land(unit)
                } else {
                    landed = nil
                    if !reduceMotion {
                        // Show the ten blocks for a moment, then let them become one. The preview begins in the
                        // same animated change as the move, so the nine that lie there do not jump.
                        var preview = before.blocks
                        preview[unit] += 1
                        beforeCarry = preview
                        carryToken += 1
                    }
                }
            }
            return outcome
        }
        if beforeCarry != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                withAnimation(.spring(response: 0.5, dampingFraction: 0.75)) {
                    // The one new block of the highest carry lands. Not when a new puzzle has ended the preview.
                    if beforeCarry != nil, let arrived = session.lastCarries.keys.max()?.next { land(arrived) }
                    beforeCarry = nil
                }
            }
        }
        respond(to: outcome, before: before)
        return outcome
    }

    /// Marks the newest block of `unit` as the one that has just landed. Called in the step that brings the block.
    private func land(_ unit: PlaceValueUnit) {
        landToken += 1
        landed = LandedBlock(unit: unit, index: session.blocks[unit] - 1)
    }

    private func tapColumn(_ unit: PlaceValueUnit) {
        guard beforeCarry == nil else { return }
        let before = session
        let outcome: AnswerOutcome
        if session.task == .takeAway, unit != .ones {
            outcome = withAnimation(Motion.spring(reduceMotion)) { session.borrow(unit) }
        } else {
            outcome = withAnimation(Motion.spring(reduceMotion)) { session.removeOne(unit) }
        }
        if outcome == .progress || outcome == .solved { landed = nil }
        respond(to: outcome, before: before)
    }

    private func restoreLast() {
        let before = session
        let outcome = withAnimation(Motion.spring(reduceMotion)) {
            let outcome = session.restoreLast()
            if outcome == .progress, let restored = before.removed.last { land(restored) }
            return outcome
        }
        respond(to: outcome, before: before)
    }

    private func answer(_ choice: Int) {
        let before = session
        let outcome = withAnimation(Motion.spring(reduceMotion)) { session.answer(choice) }
        respond(to: outcome, before: before)
    }

    private func showHint() {
        session.showHint()
        if let feedback = session.feedback {
            VoiceOverAnnouncer.announce(feedback)
            NorwegianVoice.shared.say(feedback, enabled: voice)
        }
    }

    private func readPromptAloud() {
        NorwegianVoice.shared.say(session.prompt, enabled: true, deferToVoiceOver: false)
    }

    private func speakPromptIfEnabled() {
        NorwegianVoice.shared.say(session.prompt, enabled: voice)
    }

    private func startNewPuzzle() {
        withAnimation(Motion.quick(reduceMotion)) {
            session = PlaceValueSession(task: task, level: level)
            beforeCarry = nil
            landed = nil
        }
        speakPromptIfEnabled()
    }

    private func respond(to outcome: AnswerOutcome, before: PlaceValueSession) {
        if outcome == .solved {
            solvedTotal += 1
        }
        challenge?.report(outcome)
        GameFeedback.react(to: outcome, feedback: session.feedback, voiceEnabled: voice,
                           tones: SessionTones.place(before: before, after: session, outcome: outcome), stage: stage)
    }
}
