import Foundation

// The tone plan of every activity event (version 14), derived from the session before and after
// the move, so that what sounds can never disagree with what the session holds. Views pass these
// results on and never build a plan themselves. Foundation only.

/// The plan of every activity event: notes for a valid step or a counted quantity, nil for a wrong or refused move.
///
/// A counted plan names its tracks by the identifiers the screens wrap their frames with, and nothing else links a
/// plan to the frame that lights for it: "build.target"; "pair.frame"; "split.left" and "split.right";
/// "workshop.first", "workshop.second" and "workshop.total" (the sum is counted on the total); "bar.zone" for built
/// bars and "bar.shelf" for the two parts of a cut; "place.column.0" ... "place.column.3" by power of ten; and
/// "balance.right".
///
/// The functions that take an outcome answer nil for `.rejected`, `.incorrect` and `.ignored`, so a refused move or
/// a wrong answer can never sound like a quantity. For `.progress` they answer the strum or run of the move that
/// leads from `before` to `after`; for `.solved` the count-along of the solved state, which needs `after` alone.
/// Only a session that is solved has a solved state: for any other session `.solved` answers nil as well, so that
/// no plan can count what a task asks for (the empty slots, the blocks of a reading task) before the answer is given.
enum SessionTones {
    // MARK: Bygg tallet

    /// A piece placed: its units, counted on from the total before. A piece taken back: the same notes backwards.
    /// Solved: the target counted piece by piece in the order the pieces were laid, the voices alternating.
    static func build(before: BuildSession, after: BuildSession, outcome: AnswerOutcome) -> TonePlan? {
        switch outcome {
        case .solved:
            guard after.isSolved else { return nil }
            let pieces = CountTrack(id: "build.target", segments: after.selected.map(\.value))
            return .countAlong([pieces], columns: after.level.dotColumns)
        case .progress:
            let placed = after.selected.filter { piece in !before.isSelected(piece) }
            let takenBack = before.selected.filter { piece in !after.isSelected(piece) }
            if placed.count == 1, takenBack.isEmpty {
                return .strum(base: before.currentTotal, adding: placed[0].value)
            }
            if takenBack.count == 1, placed.isEmpty {
                return .strum(base: after.currentTotal, removing: takenBack[0].value)
            }
            return nil
        case .rejected, .incorrect, .ignored:
            return nil
        }
    }

    /// Tap to count: the target.
    static func given(build session: BuildSession) -> TonePlan {
        .countAlong([CountTrack(id: "build.target", segments: [session.target])], columns: session.level.dotColumns)
    }

    // MARK: Finn tallvennen

    /// Solved: counting on from the given dots, which stay lit, through the answer's dots on the second voice.
    static func pair(after: PairSession, outcome: AnswerOutcome) -> TonePlan? {
        guard outcome == .solved, after.isSolved else { return nil }
        let frame = CountTrack(id: "pair.frame", segments: [after.given, after.answer], startLit: after.given)
        return .countAlong([frame], columns: after.level.dotColumns)
    }

    /// The given dots only, never the empty slots.
    static func given(pair session: PairSession) -> TonePlan {
        .countAlong([CountTrack(id: "pair.frame", segments: [session.given])], columns: session.level.dotColumns)
    }

    // MARK: Del opp

    /// One step of the slider or of a stepper: the note of the left group's size, never of its distance from the
    /// wanted split. Nil when the left group did not change.
    static func splitStep(before: SplitSession, after: SplitSession) -> TonePlan? {
        before.left == after.left ? nil : .step(from: before.left, to: after.left)
    }

    /// The left group on voice 1, then the right group on voice 2, each from its own place 1.
    static func splitSolved(_ session: SplitSession) -> TonePlan {
        .countAlong([splitTrack(session, left: true), splitTrack(session, left: false)], columns: session.level.dotColumns)
    }

    /// Tap to count: one group, as the child has set it.
    static func given(split session: SplitSession, left: Bool) -> TonePlan {
        .countAlong([splitTrack(session, left: left)], columns: session.level.dotColumns)
    }

    private static func splitTrack(_ session: SplitSession, left: Bool) -> CountTrack {
        left
            ? CountTrack(id: "split.left", segments: [session.left])
            : CountTrack(id: "split.right", segments: [session.right], startsOnSecondVoice: true)
    }

    // MARK: Tallverkstedet

    /// Plus or minus on the first number: a step note on voice 1; on the second number: on voice 2. Nil when
    /// neither number changed, or both did (a new upper limit, which is not a step).
    static func workshopStep(before: WorkshopSession, after: WorkshopSession) -> TonePlan? {
        switch (before.first != after.first, before.second != after.second) {
        case (true, false): return .step(from: before.first, to: after.first)
        case (false, true): return .step(from: before.second, to: after.second, second: true)
        default: return nil
        }
    }

    /// The whole sum, counted on the total frame in two voices.
    static func workshopSum(_ session: WorkshopSession) -> TonePlan {
        given(workshop: session, part: 2)
    }

    /// `part`: 0 first, 1 second, 2 total. Any other part counts nothing.
    static func given(workshop session: WorkshopSession, part: Int) -> TonePlan {
        let track: CountTrack
        switch part {
        case 0: track = CountTrack(id: "workshop.first", segments: [session.first])
        case 1: track = CountTrack(id: "workshop.second", segments: [session.second], startsOnSecondVoice: true)
        case 2: track = CountTrack(id: "workshop.total", segments: [session.first, session.second])
        default: return .countAlong([], columns: session.dotColumns)
        }
        return .countAlong([track], columns: session.dotColumns)
    }

    // MARK: Tallstolpene

    /// A bar placed or taken back: a strum that counts on from the built total. Two bars joined: one run in two
    /// voices. A bar cut: its two parts with a breath between. Solved: the built total as tens rods and a unit bar,
    /// or the two parts of the cut.
    static func bar(before: BarSession, after: BarSession, outcome: AnswerOutcome) -> TonePlan? {
        switch outcome {
        case .solved:
            guard after.isSolved else { return nil }
            switch after.mode {
            case .build:
                let rods = [Int](repeating: BarRules.maximumBarValue, count: after.rods)
                return .bars(rods + (after.units > 0 ? [after.units] : []), track: "bar.zone")
            case .split:
                return .bars(after.shelf.map(\.value), track: "bar.shelf")
            }
        case .progress:
            if after.placed.count == before.placed.count + 1, let bar = after.placed.last {
                return .strum(base: before.placedTotal, adding: bar.value)
            }
            if after.placed.count == before.placed.count - 1, let bar = before.placed.last {
                return .strum(base: after.placedTotal, removing: bar.value)
            }
            guard after.placed.count == before.placed.count else { return nil }
            let made = after.shelf.filter { bar in !before.shelf.contains { $0.id == bar.id } }
            let gone = before.shelf.filter { bar in !after.shelf.contains { $0.id == bar.id } }
            if made.count == 1, gone.count == 2 {
                return joined(gone, into: made[0], before: before, after: after)
            }
            if made.count == 2, gone.count == 1, after.lastSplit == made.map(\.id) {
                return .barCut(bottom: made[0].value, top: made[1].value)
            }
            return nil
        case .rejected, .incorrect, .ignored:
            return nil
        }
    }

    /// The run of two joined bars, the target's units first. The new bar stands where the target stood, so the
    /// target is the bar that holds that place once the moved bar is gone. When the two stood side by side either
    /// of them fits; then the session's sentence, which names the target first, decides.
    private static func joined(_ gone: [NumberPiece], into made: NumberPiece, before: BarSession, after: BarSession) -> TonePlan? {
        guard let place = after.shelf.firstIndex(where: { $0.id == made.id }) else { return nil }
        func standsThere(_ target: NumberPiece, without moved: NumberPiece) -> Bool {
            let rest = before.shelf.filter { $0.id != moved.id }
            return rest.indices.contains(place) && rest[place].id == target.id
        }
        let fitting = [(target: gone[0], moved: gone[1]), (target: gone[1], moved: gone[0])]
            .filter { standsThere($0.target, without: $0.moved) }
        let named = fitting.first { after.feedback == GameCopy.barCombined($0.target.value, $0.moved.value) }
        guard let pair = named ?? fitting.first else { return nil }
        return .barsJoined(target: pair.target.value, moved: pair.moved.value)
    }

    // MARK: Plassverdi

    /// A block added: its own sound, and the sound of every carry it set off. A block taken away: its sound, softer.
    /// A block broken: ten of the place below. Solved: the blocks counted from the highest place down.
    static func place(before: PlaceValueSession, after: PlaceValueSession, outcome: AnswerOutcome) -> TonePlan? {
        switch outcome {
        case .solved:
            guard after.isSolved else { return nil }
            let blocks = after.blocks
            return .blocks(ones: blocks[.ones], tens: blocks[.tens], hundreds: blocks[.hundreds], thousands: blocks[.thousands])
        case .progress:
            let change = after.number - before.number
            if change == 0 {
                // The number is the same and the blocks are not: one block was broken into ten of the place below.
                guard after.blocks != before.blocks, let unit = after.lastBorrow else { return nil }
                return .borrow(from: unit.rawValue)
            }
            guard let unit = PlaceValueUnit.allCases.first(where: { $0.value == abs(change) }) else { return nil }
            if change > 0 {
                // The place held one block more before anything was carried: the tenth unit sounds as the tenth.
                return added(unit, countAfter: before.blocks[unit] + 1, carried: after.lastCarries.keys.sorted())
            }
            return .blockRemoved(power: unit.rawValue, countBefore: before.blocks[unit])
        case .rejected, .incorrect, .ignored:
            return nil
        }
    }

    /// A block added, with the carries of that move, lowest place first. Carries normally climb from the block's own
    /// place, and `blockAdded` sounds exactly that. Only after a block was broken can a lower place hold ten or more
    /// and carry in the same move; every carry then still sounds the place it carried into, each in its turn.
    private static func added(_ unit: PlaceValueUnit, countAfter: Int, carried: [PlaceValueUnit]) -> TonePlan {
        let climbs = carried.enumerated().allSatisfy { $0.element.rawValue == unit.rawValue + $0.offset }
        if climbs {
            return .blockAdded(power: unit.rawValue, countAfter: countAfter, carries: carried.count)
        }
        var plan = TonePlan.blockAdded(power: unit.rawValue, countAfter: countAfter, carries: 0)
        for (turn, place) in carried.enumerated() where !plan.steps.isEmpty {
            // One carry out of `place`, as the plan of a tenth block of that place sounds it, moved to its turn.
            guard let carry = TonePlan.blockAdded(power: place.rawValue, countAfter: 10, carries: 1).steps.first?.events.last else { continue }
            plan.steps[0].events.append(ToneEvent(offset: Double(turn + 1) * carry.offset, sound: carry.sound, gain: carry.gain))
        }
        return plan
    }

    // MARK: Likevekt

    /// A plus card: its run and the echo of its mirror. A minus card: the amount up and down again, into a rest.
    /// A division: the run of one part of the right side, once per part. Solved: the bud's arpeggio, then the
    /// revealed number counted on the cards of the right side.
    static func balance(before: BalanceSession, after: BalanceSession, outcome: AnswerOutcome) -> TonePlan? {
        switch outcome {
        case .solved:
            guard after.isSolved else { return nil }
            return .budOpened(cards: after.rightCards.map(\.value))
        case .progress:
            guard after.moves == before.moves + 1, let effect = after.lastEffect else { return nil }
            if let divisor = effect.divisor {
                return .equalParts(part: after.right, count: divisor)
            }
            guard let card = effect.leftCard else { return nil }
            return card.isInverse ? .cancel(card.value) : .card(card.value)
        case .rejected, .incorrect, .ignored:
            return nil
        }
    }
}
