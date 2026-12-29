import Foundation
#if TALLHAGEN_XCTEST
@testable import Tallhagen
#endif

// Shared invariant checks for everything that is written without SwiftUI: the math logic and the
// game sessions, the sound cues and the count notes, the garden's music and its speech gate, the
// numbers behind the motion, and the garden's ledger with the map's replays.
// `Tests/main.swift` runs them with plain `swiftc` (macOS or Linux), and the Xcode unit-test
// target runs the very same functions and reports each failure through XCTFail.

/// Collects check results. Unlike `assert`, these checks run in every build configuration.
final class LogicChecker {
    private let report: (String) -> Void
    private(set) var total = 0
    private(set) var failures = 0

    init(report: @escaping (String) -> Void) {
        self.report = report
    }

    func check(_ condition: Bool, _ message: @autoclosure () -> String) {
        total += 1
        if !condition {
            failures += 1
            report(message())
        }
    }

    func equal<T: Equatable>(_ actual: T, _ expected: T, _ label: @autoclosure () -> String) {
        check(actual == expected, "\(label()): expected \(expected), got \(actual)")
    }
}

enum LogicChecks {
    static let maximums = [10, 20, 30, 40, 100]

    // MARK: Puzzle validity

    static func checkBuild(_ c: LogicChecker, _ puzzle: BuildPuzzle, level: LearningLevel) {
        let range = BuildPuzzle.targetRange(for: level)
        c.check(range.contains(puzzle.target), "Build target \(puzzle.target) outside \(range) for \(level)")
        c.check(puzzle.target <= level.maximum, "Build target \(puzzle.target) above maximum \(level.maximum)")
        c.check(puzzle.solution.0 >= 1 && puzzle.solution.1 >= 1, "Build solution operands must be positive")
        c.check(puzzle.solution.0 + puzzle.solution.1 == puzzle.target, "Build solution must sum to target")
        c.equal(puzzle.pieces.count, 5, "Build piece count")
        c.equal(Set(puzzle.pieces.map(\.id)).count, 5, "Build piece identities must be distinct")
        c.check(puzzle.pieces.allSatisfy { (1..<puzzle.target).contains($0.value) },
                "Build pieces must be positive and below target \(puzzle.target)")
        // Always two checks (one per operand) so the total check count is reproducible.
        let requiredCount = puzzle.solution.0 == puzzle.solution.1 ? 2 : 1
        for number in [puzzle.solution.0, puzzle.solution.1] {
            c.check(puzzle.pieces.filter { $0.value == number }.count >= requiredCount,
                    "Build pieces must contain the solution value \(number)")
        }
        c.check(BuildPuzzle.completion(for: puzzle.target, from: puzzle.pieces) != nil,
                "Build puzzle \(puzzle.target) must be solvable from its pieces")
    }

    static func checkPair(_ c: LogicChecker, _ puzzle: PairPuzzle, level: LearningLevel) {
        let range = PairPuzzle.targetRange(for: level)
        c.check(range.contains(puzzle.target), "Pair target \(puzzle.target) outside \(range) for \(level)")
        c.check(puzzle.given >= 1 && puzzle.answer >= 1, "Pair operands must be positive")
        c.check(puzzle.given + puzzle.answer == puzzle.target, "Pair operands must sum to target")
        c.equal(puzzle.choices.count, 4, "Pair choice count")
        c.equal(Set(puzzle.choices).count, 4, "Pair choices must be distinct")
        c.check(puzzle.choices.allSatisfy { (1..<puzzle.target).contains($0) },
                "Pair choices must be positive and below target \(puzzle.target)")
        c.equal(puzzle.choices.filter { $0 == puzzle.answer }.count, 1, "Pair answer must appear exactly once")
    }

    static func checkSplit(_ c: LogicChecker, _ puzzle: SplitPuzzle, level: LearningLevel) {
        let range = SplitPuzzle.totalRange(for: level)
        c.check(range.contains(puzzle.total), "Split total \(puzzle.total) outside \(range) for \(level)")
        c.check((1..<puzzle.total).contains(puzzle.wantedLeft), "Split wantedLeft must be 1...total-1")
        c.check((1..<puzzle.total).contains(puzzle.wantedRight), "Split wantedRight must be 1...total-1")
        c.check(puzzle.wantedLeft + puzzle.wantedRight == puzzle.total, "Split groups must add back to total")
        c.check(puzzle.leftRange == 1...(puzzle.total - 1), "Split leftRange must exclude empty groups")
        c.check(puzzle.startingLeft != puzzle.wantedLeft, "Split must not start on the wanted answer")
        c.check(puzzle.leftRange.contains(puzzle.startingLeft), "Split starting value must be valid")
    }

    // MARK: Levels

    static func checkLevels(_ c: LogicChecker) {
        c.equal(LearningLevel.allCases.map(\.maximum), maximums, "Level maxima")
        c.equal(LearningLevel.allCases.map(\.title), ["Til 10", "Til 20", "Til 30", "Til 40", "Til 100"], "Level titles")
        c.equal(LearningLevel.allCases.map(\.rawValue), [1, 2, 3, 4, 5], "Keep saved level identifiers stable")
        c.equal(LearningLevel.fallback, .practice, "Fallback level")
        c.equal(LearningLevel.starterChoices.map(\.maximum), [20, 40, 100], "Starter choices")
        c.equal(LearningLevel.allCases.map(\.dotColumns), [5, 5, 5, 5, 10], "Rows of five up to 40, rows of ten at 100")
        for level in LearningLevel.allCases {
            c.equal(LearningLevel.resolve(level.rawValue), level, "Resolve stored value \(level.rawValue)")
            c.check(!level.detail.isEmpty, "Level detail text")
            c.check(!level.detail.lowercased().contains("minus"), "No activity teaches subtraction yet, so level copy must not promise it")
        }
        for unknown in [Int.min, -1, 0, 6, 40, 100, Int.max] {
            c.equal(LearningLevel.resolve(unknown), .practice, "Unknown stored level \(unknown) falls back")
        }
        c.equal(BuildPuzzle.targetRange(for: .start), 5...10, "Build range level 1")
        c.equal(BuildPuzzle.targetRange(for: .advanced), 8...40, "Build range level 4")
        c.equal(PairPuzzle.targetRange(for: .advanced), 5...40, "Pair range level 4")
        c.equal(SplitPuzzle.totalRange(for: .advanced), 5...40, "Split range level 4")
        c.equal(BuildPuzzle.targetRange(for: .hundred), 8...100, "Build range level 5")
        c.equal(PairPuzzle.targetRange(for: .hundred), 5...100, "Pair range level 5")
        c.equal(SplitPuzzle.totalRange(for: .hundred), 5...100, "Split range level 5")
    }

    // MARK: Generators

    /// Every generated puzzle must stay within its selected level. Seeded, so a failure is reproducible.
    static func checkRandomizedGeneration(_ c: LogicChecker, rounds: Int, seed: UInt64) {
        for level in LearningLevel.allCases {
            var generator = SeededGenerator(seed: seed &+ UInt64(level.rawValue))
            var seenMaximum = (build: false, pair: false, split: false)
            for _ in 0..<rounds {
                let build = BuildPuzzle.make(level: level, using: &generator)
                let pair = PairPuzzle.make(level: level, using: &generator)
                let split = SplitPuzzle.make(level: level, using: &generator)
                checkBuild(c, build, level: level)
                checkPair(c, pair, level: level)
                checkSplit(c, split, level: level)
                if build.target == level.maximum { seenMaximum.build = true }
                if pair.target == level.maximum { seenMaximum.pair = true }
                if split.total == level.maximum { seenMaximum.split = true }
            }
            if rounds >= 1_000 {
                c.check(seenMaximum.build && seenMaximum.pair && seenMaximum.split,
                        "Random generation at \(level) should reach the maximum \(level.maximum) within \(rounds) rounds")
            }
        }
        // A short unseeded run keeps the system random source covered too.
        for level in LearningLevel.allCases {
            for _ in 0..<50 {
                checkBuild(c, BuildPuzzle.make(level: level), level: level)
                checkPair(c, PairPuzzle.make(level: level), level: level)
                checkSplit(c, SplitPuzzle.make(level: level), level: level)
            }
        }
    }

    /// Every target in every range, including exactly 40, without relying on a lucky sample.
    static func checkExhaustiveTargets(_ c: LogicChecker) {
        var generator = SeededGenerator(seed: 4040)
        for level in LearningLevel.allCases {
            for target in BuildPuzzle.targetRange(for: level) {
                for _ in 0..<5 {
                    checkBuild(c, BuildPuzzle.make(level: level, target: target, using: &generator), level: level)
                }
            }
            for total in PairPuzzle.targetRange(for: level) {
                for _ in 0..<5 {
                    checkPair(c, PairPuzzle.make(level: level, target: total, using: &generator), level: level)
                    checkSplit(c, SplitPuzzle.make(level: level, total: total, using: &generator), level: level)
                }
            }
            // The random path can only reach the maximum if the ranges end there.
            let top = level.maximum
            c.equal(BuildPuzzle.targetRange(for: level).upperBound, top, "Build range reaches \(top)")
            c.equal(PairPuzzle.targetRange(for: level).upperBound, top, "Pair range reaches \(top)")
            c.equal(SplitPuzzle.totalRange(for: level).upperBound, top, "Split range reaches \(top)")
            // And a fixed seeded sample must actually produce it, independent of the CLI round count.
            var sampler = SeededGenerator(seed: 90 &+ UInt64(level.rawValue))
            var seen = (build: false, pair: false, split: false)
            for _ in 0..<2_000 {
                if BuildPuzzle.make(level: level, using: &sampler).target == top { seen.build = true }
                if PairPuzzle.make(level: level, using: &sampler).target == top { seen.pair = true }
                if SplitPuzzle.make(level: level, using: &sampler).total == top { seen.split = true }
            }
            c.check(seen.build, "Random build generation reaches \(top) in a seeded sample")
            c.check(seen.pair, "Random pair generation reaches \(top) in a seeded sample")
            c.check(seen.split, "Random split generation reaches \(top) in a seeded sample")
        }
        let forty = BuildPuzzle.make(level: .advanced, target: 40)
        c.check(forty.pieces.allSatisfy { $0.value <= 39 }, "Pieces for 40 stay at most 39")
        let pairForty = PairPuzzle.make(level: .advanced, target: 40)
        c.check(pairForty.given <= 39 && pairForty.answer <= 39, "Operands for 40 stay at most 39")
        let hundred = BuildPuzzle.make(level: .hundred, target: 100)
        c.check(hundred.pieces.allSatisfy { $0.value <= 99 }, "Pieces for 100 stay at most 99")
        let pairHundred = PairPuzzle.make(level: .hundred, target: 100)
        c.check(pairHundred.given <= 99 && pairHundred.answer <= 99, "Operands for 100 stay at most 99")
        c.equal(SplitPuzzle.make(level: .hundred, total: 100).leftRange, 1...99, "Split range at 100")
    }

    static func checkDeterminism(_ c: LogicChecker) {
        func sample(seed: UInt64) -> [Int] {
            var generator = SeededGenerator(seed: seed)
            var values: [Int] = []
            for level in LearningLevel.allCases {
                let build = BuildPuzzle.make(level: level, using: &generator)
                values.append(build.target)
                values.append(contentsOf: build.pieces.map(\.value))
                let pair = PairPuzzle.make(level: level, using: &generator)
                values.append(contentsOf: [pair.target, pair.given] + pair.choices)
                let split = SplitPuzzle.make(level: level, using: &generator)
                values.append(contentsOf: [split.total, split.wantedLeft])
            }
            return values
        }
        c.equal(sample(seed: 99), sample(seed: 99), "Same seed must reproduce the same puzzles")
        c.check(sample(seed: 99) != sample(seed: 100), "Different seeds should normally differ")
    }

    // MARK: Workshop rules

    static func checkWorkshopRules(_ c: LogicChecker) {
        for maximum in maximums {
            for first in 1..<maximum {
                for second in 1...(maximum - first) {
                    c.check(WorkshopRules.isValid(first: first, second: second, maximum: maximum),
                            "\(first)+\(second) must be valid at \(maximum)")
                    c.equal(WorkshopRules.canIncrease(first: first, second: second, maximum: maximum),
                            first + second < maximum, "canIncrease \(first)+\(second) at \(maximum)")
                }
            }
            c.check(WorkshopRules.isValid(first: maximum - 1, second: 1, maximum: maximum), "\(maximum - 1)+1 valid")
            c.check(!WorkshopRules.canIncrease(first: maximum - 1, second: 1, maximum: maximum), "+ disabled at \(maximum)")
            c.check(!WorkshopRules.isValid(first: maximum, second: 1, maximum: maximum), "\(maximum)+1 invalid")
            c.check(!WorkshopRules.isValid(first: 0, second: 1, maximum: maximum), "zero operand invalid")
            c.check(!WorkshopRules.isValid(first: 1, second: 0, maximum: maximum), "zero operand invalid")
            c.check(!WorkshopRules.canDecrease(1), "cannot go below 1")
            c.check(WorkshopRules.canDecrease(2), "2 can decrease")
        }
        c.check(WorkshopRules.isValid(first: 39, second: 1, maximum: 40), "39 + 1 = 40 allowed")
        c.check(WorkshopRules.isValid(first: 20, second: 20, maximum: 40), "20 + 20 = 40 allowed")
        c.check(!WorkshopRules.isValid(first: 39, second: 2, maximum: 40), "39 + 2 = 41 disallowed")
        c.check(WorkshopRules.isValid(first: 99, second: 1, maximum: 100), "99 + 1 = 100 allowed")
        c.check(!WorkshopRules.isValid(first: 99, second: 2, maximum: 100), "99 + 2 = 101 disallowed")
        c.equal(WorkshopSession(level: .hundred).dotColumns, 10, "Workshop frames use rows of ten at 100")
    }

    // MARK: Sessions

    static func checkBuildSession(_ c: LogicChecker) {
        // Forced puzzle for 40 with the spec's example pair.
        let pieces = [18, 22, 5, 5, 30].map(NumberPiece.init)
        var session = BuildSession(puzzle: BuildPuzzle(target: 40, solution: (18, 22), pieces: pieces))
        c.equal(session.currentTotal, 0, "Empty start")
        c.equal(session.availablePieces.count, 5, "All pieces available")
        c.equal(session.hint, "Prøv 18 og 22.", "Hint before any selection")

        c.equal(session.choose(pieces[0]), .progress, "Choosing 18")
        c.equal(session.feedback, "Du har 18. Du trenger 22 til.", "Progress feedback")
        c.equal(session.choose(pieces[0]), .ignored, "Choosing the same piece twice")
        c.equal(session.choose(pieces[4]), .rejected, "30 would overshoot")
        c.equal(session.currentTotal, 18, "Rejected piece must not change the total")
        c.equal(session.selected.count, 1, "Rejected piece must not be selected")
        c.equal(session.feedback, GameCopy.buildTooMany, "Overshoot feedback")
        c.equal(session.availablePieces.count, 4, "One piece used")
        c.equal(session.hint, "Du trenger 22 til. Prøv brikken 22.", "Hint completes the selection")

        c.equal(session.choose(pieces[1]), .solved, "18 + 22 solves 40")
        c.check(session.isSolved, "Solved flag")
        c.equal(session.feedback, "18 pluss 22 er 40. Bra jobbet!", "Solved feedback reflects the actual pieces")
        c.equal(session.hint, "18 pluss 22 er 40. Bra jobbet!", "Hint after completion restates the solution")
        c.check(!session.hint.contains("Ingen brikke passer"), "Hint must not call a solved puzzle stuck")
        c.equal(session.choose(pieces[2]), .ignored, "Locked after completion")
        c.check(!session.remove(pieces[0]), "Cannot remove after completion")
        session.clearSelection()
        c.equal(session.selected.count, 2, "Clear is ignored after completion")
        c.check(session.canStillComplete, "Solved session counts as completable")

        // Any valid composition is accepted, not only the generated pair.
        let alternative = [10, 30, 15, 15, 10].map(NumberPiece.init)
        var free = BuildSession(puzzle: BuildPuzzle(target: 40, solution: (10, 30), pieces: alternative))
        c.equal(free.choose(alternative[2]), .progress, "15")
        c.equal(free.choose(alternative[3]), .progress, "15 + 15")
        c.equal(free.choose(alternative[4]), .solved, "15 + 15 + 10 = 40")
        c.equal(free.feedback, "15 pluss 15 pluss 10 er 40. Bra jobbet!", "Three-piece feedback")

        // Piece identity: removing one 5 must not remove the other 5.
        let twins = [5, 5, 3, 2, 1].map(NumberPiece.init)
        var twinSession = BuildSession(puzzle: BuildPuzzle(target: 10, solution: (5, 5), pieces: twins))
        c.equal(twinSession.choose(twins[0]), .progress, "First 5")
        c.check(!twinSession.remove(twins[1]), "Removing the unselected twin does nothing")
        c.equal(twinSession.currentTotal, 5, "Total unchanged after no-op removal")
        c.check(twinSession.remove(twins[0]), "Removing the selected twin")
        c.equal(twinSession.currentTotal, 0, "Total back to zero")
        c.equal(twinSession.feedback, nil, "Feedback cleared when nothing is selected")
        c.equal(twinSession.choose(twins[0]), .progress, "5 again")
        c.equal(twinSession.choose(twins[1]), .solved, "5 + 5 = 10 using both twins")

        // Stuck detection and honest hints.
        let stuckPieces = [9, 8, 7, 1, 6].map(NumberPiece.init)
        var stuck = BuildSession(puzzle: BuildPuzzle(target: 10, solution: (9, 1), pieces: stuckPieces))
        c.equal(stuck.choose(stuckPieces[1]), .progress, "8")
        c.check(!stuck.canStillComplete, "No remaining piece makes 2")
        c.check(stuck.feedback?.contains("Ingen brikke passer nå") == true, "Stuck feedback explains the problem")
        c.equal(stuck.choose(stuckPieces[0]), .rejected, "9 overshoots while stuck")
        c.equal(stuck.feedback, GameCopy.buildTooMany(stuck: true), "Overshoot while stuck keeps the take-a-piece-back guidance")
        c.check(stuck.feedback?.contains("Ta bort en brikke") == true, "Stuck overshoot feedback is followable")
        c.equal(stuck.currentTotal, 8, "Rejected piece changes nothing")
        c.equal(stuck.hint, GameCopy.buildHintStuck(9, 1), "Stuck hint suggests removing a piece")
        stuck.showHint()
        c.equal(stuck.feedback, stuck.hint, "showHint publishes the hint")
        c.check(stuck.remove(stuckPieces[1]), "Remove the 8")
        c.equal(stuck.hint, "Prøv 9 og 1.", "Hint returns to the pair")
        stuck.clearSelection()
        c.equal(stuck.selected.count, 0, "Clear selection")

        // Multi-piece completion hint, fewest pieces first.
        let hintPieces = [3, 7, 4, 2, 1].map(NumberPiece.init)
        var hinted = BuildSession(puzzle: BuildPuzzle(target: 10, solution: (3, 7), pieces: hintPieces))
        hinted.choose(hintPieces[0])
        c.equal(hinted.hint, "Du trenger 7 til. Prøv brikken 7.", "Single-piece completion")
        hinted.choose(hintPieces[2])
        c.equal(hinted.hint, "Prøv brikkene 2 og 1.", "Two-piece completion")

        // Random play: the generated pair always solves, exactly once, at every level.
        var generator = SeededGenerator(seed: 77)
        for level in LearningLevel.allCases {
            for _ in 0..<2_000 {
                let puzzle = BuildPuzzle.make(level: level, using: &generator)
                var play = BuildSession(puzzle: puzzle)
                // Report (never trap) if the generator ever stops offering its own pair.
                guard let first = puzzle.pieces.first(where: { $0.value == puzzle.solution.0 }),
                      let second = puzzle.pieces.first(where: { $0.value == puzzle.solution.1 && $0.id != first.id })
                else {
                    c.check(false, "Generated pair \(puzzle.solution) missing from pieces for target \(puzzle.target)")
                    continue
                }
                let outcomes = [play.choose(first), play.choose(second)]
                c.equal(outcomes, [.progress, .solved], "Generated pair solves \(puzzle.target)")
                c.equal(play.currentTotal, puzzle.target, "Solved total equals target")
                c.equal(play.choose(puzzle.pieces[0]), .ignored, "No further changes once solved")

                // Greedy play never overshoots and never gets a total above the target.
                var greedy = BuildSession(puzzle: puzzle)
                var solvedCount = 0
                for piece in puzzle.pieces {
                    let before = greedy.currentTotal
                    let outcome = greedy.choose(piece)
                    if outcome == .solved { solvedCount += 1 }
                    if outcome == .rejected {
                        c.equal(greedy.currentTotal, before, "Rejected pieces leave the total alone")
                    }
                    c.check(greedy.currentTotal <= puzzle.target, "Total never exceeds target")
                }
                c.check(solvedCount <= 1, "Solved at most once")
                c.equal(greedy.isSolved, solvedCount == 1, "Solved flag matches outcome")
            }
        }
    }

    static func checkPairSession(_ c: LogicChecker) {
        let puzzle = PairPuzzle(target: 40, given: 18, answer: 22, choices: [22, 7, 18, 39])
        var session = PairSession(puzzle: puzzle)
        c.equal(session.answer(7), .incorrect, "7 is wrong")
        c.equal(session.feedback,
                "Prøv igjen. 18 pluss 7 er 25. Det er for lite. Tell hvor mange som mangler til 40.",
                "Wrong answer feedback shows the real sum and direction")
        c.check(!session.isSolved, "Still active after a wrong answer")
        c.equal(session.answer(39), .incorrect, "39 is wrong")
        c.check(session.feedback?.contains("18 pluss 39 er 57. Det er for mye.") == true, "Too-much feedback")
        c.equal(session.wrongAttempts, 2, "Two wrong attempts")
        c.equal(session.triedChoices, [7, 39], "Tried choices remembered")
        c.equal(session.answer(100), .ignored, "Values that are not choices are ignored")
        c.equal(session.answer(22), .solved, "22 completes 18 + 22 = 40")
        c.equal(session.feedback, "Riktig! 18 pluss 22 er 40.", "Solved feedback")
        c.equal(session.answer(7), .ignored, "Locked after solving")
        c.equal(session.answer(22), .ignored, "Solving twice is impossible")

        var generator = SeededGenerator(seed: 1234)
        for level in LearningLevel.allCases {
            for _ in 0..<2_000 {
                let random = PairPuzzle.make(level: level, using: &generator)
                var play = PairSession(puzzle: random)
                for wrong in random.choices where wrong != random.answer {
                    c.equal(play.answer(wrong), .incorrect, "Wrong choice stays active")
                    c.check(!play.isSolved, "Not solved by a wrong choice")
                }
                c.equal(play.wrongAttempts, 3, "Three distractors tried")
                c.equal(play.answer(random.answer), .solved, "Correct choice solves")
                c.equal(play.answer(random.answer), .ignored, "Solved only once")
            }
        }
    }

    static func checkSplitSession(_ c: LogicChecker) {
        var session = SplitSession(puzzle: SplitPuzzle(total: 40, wantedLeft: 17))
        c.equal(session.left, 20, "Starts in the middle")
        c.equal(session.right, 20, "Right follows left")
        session.setLeft(0)
        c.equal(session.left, 1, "Left is clamped to at least 1")
        c.equal(session.right, 39, "Right stays positive")
        session.decrease()
        c.equal(session.left, 1, "Cannot go below 1")
        c.check(!session.canDecrease, "Decrease disabled at 1")
        session.setLeft(45)
        c.equal(session.left, 39, "Left is clamped to total - 1")
        session.increase()
        c.equal(session.left, 39, "Cannot exceed total - 1")
        c.check(!session.canIncrease, "Increase disabled at 39")
        session.setLeft(20)
        c.equal(session.check(), .incorrect, "20 is not 17")
        c.equal(session.feedback, "Du har 20 til venstre. Du trenger færre prikker til venstre.", "Points down")
        session.setLeft(10)
        c.equal(session.check(), .incorrect, "10 is not 17")
        c.equal(session.feedback, "Du har 10 til venstre. Du trenger flere prikker til venstre.", "Points up")
        session.setLeft(17)
        c.equal(session.check(), .solved, "17 + 23 = 40")
        c.equal(session.feedback, "Kjempebra! 40 er 17 og 23 sammen.", "Solved feedback")
        session.setLeft(5)
        c.equal(session.left, 17, "Locked after solving")
        session.increase()
        c.equal(session.left, 17, "Buttons locked after solving")
        c.equal(session.check(), .ignored, "Cannot solve twice")

        c.equal(SplitPuzzle(total: 5, wantedLeft: 2).startingLeft, 3, "Avoids starting on the answer")
        c.equal(SplitPuzzle(total: 5, wantedLeft: 3).startingLeft, 2, "Avoids starting on the answer")
        c.equal(SplitPuzzle(total: 40, wantedLeft: 20).startingLeft, 21, "Avoids starting on the answer at 40")

        var generator = SeededGenerator(seed: 555)
        for level in LearningLevel.allCases {
            for _ in 0..<2_000 {
                let puzzle = SplitPuzzle.make(level: level, using: &generator)
                var play = SplitSession(puzzle: puzzle)
                c.check(play.left != play.wantedLeft, "Never starts solved")
                for value in play.leftRange {
                    play.setLeft(value)
                    c.equal(play.left + play.right, puzzle.total, "Groups always add up to \(puzzle.total)")
                    c.check(play.left >= 1 && play.right >= 1, "Groups never empty")
                }
                play.setLeft(puzzle.wantedLeft)
                c.equal(play.check(), .solved, "Correct split solves")
                c.equal(play.check(), .ignored, "Solved once")
            }
        }
    }

    static func checkWorkshopSession(_ c: LogicChecker) {
        var session = WorkshopSession(maximum: 40)
        c.equal(session.first, 3, "Default first")
        c.equal(session.second, 4, "Default second")
        for _ in 0..<33 { session.increaseFirst() }
        c.equal(session.total, 40, "36 + 4 = 40")
        c.check(!session.canIncrease, "+ disabled at 40")
        session.increaseSecond()
        c.equal(session.total, 40, "Cannot reach 41")
        for _ in 0..<3 { session.decreaseSecond() }
        c.equal(session.second, 1, "Second down to 1")
        session.decreaseSecond()
        c.equal(session.second, 1, "Never below 1")
        c.check(!session.canDecreaseSecond, "- disabled at 1")
        for _ in 0..<3 { session.increaseFirst() }
        c.equal(session.equation, "39 + 1 = 40", "39 + 1 = 40 is reachable")
        c.equal(session.spokenEquation, "39 pluss 1 er 40.", "Spoken equation")
        c.check(!session.canIncrease, "39 + 2 = 41 is impossible")
        session.increaseFirst()
        c.equal(session.first, 39, "First stays at 39")

        var even = WorkshopSession(level: .advanced)
        for _ in 0..<17 { even.increaseFirst() }
        for _ in 0..<16 { even.increaseSecond() }
        c.equal(even.equation, "20 + 20 = 40", "20 + 20 = 40 is reachable")
        c.check(!even.canIncrease, "+ disabled at 20 + 20")

        even.updateMaximum(10)
        c.check(even.isValid, "Still valid after lowering the level")
        c.equal(even.total, 10, "Shrinks to the new maximum")
        c.check(even.first >= 1 && even.second >= 1, "Operands stay positive after clamping")
        session.updateMaximum(10)
        c.equal(session.equation, "9 + 1 = 10", "39 + 1 clamps to 9 + 1")

        for maximum in maximums {
            var play = WorkshopSession(maximum: maximum)
            c.check(play.isValid, "Default values valid at \(maximum)")
            var steps = 0
            while play.canIncrease, steps < 100 {
                play.increaseFirst()
                steps += 1
            }
            c.equal(play.total, maximum, "Increments reach exactly \(maximum)")
            c.check(!play.canIncrease, "No increment past \(maximum)")
            c.check(play.total <= maximum, "Never above \(maximum)")
            while play.canDecreaseFirst { play.decreaseFirst() }
            c.equal(play.first, 1, "First never below 1")
        }
    }

    static func checkCopy(_ c: LogicChecker) {
        c.equal(GameCopy.dots(1), "1 prikk", "Singular dot")
        c.equal(GameCopy.dots(40), "40 prikker", "Plural dots")
        c.equal(GameCopy.tasksSolved(1), "1 oppgave løst", "Singular task")
        c.equal(GameCopy.tasksSolved(12), "12 oppgaver løst", "Plural tasks")
        c.equal(GameCopy.list([3]), "3", "List of one")
        c.equal(GameCopy.list([3, 4]), "3 og 4", "List of two")
        c.equal(GameCopy.list([3, 4, 5]), "3, 4 og 5", "List of three")
        c.equal(GameCopy.plusChain([18, 22]), "18 pluss 22", "Plus chain")
        c.equal(GameCopy.splitWanted(1), "Lag 1 prikk til venstre.", "Singular split instruction")
        c.equal(GameCopy.splitTotal(40), "Du har 40 prikker.", "Split total")
        c.equal(GameCopy.workshopInstruction(maximum: 40),
                "Trykk på pluss og minus for å endre tallene. Du kan velge tall fra 1 til 39 og lage summer opp til 40.",
                "Workshop instruction")
        c.equal(GameCopy.buildTooMany(stuck: false), GameCopy.buildTooMany, "Plain overshoot copy")
        c.equal(GameCopy.buildPrompt(target: 40), "Kan du lage 40?", "Build prompt")
        c.equal(GameCopy.pairPrompt(given: 18, target: 40), "18 pluss hvilket tall er 40?", "Pair prompt")
        c.equal(GameCopy.splitPrompt(total: 40, wantedLeft: 17), "Du har 40 prikker. Lag 17 prikker til venstre.", "Split prompt")
        c.equal(GameCopy.splitPrompt(total: 5, wantedLeft: 1), "Du har 5 prikker. Lag 1 prikk til venstre.", "Split prompt singular")
        c.equal(GameCopy.workshopPrompt, "Trykk på pluss og minus for å endre tallene.", "Workshop prompt")
        c.equal(GameCopy.homeMenuIntro, "Velg en lek.", "Home menu intro")
        c.equal(GameCopy.levelChooserIntro, "Hvor store tall vil du leke med?", "Chooser intro")
        c.equal(LearningLevel.starterChoices.map(GameCopy.levelChoice), ["Til 20", "Til 40", "Til 100"], "Chooser choices")
        c.equal(BuildSession(level: .hundred).level, .hundred, "Build session remembers its level")
        c.equal(PairSession(level: .hundred).level.dotColumns, 10, "Pair session level columns")
        c.equal(SplitSession(level: .start).level.dotColumns, 5, "Split session level columns")
        let spokenPair = PairSession(puzzle: PairPuzzle(target: 40, given: 18, answer: 22, choices: [22, 7, 18, 39]))
        c.equal(spokenPair.prompt, "18 pluss hvilket tall er 40?", "Pair session prompt")
        c.equal(spokenPair.spokenEquation, "18 pluss hvilket tall er 40", "Unsolved spoken equation")
        var spokenSolved = spokenPair
        spokenSolved.answer(22)
        c.equal(spokenSolved.spokenEquation, "18 pluss 22 er 40", "Solved spoken equation")
        let spokenSplit = SplitSession(puzzle: SplitPuzzle(total: 40, wantedLeft: 17))
        c.equal(spokenSplit.prompt, "Du har 40 prikker. Lag 17 prikker til venstre.", "Split session prompt")
        c.equal(spokenSplit.spokenState, "20 til venstre og 20 til høyre", "Split spoken state")
        let spokenBuild = BuildSession(puzzle: BuildPuzzle(target: 40, solution: (18, 22), pieces: [18, 22, 5, 5, 30].map(NumberPiece.init)))
        c.equal(spokenBuild.prompt, "Kan du lage 40?", "Build session prompt")
    }

    static func checkCompletionSearch(_ c: LogicChecker) {
        let pieces = [4, 6, 10, 2, 2].map(NumberPiece.init)
        c.equal(BuildPuzzle.completion(for: 10, from: pieces)?.map(\.value), [10], "Prefers a single piece")
        c.equal(BuildPuzzle.completion(for: 8, from: pieces)?.map(\.value), [6, 2], "Finds a pair")
        c.equal(BuildPuzzle.completion(for: 14, from: pieces)?.map(\.value), [4, 10], "Finds 4 + 10")
        c.equal(BuildPuzzle.completion(for: 24, from: pieces)?.map(\.value), [4, 6, 10, 2, 2], "Uses all pieces")
        c.equal(BuildPuzzle.completion(for: 25, from: pieces)?.map(\.value), nil, "Impossible amount")
        c.equal(BuildPuzzle.completion(for: 0, from: pieces)?.map(\.value), nil, "Zero needs nothing")
        c.equal(BuildPuzzle.completion(for: 3, from: [])?.map(\.value), nil, "No pieces")
    }

    // MARK: Tallstolper

    static let barBuildMaximums = [5, 10, 20]
    static let barSplitMaximums = [6, 10]

    static func checkBarPuzzle(_ c: LogicChecker, _ puzzle: BarPuzzle, maximum: Int) {
        c.check(puzzle.bars.allSatisfy { BarRules.isValidBar($0.value) }, "Every bar holds 1 to 10 units")
        c.equal(Set(puzzle.bars.map(\.id)).count, puzzle.bars.count, "Bar identities are distinct")
        switch puzzle.mode {
        case .build:
            let range = BarPuzzle.buildTargetRange(maximum: maximum)
            c.check(range.contains(puzzle.target), "Bar target \(puzzle.target) outside \(range) for maximum \(maximum)")
            c.check(puzzle.bars.allSatisfy { $0.value < puzzle.target }, "Shelf bars stay below the target \(puzzle.target)")
            c.check(puzzle.parts.count == 2 || puzzle.parts.count == 3, "Two or three parts")
            c.check(puzzle.parts.allSatisfy { BarRules.isValidBar($0) }, "Parts fit one bar each")
            c.equal(puzzle.parts.reduce(0, +), puzzle.target, "Parts add up to the target")
            c.equal(puzzle.bars.count, puzzle.parts.count + 2, "Two extra bars on the shelf")
            var remainingValues = puzzle.bars.map(\.value)
            var allPartsOffered = true
            for part in puzzle.parts {
                if let index = remainingValues.firstIndex(of: part) {
                    remainingValues.remove(at: index)
                } else {
                    allPartsOffered = false
                }
            }
            c.check(allPartsOffered, "The shelf offers every part of \(puzzle.parts)")
            c.check(BuildPuzzle.completion(for: puzzle.target, from: puzzle.bars) != nil, "Build task \(puzzle.target) is solvable by placing whole bars")
        case .split:
            let range = BarPuzzle.splitTotalRange(maximum: maximum)
            c.check(range.contains(puzzle.target), "Split total \(puzzle.target) outside \(range) for maximum \(maximum)")
            c.equal(puzzle.parts.count, 2, "Two wanted parts")
            c.check(puzzle.parts.allSatisfy { $0 >= 1 }, "Wanted parts are positive")
            c.equal(puzzle.parts.reduce(0, +), puzzle.target, "Wanted parts add up to the bar")
            c.equal(puzzle.bars.map(\.value), [puzzle.target], "One bar to cut")
        }
    }

    static func checkBarRules(_ c: LogicChecker) {
        c.equal(BarRules.maximumBarValue, 10, "Bars hold at most ten units")
        for value in 1...10 {
            c.check(BarRules.isValidBar(value), "\(value) is a bar")
            for other in 1...10 {
                c.equal(BarRules.canCombine(value, other), value + other <= 10, "Combine \(value)+\(other)")
            }
            for bottom in 0...11 {
                c.equal(BarRules.canSplit(value, bottom: bottom), bottom >= 1 && bottom < value, "Split \(value) at \(bottom)")
            }
        }
        for invalid in [Int.min, -1, 0, 11, 100, Int.max] {
            c.check(!BarRules.isValidBar(invalid), "\(invalid) is not a bar")
        }
        c.check(!BarRules.canCombine(0, 5), "Zero never combines")
        c.equal(BarRules.rods(in: 14), 1, "14 holds one tens rod")
        c.equal(BarRules.units(in: 14), 4, "14 leaves four units")
        c.equal(BarRules.rods(in: 20), 2, "20 holds two rods")
        c.equal(BarRules.units(in: 20), 0, "20 leaves no unit")
        c.equal(BarRules.rods(in: 0), 0, "Empty zone has no rod")
        c.equal(BarRules.rods(in: -3), 0, "Negative totals are treated as empty")
        c.equal(BarPuzzle.buildTargetRange(maximum: 5), 2...5, "Build range to 5")
        c.equal(BarPuzzle.buildTargetRange(maximum: 10), 2...10, "Build range to 10")
        c.equal(BarPuzzle.buildTargetRange(maximum: 20), 11...20, "Build range to 20 always needs a rod")
        c.equal(BarPuzzle.splitTotalRange(maximum: 6), 2...6, "Split range to 6")
        c.equal(BarPuzzle.splitTotalRange(maximum: 10), 2...10, "Split range to 10")
        c.equal(BarPuzzle.splitTotalRange(maximum: 20), 2...10, "A split bar never exceeds ten")
        let opacities = [5, 6, 10, 11, 19, 20, 40, 100].map(BarRules.numeralOpacity(forMaximum:))
        c.equal(opacities, [0, 0.55, 0.55, 0.8, 0.8, 1, 1, 1], "Numeral opacity table: hidden to 5, 0.55 to 10, 0.8 to 19, opaque from 20")
        c.equal(BarRules.numeralOpacity(forMaximum: 0), 0, "Degenerate range hides the numeral")
        c.check(zip(opacities, opacities.dropFirst()).allSatisfy { $0 <= $1 }, "Numeral opacity never decreases with the range")
        c.check(opacities.allSatisfy { (0...1).contains($0) }, "Opacities stay in 0…1")

        // The searches behind the build hints.
        c.equal(BarRules.fewestBars(adding: 10, from: [6, 4, 7, 2, 2]), [6, 4], "Fewest bars for 10")
        c.equal(BarRules.fewestBars(adding: 6, from: [4, 3, 3, 2]), [4, 2], "Ties go to the larger bars")
        c.equal(BarRules.fewestBars(adding: 4, from: [2, 1, 2, 1]), [2, 2], "Two twos before two twos and ones")
        c.equal(BarRules.fewestBars(adding: 19, from: [1, 10, 1, 9, 1]), [10, 9], "Two bars beat ones")
        c.equal(BarRules.fewestBars(adding: 3, from: [2, 2, 2]), nil, "No subset of twos makes 3")
        c.equal(BarRules.fewestBars(adding: 0, from: [1]), nil, "Nothing is needed for 0")
        c.equal(BarRules.fewestBars(adding: 5, from: []), nil, "An empty shelf completes nothing")
        c.equal(BarRules.fewestBars(adding: 20, from: Array(repeating: 1, count: 40)), Array(repeating: 1, count: 20), "Forty ones stay instant")
        func cut(_ amount: Int, _ values: [Int]) -> [Int]? {
            BarRules.cutToComplete(amount, from: values).map { [$0.value, $0.bottom] }
        }
        c.equal(cut(2, [9, 3]), [3, 2], "Cut the smaller bar that is tall enough")
        c.equal(cut(5, [3, 3, 3]), [3, 2], "Cut a 3 so that 3 + 2 completes 5")
        c.equal(cut(3, [2, 2, 2]), [2, 1], "Cut a 2 so that 2 + 1 completes 3")
        c.equal(cut(1, [6, 3, 2]), [2, 1], "A 1 comes from the smallest bar")
        c.equal(cut(4, [1, 1]), nil, "Ones cannot be cut")
        c.equal(cut(0, [5]), nil, "Nothing to cut for 0")
        c.equal(cut(12, [9, 4, 2, 2]), [4, 3], "Fewest bars beat the smallest bar: 4 into 3 and 1, then 9 + 3")
        c.equal(cut(10, [7, 6, 5]), [5, 4], "Ties keep the larger lower part")
    }

    static func checkRandomizedBars(_ c: LogicChecker, rounds: Int, seed: UInt64) {
        for maximum in barBuildMaximums {
            var generator = SeededGenerator(seed: seed &+ UInt64(maximum))
            var seenTop = false
            for _ in 0..<rounds {
                let puzzle = BarPuzzle.makeBuild(maximum: maximum, using: &generator)
                checkBarPuzzle(c, puzzle, maximum: maximum)
                if puzzle.target == maximum { seenTop = true }
            }
            if rounds >= 1_000 {
                c.check(seenTop, "Random bar building at \(maximum) reaches \(maximum) within \(rounds) rounds")
            }
        }
        for maximum in barSplitMaximums {
            var generator = SeededGenerator(seed: seed &+ 1_000 &+ UInt64(maximum))
            for _ in 0..<rounds {
                checkBarPuzzle(c, BarPuzzle.makeSplit(maximum: maximum, using: &generator), maximum: maximum)
            }
        }
        for maximum in barBuildMaximums {
            for target in BarPuzzle.buildTargetRange(maximum: maximum) {
                var generator = SeededGenerator(seed: 777 &+ UInt64(target))
                for _ in 0..<5 {
                    checkBarPuzzle(c, BarPuzzle.makeBuild(maximum: maximum, target: target, using: &generator), maximum: maximum)
                }
            }
        }
        for maximum in barSplitMaximums {
            for total in BarPuzzle.splitTotalRange(maximum: maximum) {
                var generator = SeededGenerator(seed: 888 &+ UInt64(total))
                checkBarPuzzle(c, BarPuzzle.makeSplit(maximum: maximum, total: total, using: &generator), maximum: maximum)
            }
        }
        for _ in 0..<20 {
            checkBarPuzzle(c, BarPuzzle.makeBuild(maximum: 10), maximum: 10)
            checkBarPuzzle(c, BarPuzzle.makeSplit(maximum: 10), maximum: 10)
        }
        func sample(seed: UInt64) -> [Int] {
            var generator = SeededGenerator(seed: seed)
            let build = BarPuzzle.makeBuild(maximum: 20, using: &generator)
            let split = BarPuzzle.makeSplit(maximum: 10, using: &generator)
            return [build.target] + build.bars.map(\.value) + [split.target] + split.parts
        }
        c.equal(sample(seed: 5), sample(seed: 5), "Seeded bar puzzles are reproducible")
    }

    static func checkBarSession(_ c: LogicChecker) {
        // Build 10 from a shelf of 6, 4, 7, 2, 2.
        let bars = [6, 4, 7, 2, 2].map(NumberPiece.init)
        var session = BarSession(puzzle: BarPuzzle(mode: .build, target: 10, parts: [6, 4], bars: bars))
        c.check(!session.hasStarted, "Nothing has happened yet")
        c.equal(session.prompt, "Bygg 10 med stolpene.", "Build prompt")
        c.equal(session.hint, "Prøv 6 og 4.", "Hint names the partition before anything moved")
        c.equal(session.combine(bars[3].id, onto: bars[4].id), .progress, "2 onto 2 combines")
        c.equal(session.feedback, "2 og 2 ble 4.", "Combine feedback")
        c.equal(session.shelf.map(\.value), [6, 4, 7, 4], "Combined bar takes the drop target's place")
        c.check(session.lastCombined == session.shelf[3].id, "Last combined bar is reported")
        c.check(session.hasStarted, "A combine counts as a start")
        c.equal(session.combine(bars[2].id, onto: bars[0].id), .rejected, "7 onto 6 would pass ten")
        c.equal(session.feedback, GameCopy.barOverTen, "Over-ten feedback")
        c.equal(session.shelf.map(\.value), [6, 4, 7, 4], "Rejected combine changes nothing")
        c.equal(session.place(bars[0].id), .progress, "Place 6")
        c.equal(session.feedback, "Du har 6. Du trenger 4 til.", "Progress feedback")
        c.equal(session.remaining, 4, "Remaining after 6")
        c.equal(session.place(bars[2].id), .rejected, "7 would pass the target")
        c.equal(session.feedback, GameCopy.barTooTall, "Too tall feedback")
        c.equal(session.placedTotal, 6, "Rejected bar is not placed")
        c.equal(session.shelf.count, 3, "Rejected bar stays on the shelf")
        c.equal(session.combine(bars[2].id, onto: bars[1].id), .rejected, "7 onto 4 would pass ten")
        c.equal(session.feedback, GameCopy.barOverTen, "Above ten is refused first")
        let fours = session.shelf.filter { $0.value == 4 }
        c.equal(session.combine(fours[0].id, onto: fours[1].id), .rejected, "4 onto 4 fits one bar but passes the remaining 4")
        c.equal(session.feedback, GameCopy.barTooTall, "Too-tall combine feedback")
        c.equal(session.shelf.map(\.value), [4, 7, 4], "Refused combines change nothing")
        c.equal(session.hint, "Du trenger 4 til. Prøv stolpen 4.", "Hint completes the zone")
        c.equal(session.takeBackLast(), .progress, "Take the 6 back")
        c.equal(session.placedTotal, 0, "Zone empty again")
        c.equal(session.feedback, nil, "No feedback with an empty zone")
        c.equal(session.shelf.map(\.value), [4, 7, 4, 6], "Taken-back bar returns to the end of the shelf")
        c.equal(session.takeBackLast(), .ignored, "Nothing left to take back")
        c.equal(session.split(bars[2].id, bottom: 3), .progress, "Cut 7 into 3 and 4")
        c.equal(session.feedback, "7 ble 3 og 4.", "Split feedback")
        c.equal(session.shelf.map(\.value), [4, 3, 4, 4, 6], "Cut parts stay where the bar was")
        c.equal(session.lastSplit.count, 2, "Both new bars are reported")
        c.check(session.lastSplit == [session.shelf[1].id, session.shelf[2].id], "Reported bars are the two parts")
        c.equal(session.split(session.shelf[1].id, bottom: 3), .rejected, "A cut must leave two parts")
        c.equal(session.split(session.shelf[1].id, bottom: 0), .rejected, "A cut needs a positive bottom")
        c.equal(session.split(UUID(), bottom: 1), .ignored, "Unknown bars are ignored")
        c.equal(session.shelf.count, 5, "Refused cuts change nothing")
        c.equal(session.place(session.shelf[4].id), .progress, "Place 6 again")
        let four = session.shelf[0]
        c.equal(session.place(four.id), .solved, "6 + 4 solves 10")
        c.check(session.isSolved, "Solved flag")
        c.equal(session.feedback, "6 pluss 4 er 10. Bra bygget!", "Solved feedback lists the placed bars")
        c.equal(session.rods, 1, "Ten is one rod")
        c.equal(session.units, 0, "Ten leaves no unit")
        c.equal(session.hint, "6 pluss 4 er 10. Bra bygget!", "Hint after completion restates the result")
        c.equal(session.place(session.shelf[0].id), .ignored, "Locked after completion")
        c.equal(session.takeBackLast(), .ignored, "Locked take-back")
        c.equal(session.combine(session.shelf[0].id, onto: session.shelf[1].id), .ignored, "Locked combine")
        c.equal(session.split(session.shelf[0].id, bottom: 1), .ignored, "Locked split")
        c.equal(session.shelf.count, 3, "Shelf unchanged after completion")

        // Hint suggests a cut when only a taller bar is left.
        let tallBars = [9, 8, 3].map(NumberPiece.init)
        var tall = BarSession(puzzle: BarPuzzle(mode: .build, target: 10, parts: [8, 2], bars: tallBars))
        c.equal(tall.place(tallBars[1].id), .progress, "Place 8")
        c.equal(tall.hint, "Del stolpen 3 i 2 og 1.", "Hint proposes the cut of the smaller bar that is tall enough")
        tall.showHint()
        c.equal(tall.feedback, tall.hint, "showHint publishes the hint")
        c.equal(tall.split(tallBars[2].id, bottom: 2), .progress, "Cut as hinted")
        c.equal(tall.hint, "Du trenger 2 til. Prøv stolpen 2.", "After the cut the hint names the part")
        c.equal(tall.place(tall.shelf.first { $0.value == 2 }!.id), .solved, "The 2 completes 10")

        // Tens rods: a target above ten.
        let teenBars = [8, 6, 5, 3, 2].map(NumberPiece.init)
        var teen = BarSession(puzzle: BarPuzzle(mode: .build, target: 14, parts: [8, 6], bars: teenBars))
        c.equal(teen.place(teenBars[0].id), .progress, "Place 8 of 14")
        c.equal(teen.place(teenBars[2].id), .progress, "Place 5 of 14")
        c.equal(teen.rods, 1, "13 shows one rod")
        c.equal(teen.units, 3, "13 shows three units")
        c.equal(teen.place(teenBars[2].id), .ignored, "A placed bar cannot be placed twice")
        c.equal(teen.place(teenBars[1].id), .rejected, "6 would make 19")
        c.equal(teen.hint, "Del stolpen 2 i 1 og 1.", "Hint proposes a cut when no bar fits")
        c.equal(teen.split(teenBars[4].id, bottom: 1), .progress, "Cut 2 into 1 and 1")
        c.equal(teen.place(teen.shelf.first { $0.value == 1 }!.id), .solved, "14 built")
        c.equal(teen.rods, 1, "14 is one rod")
        c.equal(teen.units, 4, "14 leaves four units")

        // Hints never name bars that have left the shelf.
        let staleBars = [3, 3, 2, 3, 1].map(NumberPiece.init)
        var stale = BarSession(puzzle: BarPuzzle(mode: .build, target: 8, parts: [3, 3, 2], bars: staleBars))
        c.equal(stale.place(staleBars[2].id), .progress, "Place 2 of 8")
        c.equal(stale.place(staleBars[4].id), .progress, "Place 1 of 8")
        c.equal(stale.shelf.map(\.value), [3, 3, 3], "Only threes are left for the missing 5")
        c.equal(stale.hint, "Del stolpen 3 i 2 og 1.", "No 2 is left, so the hint cuts a 3")
        c.equal(stale.split(staleBars[0].id, bottom: 2), .progress, "Cut as hinted")
        c.equal(stale.hint, "Prøv stolpene 3 og 2.", "Then 3 and 2 complete the zone")
        let leftovers = [3, 3, 4, 1, 1].map(NumberPiece.init)
        var leftover = BarSession(puzzle: BarPuzzle(mode: .build, target: 10, parts: [3, 3, 4], bars: leftovers))
        c.equal(leftover.place(leftovers[2].id), .progress, "Place 4 of 10")
        c.equal(leftover.place(leftovers[3].id), .progress, "Place 1 of 10")
        c.equal(leftover.hint, "Del stolpen 3 i 2 og 1.", "3 + 3 would pass the missing 5: cut a 3")
        c.check(!leftover.hint.contains("4"), "The placed 4 is never named again")
        let mixed = [1, 4, 1, 2].map(NumberPiece.init)
        var remade = BarSession(puzzle: BarPuzzle(mode: .build, target: 5, parts: [1, 4], bars: mixed))
        c.equal(remade.place(mixed[3].id), .progress, "Place 2 of 5")
        c.equal(remade.combine(mixed[0].id, onto: mixed[2].id), .progress, "1 onto 1 fits the missing 3")
        c.equal(remade.split(mixed[1].id, bottom: 2), .progress, "Cut 4 into 2 and 2")
        c.equal(remade.shelf.map(\.value), [2, 2, 2], "Three twos for the missing 3")
        c.equal(remade.hint, "Del stolpen 2 i 1 og 1.", "The hint cuts a 2, it never names the 1 and 4 that are gone")

        // Cutting every bar into ones never breaks the hint, however long the shelf gets.
        let tallShelf = [8, 6, 5, 3, 2].map(NumberPiece.init)
        var ones = BarSession(puzzle: BarPuzzle(mode: .build, target: 14, parts: [8, 6], bars: tallShelf))
        while let bar = ones.shelf.first(where: { $0.value > 1 }) {
            c.equal(ones.split(bar.id, bottom: 1), .progress, "Cut \(bar.value) to a one")
        }
        c.equal(ones.shelf.count, 24, "Twenty-four ones on the shelf")
        c.equal(ones.buildHintStep, .place(Array(repeating: 1, count: 14)), "Hint names fourteen ones")
        c.equal(ones.hint, "Prøv 14 enere.", "Many ones are counted, not listed")
        for _ in 0..<13 {
            c.equal(ones.place(ones.shelf[0].id), .progress, "A one is a step")
        }
        c.equal(ones.place(ones.shelf[0].id), .solved, "Fourteen ones build 14")
        c.equal(GameCopy.barHintPlace([6, 1, 1, 1, 1]), "Prøv stolpen 6 og 4 enere.", "One bar and ones")
        c.equal(GameCopy.barHintPlace([6, 3, 1, 1]), "Prøv stolpene 6 og 3, og så 2 enere.", "Bars and ones in two clauses")
        c.equal(GameCopy.barHintPlace([2, 2, 1, 1]), "Prøv stolpene 2 og 2, og så 2 enere.", "The count of ones is never heard as a bar")
        c.equal(GameCopy.barHintPlace([3, 1]), "Prøv stolpene 3 og 1.", "A single one is listed")

        // Split 8 into 3 and 5.
        let eight = NumberPiece(8)
        var cut = BarSession(puzzle: BarPuzzle(mode: .split, target: 8, parts: [3, 5], bars: [eight]))
        c.equal(cut.prompt, "Del stolpen 8 i 3 og 5.", "Split prompt")
        c.equal(cut.hint, "Del stolpen 8 i 3 og 5. " + GameCopy.barHintSplitGesture, "Split hint explains the gesture")
        c.equal(cut.place(eight.id), .ignored, "Nothing to place in a split task")
        c.equal(cut.split(eight.id, bottom: 2), .incorrect, "2 and 6 is not the wanted cut")
        c.equal(cut.feedback, "Du har 2 og 6. Oppgaven er 3 og 5. Dra stolpene sammen og del på nytt.", "Wrong cut feedback")
        c.check(!cut.isSolved, "Still active after a wrong cut")
        let six = cut.shelf[1]
        c.equal(cut.split(six.id, bottom: 3), .progress, "Cutting again is a step")
        c.equal(cut.shelf.map(\.value), [2, 3, 3], "Three bars now")
        c.equal(cut.combine(cut.shelf[0].id, onto: cut.shelf[1].id), .solved, "2 onto 3 makes 5 and 3: solved")
        c.equal(cut.feedback, "8 er 5 og 3. Kjempebra!", "Solved split feedback names the actual parts")
        c.equal(cut.split(cut.shelf[0].id, bottom: 1), .ignored, "Locked after solving")
        var direct = BarSession(puzzle: BarPuzzle(mode: .split, target: 8, parts: [3, 5], bars: [NumberPiece(8)]))
        c.equal(direct.split(direct.shelf[0].id, bottom: 5), .solved, "5 and 3 also solves 3 and 5")
        c.equal(direct.hint, "8 er 3 og 5. Kjempebra!", "Hint after solving")

        // Random play at every node range.
        var generator = SeededGenerator(seed: 4321)
        for maximum in barBuildMaximums {
            for _ in 0..<500 {
                let puzzle = BarPuzzle.makeBuild(maximum: maximum, using: &generator)
                var play = BarSession(puzzle: puzzle)
                var used: Set<UUID> = []
                var outcomes: [AnswerOutcome] = []
                for part in puzzle.parts {
                    guard let piece = play.shelf.first(where: { $0.value == part && !used.contains($0.id) }) else {
                        c.check(false, "Part \(part) missing on the shelf for \(puzzle.target)")
                        continue
                    }
                    used.insert(piece.id)
                    outcomes.append(play.place(piece.id))
                }
                c.equal(outcomes.last, .solved, "Placing the parts solves \(puzzle.target)")
                c.equal(outcomes.filter { $0 == .solved }.count, 1, "Solved once")
                c.check(outcomes.dropLast().allSatisfy { $0 == .progress }, "Earlier parts are steps")
                c.equal(play.placedTotal, puzzle.target, "Zone equals the target when solved")
                c.equal(play.rods * 10 + play.units, puzzle.target, "Rods and units describe the total")

                var greedy = BarSession(puzzle: puzzle)
                var solvedCount = 0
                for piece in puzzle.bars {
                    let before = greedy.placedTotal
                    let outcome = greedy.place(piece.id)
                    if outcome == .solved { solvedCount += 1 }
                    if outcome == .rejected { c.equal(greedy.placedTotal, before, "Rejected bars leave the zone alone") }
                    c.check(greedy.placedTotal <= puzzle.target, "Zone never passes the target")
                }
                c.check(solvedCount <= 1, "Greedy play solves at most once")
            }
        }
        // Honest hints: from a state reached by random cuts, combines, placements and
        // take-backs, following the hints step by step always solves the task.
        var wander = SeededGenerator(seed: 9_876)
        for maximum in barBuildMaximums {
            for _ in 0..<400 {
                let puzzle = BarPuzzle.makeBuild(maximum: maximum, using: &wander)
                var play = BarSession(puzzle: puzzle)
                for _ in 0..<Int.random(in: 0...14, using: &wander) {
                    guard !play.isSolved, let piece = play.shelf.randomElement(using: &wander) else { break }
                    switch Int.random(in: 0..<4, using: &wander) {
                    case 0:
                        if piece.value > 1 { play.split(piece.id, bottom: Int.random(in: 1..<piece.value, using: &wander)) }
                    case 1:
                        if let other = play.shelf.randomElement(using: &wander) { play.combine(piece.id, onto: other.id) }
                    case 2:
                        play.place(piece.id)
                    default:
                        play.takeBackLast()
                    }
                    c.check(play.placedTotal <= puzzle.target, "Random play never passes the target")
                    c.check(play.shelf.allSatisfy { BarRules.isValidBar($0.value) }, "Every shelf bar stays 1…10")
                    c.check(play.shelf.reduce(0) { $0 + $1.value } > play.remaining || play.isSolved, "The shelf always holds more than the missing amount")
                }
                var steps = 0
                while !play.isSolved, steps < 4 {
                    steps += 1
                    guard let step = play.buildHintStep else {
                        c.check(false, "An unsolved build task always has a hint step")
                        break
                    }
                    c.check(!play.hint.isEmpty && play.hint.count <= 80, "Hints stay short: \(play.hint)")
                    switch step {
                    case .parts(let values), .place(let values):
                        var outcome = AnswerOutcome.ignored
                        for value in values {
                            guard let bar = play.shelf.first(where: { $0.value == value }) else {
                                c.check(false, "Hinted bar \(value) is on the shelf (\(play.shelf.map(\.value)))")
                                break
                            }
                            outcome = play.place(bar.id)
                            c.check(outcome == .progress || outcome == .solved, "A hinted bar is always accepted")
                        }
                        c.equal(outcome, .solved, "Placing the hinted bars solves \(puzzle.target)")
                    case .cut(let value, let bottom):
                        c.check(bottom >= 1 && bottom < value, "A hinted cut leaves two parts")
                        guard let bar = play.shelf.first(where: { $0.value == value }) else {
                            c.check(false, "Hinted cut bar \(value) is on the shelf")
                            break
                        }
                        c.equal(play.split(bar.id, bottom: bottom), .progress, "The hinted cut is allowed")
                        // Then bars complete the zone; when the cut gave back the starting shelf
                        // (an earlier combine undone), the planned parts are named again.
                        switch play.buildHintStep {
                        case .place?, .parts?: break
                        default: c.check(false, "After a hinted cut the hint names bars that complete the zone: \(String(describing: play.buildHintStep))")
                        }
                    case .state:
                        c.check(false, "The plain state is never needed for generated puzzles")
                    }
                }
                c.check(play.isSolved, "Following the hints solves \(puzzle.target) (range \(maximum))")
            }
        }
        for maximum in barSplitMaximums {
            for _ in 0..<500 {
                let puzzle = BarPuzzle.makeSplit(maximum: maximum, using: &generator)
                var play = BarSession(puzzle: puzzle)
                c.equal(play.split(play.shelf[0].id, bottom: puzzle.parts[0]), .solved, "The wanted cut solves \(puzzle.target)")
                var mirrored = BarSession(puzzle: puzzle)
                c.equal(mirrored.split(mirrored.shelf[0].id, bottom: puzzle.parts[1]), .solved, "The mirrored cut solves too")
                var wrongPlay = BarSession(puzzle: puzzle)
                let wrong = (1..<puzzle.target).first { $0 != puzzle.parts[0] && $0 != puzzle.parts[1] }
                if let wrong {
                    c.equal(wrongPlay.split(wrongPlay.shelf[0].id, bottom: wrong), .incorrect, "A different cut is a mistake")
                    c.check(!wrongPlay.isSolved, "Not solved by a wrong cut")
                    c.equal(wrongPlay.combine(wrongPlay.shelf[0].id, onto: wrongPlay.shelf[1].id), .progress, "Joining the parts again is a step")
                    c.equal(wrongPlay.shelf.map(\.value), [puzzle.target], "The whole bar is back")
                    c.equal(wrongPlay.split(wrongPlay.shelf[0].id, bottom: puzzle.parts[0]), .solved, "Then the right cut solves")
                }
            }
        }
    }

    // MARK: Talløyene

    static func checkIslandMap(_ c: LogicChecker) {
        let map = IslandMap.standard
        c.equal(map.islands.count, 6, "Six islands since version 10")
        c.equal(map.nodes.count, 23, "Twenty-three nodes since version 10")
        c.equal(map.nodes.map(\.number), Array(1...23), "Nodes are numbered in order across the map")
        c.equal(Set(map.nodes.map(\.id)).count, map.nodes.count, "Node identifiers are unique")
        c.equal(map.nodes.map(\.id), [
            "bars-build-5", "bars-split-6", "bars-build-10", "bars-split-10",
            "build-20", "pair-20", "split-20", "bars-build-20",
            "build-40", "pair-40", "split-40",
            "build-100", "pair-100", "split-100",
            "place-show-19", "place-show-99", "place-read-99", "place-away-99", "place-show-999", "place-read-9999",
            "balance-pictures", "balance-hybrid", "balance-symbols",
        ], "Node identifiers are storage keys and never change")
        c.equal(ChallengeRules.defaultTaskCount, 4, "Four tasks per node")
        c.equal(map.islands.map(\.number), [1, 2, 3, 4, 5, 6], "Islands are numbered")
        c.equal(map.islands.map(\.title), ["Stolpeøya", "Tjueøya", "Førtiøya", "Hundreøya", "Tusenøya", "Likevektsøya"], "Island titles")
        c.equal(map.islands.map(\.guide), [.snail, .butterfly, .bee, .hedgehog, .hedgehog, .butterfly], "One guide per island (two guides host twice)")
        c.check(map.nodes.allSatisfy { $0.taskCount == ChallengeRules.defaultTaskCount }, "Every node has the default task count")
        c.equal(map.nodes.first?.id, "bars-build-5", "The journey starts with bars to 5")
        c.equal(map.nodes.first?.activity, .barBuild(maximum: 5), "First activity")
        c.equal(map.nodes[13].activity, .split(.hundred), "The number games end with Del opp to 100")
        c.equal(map.nodes[14].activity, .placeValue(.show, .teens), "Place value starts with the teens")
        c.equal(map.nodes[19].activity, .placeValue(.read, .thousands), "Place value ends with reading thousands")
        c.equal(map.nodes[20].activity, .balance(.pictorial), "The balance starts with pictures")
        c.equal(map.nodes.last?.activity, .balance(.symbolic), "The journey ends with symbols")
        c.equal(MapActivity.balance(.hybrid).title, "Likevekt med bilder og tall", "Balance title")
        c.equal(MapActivity.balance(.symbolic).maximum, 30, "Balance maximum: the board's cap")
        c.equal(map.island(containing: map.nodes[14])?.title, "Tusenøya", "Place value lives on Tusenøya")
        c.equal(MapActivity.placeValue(.takeAway, .tens).title, "Ta bort og veksle til 99", "Place-value title")
        c.equal(MapActivity.placeValue(.read, .thousands).maximum, 9_999, "Place-value maximum")
        c.check(map.nodes.contains { $0.activity == .barBuild(maximum: 20) }, "A bar node above ten exercises the tens rod")
        c.equal(map.predecessor(of: map.nodes[0]), nil, "The first node has no predecessor")
        c.equal(map.predecessor(of: map.nodes[1]), map.nodes[0], "Second node follows the first")
        c.equal(map.predecessor(of: map.nodes[4]), map.nodes[3], "Islands chain into each other")
        c.equal(map.island(containing: map.nodes[4])?.id, "twenty", "Node 5 is on the second island")
        c.equal(map.node(withID: "pair-40")?.number, 10, "Lookup by identifier")
        c.equal(map.node(withID: "missing"), nil, "Unknown identifiers return nil")
        c.equal(MapActivity.build(.practice).title, "Bygg tallet til 20", "Build title")
        c.equal(MapActivity.pair(.advanced).title, "Finn tallvennen til 40", "Pair title")
        c.equal(MapActivity.split(.hundred).title, "Del opp til 100", "Split title")
        c.equal(MapActivity.barBuild(maximum: 10).title, "Bygg med stolper til 10", "Bar build title")
        c.equal(MapActivity.barSplit(maximum: 6).title, "Del stolpen til 6", "Bar split title")
        c.equal(MapActivity.barBuild(maximum: 20).maximum, 20, "Activity maximum")
        c.equal(MapActivity.pair(.hundred).maximum, 100, "Level activity maximum")
        for node in map.nodes {
            c.check(node.activity.maximum >= 5, "Every node shows totals of at least 5")
            c.check(!node.activity.title.isEmpty, "Every node has a title")
        }
        c.equal(ChallengeRules.stars(mistakes: 0), 3, "No mistakes: three stars")
        c.equal(ChallengeRules.stars(mistakes: 1), 3, "One mistake: three stars")
        c.equal(ChallengeRules.stars(mistakes: 2), 2, "Two mistakes: two stars")
        c.equal(ChallengeRules.stars(mistakes: 3), 2, "Three mistakes: two stars")
        c.equal(ChallengeRules.stars(mistakes: 4), 1, "Four mistakes: one star")
        c.equal(ChallengeRules.stars(mistakes: 100), 1, "Completion always earns a star")
        c.equal(MapProgress.maximumStars(in: map), 69, "Three stars per node")
    }

    static func checkMapProgress(_ c: LogicChecker) {
        let map = IslandMap.standard
        let nodes = map.nodes
        var progress = MapProgress()
        c.equal(progress.serialized, "", "Empty progress serializes to nothing")
        c.equal(progress.totalStars(in: map), 0, "No stars yet")
        c.check(progress.isUnlocked(nodes[0], in: map), "The first node is always open")
        c.check(!progress.isUnlocked(nodes[1], in: map), "The second node starts locked")
        c.equal(progress.nextNode(in: map), nodes[0], "The first node is next")
        c.check(progress.record(stars: 2, for: nodes[0]), "First result is stored")
        c.equal(progress.stars(for: nodes[0]), 2, "Two stars stored")
        c.check(progress.isCompleted(nodes[0]), "Completed with stars")
        c.check(progress.isUnlocked(nodes[1], in: map), "Completing node 1 unlocks node 2")
        c.check(!progress.isUnlocked(nodes[2], in: map), "Node 3 stays locked")
        c.equal(progress.nextNode(in: map), nodes[1], "Node 2 is next")
        c.check(!progress.record(stars: 1, for: nodes[0]), "A worse result is not stored")
        c.equal(progress.stars(for: nodes[0]), 2, "Best result kept")
        c.check(progress.record(stars: 3, for: nodes[0]), "A better result is stored")
        c.check(!progress.record(stars: 9, for: nodes[0]), "Stars are clamped to three, so 9 is no improvement over 3")
        c.equal(progress.stars(for: nodes[0]), 3, "Clamped to three")
        c.check(!progress.record(stars: 0, for: nodes[1]), "Zero stars never completes a node")
        c.check(!progress.isCompleted(nodes[1]), "Node 2 still open")
        c.equal(progress.serialized, "bars-build-5=3", "Serialized form")
        progress.record(stars: 1, for: nodes[1])
        c.equal(progress.serialized, "bars-build-5=3,bars-split-6=1", "Entries sorted by identifier")
        c.equal(MapProgress(serialized: progress.serialized), progress, "Round trip")
        c.equal(progress.totalStars(in: map), 4, "Total stars")

        let messy = MapProgress(serialized: " bars-split-6 = 9 ,foo,=3,bar=,x=abc,y=-1,z=0,,build-20=2")
        c.equal(messy.stars(for: nodes[1]), 3, "Oversized values are clamped")
        c.equal(messy.stars(for: nodes[4]), 2, "Valid entries survive")
        c.equal(messy.stars(for: nodes[0]), 0, "Unknown entries are dropped")
        c.equal(messy.serialized, "bars-split-6=3,build-20=2", "Damaged entries are dropped on save")
        c.check(!messy.isUnlocked(nodes[1], in: map), "Stars on a later node do not unlock it without its predecessor")
        c.check(messy.isUnlocked(nodes[2], in: map), "A completed predecessor unlocks the next node")
        c.equal(messy.nextNode(in: map), nodes[0], "The first open, incomplete node is next")

        var full = MapProgress()
        for node in nodes { full.record(stars: 3, for: node) }
        c.equal(full.totalStars(in: map), MapProgress.maximumStars(in: map), "All stars")
        c.equal(full.nextNode(in: map), nil, "Nothing left when everything is complete")
        c.check(nodes.allSatisfy { full.isUnlocked($0, in: map) }, "Everything unlocked")
    }

    static func checkChallengeRun(_ c: LogicChecker) {
        var run = ChallengeRun(taskCount: 4)
        c.equal(run.taskCount, 4, "Task count")
        c.check(!run.isComplete, "Not complete at start")
        c.equal(run.stars, 0, "No stars before completion")
        c.equal(run.progressText, "0 av 4 oppgaver løst", "Progress text")
        run.record(.progress)
        run.record(.ignored)
        c.equal(run.mistakes, 0, "Steps are not mistakes")
        run.record(.incorrect)
        run.record(.rejected)
        c.equal(run.mistakes, 2, "Wrong answers and refused pieces count")
        run.record(.solved)
        run.record(.solved)
        c.equal(run.progressText, "2 av 4 oppgaver løst", "Halfway text")
        c.check(!run.isComplete, "Two of four")
        run.record(.solved)
        run.record(.solved)
        c.check(run.isComplete, "Complete after four")
        c.equal(run.stars, 2, "Two mistakes: two stars")
        run.record(.incorrect)
        run.record(.solved)
        c.equal(run.mistakes, 2, "Nothing changes after completion")
        c.equal(run.solved, 4, "Solved count stays")
        c.equal(ChallengeRun(taskCount: 0).taskCount, 1, "At least one task")
        var perfect = ChallengeRun(taskCount: 1)
        perfect.record(.solved)
        c.equal(perfect.stars, 3, "A clean run earns three stars")
        var rough = ChallengeRun(taskCount: 2)
        for _ in 0..<7 { rough.record(.incorrect) }
        rough.record(.solved)
        rough.record(.solved)
        c.equal(rough.stars, 1, "Many mistakes still earn one star")
    }

    static func checkMapCopy(_ c: LogicChecker) {
        c.equal(GameCopy.barBuildPrompt(target: 10), "Bygg 10 med stolpene.", "Bar build prompt")
        c.equal(GameCopy.barSplitPrompt(total: 8, parts: [3, 5]), "Del stolpen 8 i 3 og 5.", "Bar split prompt")
        c.equal(GameCopy.barCombined(2, 3), "2 og 3 ble 5.", "Combine sentence")
        c.equal(GameCopy.barSplitInto(7, 3), "7 ble 3 og 4.", "Split sentence")
        c.equal(GameCopy.barTotal(14), "1 tierstolpe og 4 enere", "Fourteen as rods and units")
        c.equal(GameCopy.barTotal(20), "2 tierstolper", "Twenty as rods")
        c.equal(GameCopy.barTotal(1), "1 ener", "One unit")
        c.equal(GameCopy.barTotal(0), "0 enere", "Empty zone")
        c.equal(GameCopy.barHintPlace([4]), "Du trenger 4 til. Prøv stolpen 4.", "Single bar hint")
        c.equal(GameCopy.barHintPlace([2, 3]), "Prøv stolpene 2 og 3.", "Two bar hint")
        c.equal(GameCopy.stars(0), "Ingen stjerner", "Zero stars")
        c.equal(GameCopy.stars(1), "1 stjerne", "One star")
        c.equal(GameCopy.stars(3), "3 stjerner", "Three stars")
        c.equal(GameCopy.challengeResult(stars: 3), "Du fikk 3 stjerner.", "Result sentence")
        c.equal(GameCopy.challengeResult(stars: 1), "Du fikk 1 stjerne.", "Singular result sentence")
        c.equal(GameCopy.challengeProgress(solved: 1, total: 4), "1 av 4 oppgaver løst", "Progress")
        c.equal(GameCopy.mapNode(number: 3, title: MapActivity.split(.practice).title), "Oppgave 3. Del opp til 20.", "Node sentence")
        c.equal(GameCopy.mapLocked(number: 3), "Låst. Løs oppgave 2 først.", "Locked sentence")
        c.equal(GameCopy.mapTitle, "Talløyene", "Map title")
        c.equal(GameCopy.mapIntro, "Velkommen til Talløyene. Trykk på et tall for å begynne.", "Map intro")
        c.equal(GameCopy.challengeComplete, "Alle oppgavene er løst!", "Completion heading")
        c.equal(GameCopy.challengeToMap, "Tilbake til kartet", "Back to map")
        c.equal(GameCopy.challengeAgain, "Spill igjen", "Play again")
        c.equal(MapGuide.snail.rawValue, "snail", "Guide raw values are stable")
    }

    // MARK: Plassverdi

    static let placeValueTasks: [PlaceValueTask] = [.show, .read, .takeAway]

    static func checkPlaceValuePuzzle(_ c: LogicChecker, _ puzzle: PlaceValuePuzzle) {
        let range = puzzle.level.range
        c.check(range.contains(puzzle.target), "Place-value target \(puzzle.target) outside \(range) for \(puzzle.level)")
        switch puzzle.task {
        case .show:
            c.check(PlaceValueRules.digitSum(puzzle.target) <= PlaceValueRules.maximumDigitSum, "Show task \(puzzle.target) needs at most \(PlaceValueRules.maximumDigitSum) blocks")
            c.equal(puzzle.amount, 0, "Show has no amount")
            c.check(puzzle.choices.isEmpty, "Show has no choices")
            c.equal(puzzle.answer, puzzle.target, "Show answer is the target")
        case .read:
            c.equal(puzzle.choices.count, 4, "Four choices")
            c.equal(Set(puzzle.choices).count, 4, "Distinct choices")
            c.check(puzzle.choices.contains(puzzle.target), "Choices include the number")
            c.check(puzzle.choices.allSatisfy { range.contains($0) }, "Choices stay in the level \(puzzle.choices)")
            // The highest places must be read too: from hundreds upward some choice differs in
            // the hundreds digit, and with thousands some choice differs in the thousands digit.
            func digit(_ number: Int, _ place: Int) -> Int { (number / place) % 10 }
            let others = puzzle.choices.filter { $0 != puzzle.target }
            if puzzle.level == .hundreds || puzzle.level == .thousands {
                c.check(others.contains { digit($0, 100) != digit(puzzle.target, 100) }, "A choice differs in the hundreds for \(puzzle.target): \(puzzle.choices)")
            }
            if puzzle.level == .thousands {
                c.check(others.contains { digit($0, 1000) != digit(puzzle.target, 1000) }, "A choice differs in the thousands for \(puzzle.target): \(puzzle.choices)")
            }
        case .takeAway:
            c.check(PlaceValuePuzzle.isTakeAwayTarget(puzzle.target), "Take away starts above ten with a ten to break: \(puzzle.target)")
            c.check(puzzle.amount > puzzle.target % 10, "Take away must break a ten: amount \(puzzle.amount) above the ones digit of \(puzzle.target)")
            c.check((1...9).contains(puzzle.amount), "Amount is a single digit")
            c.check(puzzle.answer >= 1, "Result stays positive")
            c.equal(puzzle.answer, puzzle.target - puzzle.amount, "Answer is the difference")
        }
    }

    static func checkPlaceValueRules(_ c: LogicChecker) {
        c.equal(PlaceValueUnit.allCases.map(\.value), [1, 10, 100, 1000], "Place values")
        c.equal(PlaceValueUnit.allCases.map(\.title), ["enere", "tiere", "hundrere", "tusenere"], "Place names")
        c.equal(PlaceValueUnit.ones.next, .tens, "Ones carry into tens")
        c.equal(PlaceValueUnit.thousands.next, nil, "Nothing above thousands")
        c.equal(PlaceValueUnit.ones.previous, nil, "Nothing below ones")
        c.check(PlaceValueUnit.ones < PlaceValueUnit.thousands, "Places are ordered")
        c.equal(PlaceValueLevel.allCases.map(\.range), [11...19, 20...99, 100...999, 1000...9999], "Level ranges")
        c.equal(PlaceValueLevel.allCases.map(\.rawValue), [1, 2, 3, 4], "Level identifiers")
        c.equal(PlaceValueLevel.teens.units, [.ones, .tens], "Teens use ones and tens")
        c.equal(PlaceValueLevel.thousands.units, PlaceValueUnit.allCases, "Thousands use every place")
        c.equal(PlaceValueLevel.hundreds.title, "til 999", "Level title")
        c.equal(PlaceValueRules.digitSum(4_709), 20, "Digit sum")
        c.equal(PlaceValueRules.digitSum(0), 0, "Digit sum of zero")
        c.check(PlaceValuePuzzle.isTakeAwayTarget(32), "32 can give away 5")
        c.check(!PlaceValuePuzzle.isTakeAwayTarget(39), "39 has no room for a single-digit amount above 9")
        c.check(!PlaceValuePuzzle.isTakeAwayTarget(405), "405 would need a hundred broken")
        c.check(!PlaceValuePuzzle.isTakeAwayTarget(9), "9 has no ten")

        var blocks = PlaceValueBlocks(number: 4_709)
        c.equal(blocks[.thousands], 4, "Thousands digit")
        c.equal(blocks[.hundreds], 7, "Hundreds digit")
        c.equal(blocks[.tens], 0, "Tens digit")
        c.equal(blocks[.ones], 9, "Ones digit")
        c.equal(blocks.number, 4_709, "Blocks show their number")
        c.check(blocks.isCanonical, "Digits are canonical")
        blocks[.ones] += 1
        c.check(!blocks.isCanonical, "Ten ones are not canonical")
        c.equal(blocks.regroup(), [.ones: 1], "Ten ones carry once")
        c.equal(blocks, PlaceValueBlocks(number: 4_710), "Carry keeps the number")
        var chain = PlaceValueBlocks(ones: 10, tens: 9, hundreds: 9, thousands: 0)
        c.equal(chain.regroup(), [.ones: 1, .tens: 1, .hundreds: 1], "A carry can ripple through every place")
        c.equal(chain, PlaceValueBlocks(number: 1_000), "999 + 1 regroups to 1000")
        var many = PlaceValueBlocks(ones: 25)
        c.equal(many.regroup(), [.ones: 2], "Twenty-five ones carry twice")
        c.equal(many, PlaceValueBlocks(ones: 5, tens: 2), "Two tens and five ones")
        var top = PlaceValueBlocks(thousands: 12)
        c.equal(top.regroup(), [:], "Thousands never regroup")
        c.equal(top.number, 12_000, "Twelve thousands stay")
        var borrowed = PlaceValueBlocks(number: 32)
        c.check(borrowed.borrow(from: .tens), "Borrow a ten")
        c.equal(borrowed, PlaceValueBlocks(ones: 12, tens: 2), "One ten became ten ones")
        c.equal(borrowed.number, 32, "Borrowing keeps the number")
        var five = PlaceValueBlocks(number: 5)
        c.check(!five.borrow(from: .tens), "Nothing to borrow")
        c.check(!five.borrow(from: .ones), "Ones cannot be broken")
        c.equal(five.number, 5, "Failed borrows change nothing")
        c.equal(PlaceValueBlocks(ones: -3, tens: -1).number, 0, "Negative counts are clamped")
        c.equal(PlaceValueBlocks(number: -7), PlaceValueBlocks(), "Negative numbers show nothing")
        c.check(PlaceValueBlocks().isEmpty, "Empty workspace")
    }

    static func checkRandomizedPlaceValue(_ c: LogicChecker, rounds: Int, seed: UInt64) {
        for level in PlaceValueLevel.allCases {
            // Seeded by position, never by hashValue (that changes from process to process).
            for (taskIndex, task) in placeValueTasks.enumerated() {
                var generator = SeededGenerator(seed: seed &+ UInt64(level.rawValue * 10 + taskIndex))
                for _ in 0..<rounds {
                    checkPlaceValuePuzzle(c, PlaceValuePuzzle.make(task: task, level: level, using: &generator))
                }
            }
        }
        for level in PlaceValueLevel.allCases {
            for target in level.range {
                var generator = SeededGenerator(seed: 99 &+ UInt64(target))
                checkPlaceValuePuzzle(c, PlaceValuePuzzle.make(task: .read, level: level, target: target, using: &generator))
                if PlaceValuePuzzle.isTakeAwayTarget(target) {
                    checkPlaceValuePuzzle(c, PlaceValuePuzzle.make(task: .takeAway, level: level, target: target, using: &generator))
                }
            }
        }
        for _ in 0..<20 {
            checkPlaceValuePuzzle(c, PlaceValuePuzzle.make(task: .show, level: .tens))
            checkPlaceValuePuzzle(c, PlaceValuePuzzle.make(task: .read, level: .thousands))
            checkPlaceValuePuzzle(c, PlaceValuePuzzle.make(task: .takeAway, level: .hundreds))
        }
        func sample(seed: UInt64) -> [Int] {
            var generator = SeededGenerator(seed: seed)
            let read = PlaceValuePuzzle.make(task: .read, level: .hundreds, using: &generator)
            let away = PlaceValuePuzzle.make(task: .takeAway, level: .tens, using: &generator)
            return [read.target] + read.choices + [away.target, away.amount]
        }
        c.equal(sample(seed: 12), sample(seed: 12), "Seeded place-value puzzles are reproducible")
    }

    static func checkPlaceValueSession(_ c: LogicChecker) {
        // Show 47 with blocks.
        var show = PlaceValueSession(puzzle: PlaceValuePuzzle(task: .show, level: .tens, target: 47, amount: 0, choices: []))
        c.equal(show.prompt, "Vis tallet 47 med brikkene.", "Show prompt")
        c.check(!show.hasStarted, "Nothing placed yet")
        c.equal(show.hint, "Legg til 4 tiere til.", "Hint names the biggest missing place")
        c.equal(show.add(.hundreds), .ignored, "Hundreds are not offered at this level")
        for _ in 0..<4 { c.equal(show.add(.tens), .progress, "Add a ten") }
        c.equal(show.number, 40, "Four tens")
        c.equal(show.feedback, "Du har 40. Du trenger 7 til.", "Progress feedback")
        c.equal(show.add(.tens), .rejected, "A fifth ten would pass 47")
        c.equal(show.feedback, GameCopy.placeTooMuch, "Too much feedback")
        c.equal(show.number, 40, "Rejected block changes nothing")
        c.equal(show.hint, "Legg til 7 enere til.", "Hint moves to the ones")
        for _ in 0..<6 { show.add(.ones) }
        c.equal(show.removeOne(.ones), .progress, "Take one back")
        c.equal(show.number, 45, "Back to 45")
        c.equal(show.add(.ones), .progress, "46")
        c.equal(show.add(.ones), .solved, "47 solves")
        c.equal(show.feedback, "4 tiere og 7 enere er 47. Flott!", "Solved feedback names the blocks")
        c.equal(show.add(.ones), .ignored, "Locked after solving")
        c.equal(show.removeOne(.ones), .ignored, "Locked removal")

        // Carrying: 39 + 1 regroups ten ones into a ten.
        var carry = PlaceValueSession(puzzle: PlaceValuePuzzle(task: .show, level: .tens, target: 40, amount: 0, choices: []))
        for _ in 0..<3 { carry.add(.tens) }
        for _ in 0..<9 { carry.add(.ones) }
        c.equal(carry.blocks, PlaceValueBlocks(ones: 9, tens: 3), "39 before the carry")
        c.equal(carry.add(.ones), .solved, "The tenth one completes 40")
        c.equal(carry.blocks, PlaceValueBlocks(number: 40), "Regrouped to four tens")
        c.equal(carry.lastCarries, [.ones: 1], "One carry reported for the animation")
        var midway = PlaceValueSession(puzzle: PlaceValuePuzzle(task: .show, level: .hundreds, target: 120, amount: 0, choices: []))
        for _ in 0..<9 { midway.add(.tens) }
        for _ in 0..<9 { midway.add(.ones) }
        c.equal(midway.add(.ones), .progress, "100 is not 120 yet")
        c.equal(midway.blocks, PlaceValueBlocks(number: 100), "Ones carried into tens and tens into hundreds")
        c.equal(midway.lastCarries, [.ones: 1, .tens: 1], "Both carries reported")
        c.equal(midway.feedback, "Ti enere ble én tier. Ti tiere ble én hundrer. Du har 100. Du trenger 20 til.", "Both carries are named")
        c.equal(midway.borrow(.hundreds), .progress, "Breaking a hundred is allowed while showing")
        c.equal(midway.blocks, PlaceValueBlocks(tens: 10), "Ten tens")
        c.equal(midway.number, 100, "Borrowing keeps the number")

        // Read 47.
        var read = PlaceValueSession(puzzle: PlaceValuePuzzle(task: .read, level: .tens, target: 47, amount: 0, choices: [74, 47, 57, 46]))
        c.equal(read.blocks, PlaceValueBlocks(number: 47), "Blocks show the number")
        c.equal(read.prompt, GameCopy.readPrompt, "Read prompt")
        c.equal(read.add(.ones), .ignored, "No adding while reading")
        c.equal(read.answer(74), .incorrect, "Swapped digits are wrong")
        c.equal(read.feedback, GameCopy.readIncorrect, "Wrong feedback")
        c.equal(read.triedChoices, [74], "Tried choice remembered")
        c.check(!read.hasStarted, "A wrong answer does not make the guide react")
        c.equal(read.answer(99), .ignored, "Not a choice")
        c.equal(read.hint, "Tell de største brikkene først: 4 tiere og 7 enere.", "Read hint says what to count")
        let fresh = PlaceValueSession(puzzle: PlaceValuePuzzle(task: .read, level: .tens, target: 47, amount: 0, choices: [74, 47, 57, 46]))
        c.check(!fresh.hint.contains("Prøv igjen"), "No try-again before anything was tried")
        c.equal(read.answer(47), .solved, "47 is right")
        c.equal(read.feedback, "Riktig! Brikkene viser 47.", "Solved feedback")
        c.equal(read.answer(57), .ignored, "Locked after solving")

        // Take away: 32 − 5 needs a broken ten.
        var away = PlaceValueSession(puzzle: PlaceValuePuzzle(task: .takeAway, level: .tens, target: 32, amount: 5, choices: []))
        c.equal(away.prompt, "Du har 32. Ta bort 5.", "Take away prompt")
        c.equal(away.answer, 27, "Answer")
        c.equal(away.hint, "Ta bort 5 enere til.", "Hint counts what is left to remove")
        c.equal(away.removeOne(.ones), .progress, "Remove one")
        c.equal(away.removeOne(.ones), .progress, "Remove another")
        c.equal(away.number, 30, "Two removed")
        c.equal(away.feedback, GameCopy.takeAwayNeedsBorrow, "No ones left: borrow")
        c.equal(away.hint, GameCopy.takeAwayNeedsBorrow, "Hint says to break a ten")
        c.equal(away.removeOne(.ones), .ignored, "Nothing to remove")
        c.equal(away.removeOne(.tens), .rejected, "Removing a whole ten would drop below 27")
        c.equal(away.feedback, GameCopy.placeTooLittle, "Too little feedback")
        c.equal(away.borrow(.tens), .progress, "Break a ten")
        c.equal(away.blocks, PlaceValueBlocks(ones: 10, tens: 2), "Ten ones now")
        c.equal(away.lastBorrow, .tens, "Borrow reported for the animation")
        c.equal(away.feedback, "Én tier ble ti enere. Du har 30. Ta bort 3 til.", "Borrow feedback")
        c.equal(away.borrow(.tens), .rejected, "A second ten is not needed: ten ones cover the 3 left")
        c.equal(away.feedback, GameCopy.takeAwayEnoughOnes, "Enough-ones feedback")
        c.equal(away.blocks, PlaceValueBlocks(ones: 10, tens: 2), "The refused borrow changes nothing")
        var early = PlaceValueSession(puzzle: PlaceValuePuzzle(task: .takeAway, level: .tens, target: 32, amount: 5, choices: []))
        c.equal(early.borrow(.tens), .progress, "Breaking a ten first is fine: 2 ones cannot cover 5")
        c.equal(early.blocks, PlaceValueBlocks(ones: 12, tens: 2), "Twelve ones")
        c.equal(away.removeOne(.ones), .progress, "29")
        c.equal(away.restoreLast(), .progress, "Put one back")
        c.equal(away.number, 30, "Restored")
        for _ in 0..<2 { away.removeOne(.ones) }
        c.equal(away.removeOne(.ones), .solved, "27 solves")
        c.equal(away.feedback, "32 minus 5 er 27. Kjempebra!", "Solved feedback")
        c.equal(away.blocks, PlaceValueBlocks(ones: 7, tens: 2), "Seven ones and two tens")
        c.equal(away.removeOne(.ones), .ignored, "Locked after solving")
        c.equal(away.restoreLast(), .ignored, "Locked restore")

        // Random play at every level and task.
        var generator = SeededGenerator(seed: 2468)
        for level in PlaceValueLevel.allCases {
            for _ in 0..<300 {
                let showPuzzle = PlaceValuePuzzle.make(task: .show, level: level, using: &generator)
                var play = PlaceValueSession(puzzle: showPuzzle)
                let digits = PlaceValueBlocks(number: showPuzzle.target)
                var outcomes: [AnswerOutcome] = []
                for unit in PlaceValueUnit.allCases.reversed() {
                    for _ in 0..<digits[unit] { outcomes.append(play.add(unit)) }
                }
                c.equal(outcomes.last, .solved, "Adding the digits solves \(showPuzzle.target)")
                c.equal(outcomes.filter { $0 == .solved }.count, 1, "Solved once")
                c.check(play.blocks.isCanonical, "Workspace stays canonical")
                c.equal(play.blocks, digits, "Workspace shows the digits")

                var unitsOnly = PlaceValueSession(puzzle: showPuzzle)
                var steps = 0
                while !unitsOnly.isSolved, steps < 20_000 {
                    let outcome = unitsOnly.add(.ones)
                    c.check(outcome == .progress || outcome == .solved, "Adding ones never overshoots")
                    c.check(unitsOnly.blocks.isCanonical, "Every addition regroups")
                    steps += 1
                }
                c.equal(unitsOnly.number, showPuzzle.target, "Ones alone build the target")

                let readPuzzle = PlaceValuePuzzle.make(task: .read, level: level, using: &generator)
                var reader = PlaceValueSession(puzzle: readPuzzle)
                for wrong in readPuzzle.choices where wrong != readPuzzle.target {
                    c.equal(reader.answer(wrong), .incorrect, "Wrong choice stays active")
                }
                c.equal(reader.answer(readPuzzle.target), .solved, "Right choice solves")

                let awayPuzzle = PlaceValuePuzzle.make(task: .takeAway, level: level, using: &generator)
                var remover = PlaceValueSession(puzzle: awayPuzzle)
                var removals = 0
                while !remover.isSolved, removals < 100 {
                    if remover.blocks[.ones] == 0 {
                        c.equal(remover.borrow(.tens), .progress, "Break a ten when the ones run out")
                    }
                    let outcome = remover.removeOne(.ones)
                    c.check(outcome == .progress || outcome == .solved, "Removing ones never drops below the answer")
                    removals += 1
                }
                c.equal(remover.number, awayPuzzle.answer, "Take away reaches the answer")
                c.equal(removals, awayPuzzle.amount, "Exactly the amount is removed")
            }
        }
    }

    static func checkPlaceValueCopy(_ c: LogicChecker) {
        c.equal(GameCopy.blocks(PlaceValueBlocks(number: 1_247)), "1 tusener, 2 hundrere, 4 tiere og 7 enere", "Four places")
        c.equal(GameCopy.blocks(PlaceValueBlocks(number: 40)), "4 tiere", "One place")
        c.equal(GameCopy.blocks(PlaceValueBlocks(number: 1)), "1 ener", "Singular")
        c.equal(GameCopy.blocks(PlaceValueBlocks()), "ingen brikker", "Empty")
        c.equal(GameCopy.regrouped(.ones), "Ti enere ble én tier.", "Carry sentence")
        c.equal(GameCopy.regrouped(.thousands), "", "No carry above thousands")
        c.equal(GameCopy.borrowed(.hundreds), "Én hundrer ble ti tiere.", "Borrow sentence")
        c.equal(GameCopy.takeAwayPrompt(start: 32, amount: 5), "Du har 32. Ta bort 5.", "Take away prompt")
        c.equal(GameCopy.placeHintAdd(.tens, count: 1), "Legg til 1 tier til.", "Singular hint")
        c.equal(PlaceValueTask.takeAway.title, "Ta bort og veksle", "Task title")
    }

    // MARK: Likevekt

    static func checkBalancePuzzle(_ c: LogicChecker, _ puzzle: BalancePuzzle) {
        c.check(puzzle.unknown >= 1, "Hidden number is positive")
        c.check(puzzle.coefficient >= 1, "At least one hidden number")
        c.check(puzzle.leftConstant >= 0, "Left amount is never negative at the start")
        c.equal(puzzle.rightConstant, puzzle.coefficient * puzzle.unknown + puzzle.leftConstant, "Right side balances the left")
        c.check(puzzle.rightConstant <= puzzle.maximum, "The board starts within its maximum")
        switch puzzle.phase {
        case .pictorial:
            c.equal(puzzle.coefficient, 1, "Pictures: one hidden number")
            c.check((1...5).contains(puzzle.unknown) && (1...5).contains(puzzle.leftConstant), "Pictures stay within 5")
            c.check(puzzle.rightConstant <= 10, "Pictures: right side at most 10")
        case .hybrid:
            c.equal(puzzle.coefficient, 1, "Hybrid: one hidden number")
            c.check((1...9).contains(puzzle.unknown) && (1...9).contains(puzzle.leftConstant), "Hybrid stays within 9")
            c.check(puzzle.rightConstant <= 18, "Hybrid: right side at most 18")
        case .symbolic:
            c.check((1...3).contains(puzzle.coefficient), "Symbols: one to three hidden numbers")
            c.check((1...6).contains(puzzle.unknown), "Symbols: hidden number within 6")
            c.check((0...6).contains(puzzle.leftConstant), "Symbols: left amount within 6")
            c.check(puzzle.coefficient > 1 || puzzle.leftConstant > 0, "A single hidden number always has something to cancel")
            c.check(puzzle.rightConstant <= 24, "Symbols: right side at most 24")
        }
        c.check(puzzle.optimalMoves >= 1, "Every board needs at least one move")
        guard let path = BalanceRules.shortestSolution(coefficient: puzzle.coefficient, left: puzzle.leftConstant, right: puzzle.rightConstant, maximum: puzzle.maximum) else {
            c.check(false, "Every generated board is solvable: \(puzzle.coefficient) · \(puzzle.unknown) + \(puzzle.leftConstant)")
            return
        }
        // One check per puzzle, however long its solution, so the total stays the same from run
        // to run (some puzzles here come from the unseeded production generator).
        var board = (coefficient: puzzle.coefficient, left: puzzle.leftConstant, right: puzzle.rightConstant)
        var everyStepAllowedAndBalanced = true
        for move in path {
            guard let next = BalanceRules.apply(move, coefficient: board.coefficient, left: board.left, right: board.right, maximum: puzzle.maximum) else {
                everyStepAllowedAndBalanced = false
                break
            }
            board = next
            if !BalanceRules.isBalanced(unknown: puzzle.unknown, coefficient: board.coefficient, left: board.left, right: board.right) {
                everyStepAllowedAndBalanced = false
            }
        }
        c.check(everyStepAllowedAndBalanced, "Every step of the shortest solution is allowed and keeps the balance")
        c.check(board.coefficient == 1 && board.left == 0 && board.right == puzzle.unknown, "The shortest solution leaves the hidden number alone")
    }

    /// Independent of the breadth-first search: is there a solution of at most `depth` moves?
    private static func solvable(within depth: Int, coefficient: Int, left: Int, right: Int, maximum: Int) -> Bool {
        if coefficient == 1, left == 0 { return true }
        guard depth > 0 else { return false }
        var moves: [BalanceMove] = BalanceRules.cardValues.flatMap { [BalanceMove.add(value: $0, inverse: true), .add(value: $0, inverse: false)] }
        moves += [2, 3].map { BalanceMove.divide(by: $0) }
        for move in moves {
            if let next = BalanceRules.apply(move, coefficient: coefficient, left: left, right: right, maximum: maximum),
               solvable(within: depth - 1, coefficient: next.coefficient, left: next.left, right: next.right, maximum: maximum) {
                return true
            }
        }
        return false
    }

    static func checkBalanceRules(_ c: LogicChecker) {
        c.equal(BalanceRules.cardValues, [1, 2, 5, 10], "Card values")
        c.equal(BalanceRules.cards(for: 7).map(\.value), [5, 2], "Seven is five and two")
        c.check(BalanceRules.cards(for: 7).allSatisfy { !$0.isInverse }, "Board cards are positive")
        c.check(BalanceRules.cards(for: 0).isEmpty, "Zero shows no card")
        c.check(BalanceRules.cards(for: -3).isEmpty, "No card for a negative amount")
        c.equal(Set(BalanceRules.cards(for: 24).map(\.id)).count, 4, "Cards have distinct identities (10, 10, 2, 2)")
        for amount in 0...30 {
            c.equal(BalanceRules.cards(for: amount).map(\.value).reduce(0, +), amount, "Cards show \(amount)")
        }
        c.equal(BalanceCard(value: 5, isInverse: true).signedValue, -5, "Inverse card is negative")
        c.check(BalanceRules.isBalanced(unknown: 4, coefficient: 1, left: 3, right: 7), "4 + 3 = 7")
        c.check(!BalanceRules.isBalanced(unknown: 4, coefficient: 1, left: 3, right: 8), "4 + 3 is not 8")
        c.equal(BalancePhase.allCases.map(BalanceRules.maximumAmount(for:)), [15, 25, 30], "Board maximum per phase")

        // Allowed moves.
        c.check(BalanceRules.apply(.add(value: 5, inverse: true), coefficient: 1, left: 3, right: 7, maximum: 15) == nil, "An inverse card never takes more than the left side holds")
        c.check(BalanceRules.apply(.add(value: 2, inverse: true), coefficient: 1, left: 3, right: 7, maximum: 15).map { [$0.coefficient, $0.left, $0.right] } == [1, 1, 5], "Minus 2 on both sides")
        c.check(BalanceRules.apply(.add(value: 10, inverse: false), coefficient: 1, left: 3, right: 7, maximum: 15) == nil, "No side passes the maximum")
        c.check(BalanceRules.apply(.add(value: 3, inverse: false), coefficient: 1, left: 3, right: 7, maximum: 15) == nil, "Only real cards")
        c.check(BalanceRules.apply(.divide(by: 2), coefficient: 2, left: 3, right: 11, maximum: 30) == nil, "3 cannot be halved")
        c.check(BalanceRules.apply(.divide(by: 2), coefficient: 3, left: 0, right: 15, maximum: 30) == nil, "Three buds cannot be halved")
        c.check(BalanceRules.apply(.divide(by: 2), coefficient: 2, left: 4, right: 10, maximum: 30).map { [$0.coefficient, $0.left, $0.right] } == [1, 2, 5], "Halving 2 · ? + 4 = 10")

        // Shortest solutions, including the ones a fixed recipe would miss.
        func shortest(_ coefficient: Int, _ left: Int, _ right: Int, _ maximum: Int = 30) -> [BalanceMove]? {
            BalanceRules.shortestSolution(coefficient: coefficient, left: left, right: right, maximum: maximum)
        }
        c.equal(shortest(1, 3, 7, 15), [.add(value: 2, inverse: true), .add(value: 1, inverse: true)], "? + 3 = 7: minus 2, minus 1")
        c.equal(shortest(1, 9, 13, 25)?.count, 2, "? + 9 = 13 takes two moves (plus 1, then minus 10)")
        c.equal(shortest(1, 9, 13, 25)?.first, .add(value: 1, inverse: false), "A plus card can shorten the way")
        c.equal(shortest(2, 4, 10)?.first, .divide(by: 2), "Halving first is shorter for 2 · ? + 4 = 10")
        c.equal(shortest(2, 4, 10)?.count, 2, "Halve, then minus 2")
        c.equal(shortest(2, 3, 11)?.count, 3, "3 must go before halving: two cards and a division")
        c.equal(shortest(3, 0, 15), [.divide(by: 3)], "3 · ? = 15: one division")
        c.equal(shortest(1, 0, 4), [], "Solved board")
        c.equal(BalancePuzzle(phase: .symbolic, unknown: 4, coefficient: 2, leftConstant: 7).optimalMoves, 3, "2 · ? + 7 = 15: minus 5, minus 2, halve")
        c.equal(BalancePuzzle(phase: .pictorial, unknown: 2, coefficient: 1, leftConstant: 3).optimalMoves, 2, "? + 3 = 5: two moves")

        // Every board the generators can make: the breadth-first length is the true shortest
        // (no shorter solution exists, checked by an independent depth-limited search).
        var boards: [BalancePuzzle] = []
        for unknown in 1...5 { for left in 1...5 { boards.append(BalancePuzzle(phase: .pictorial, unknown: unknown, coefficient: 1, leftConstant: left)) } }
        for unknown in 1...9 { for left in 1...9 { boards.append(BalancePuzzle(phase: .hybrid, unknown: unknown, coefficient: 1, leftConstant: left)) } }
        for coefficient in 1...3 { for unknown in 1...6 { for left in (coefficient == 1 ? 1 : 0)...6 {
            boards.append(BalancePuzzle(phase: .symbolic, unknown: unknown, coefficient: coefficient, leftConstant: left))
        } } }
        c.equal(boards.count, 25 + 81 + 120, "Every possible board")
        for board in boards {
            let optimal = board.optimalMoves
            c.check(solvable(within: optimal, coefficient: board.coefficient, left: board.leftConstant, right: board.rightConstant, maximum: board.maximum), "A solution of \(optimal) moves exists")
            c.check(!solvable(within: optimal - 1, coefficient: board.coefficient, left: board.leftConstant, right: board.rightConstant, maximum: board.maximum), "No solution is shorter than \(optimal) moves for \(board.coefficient) · \(board.unknown) + \(board.leftConstant)")
            c.check(optimal <= 4, "No board needs more than four moves")
        }

        c.equal(BalanceRules.stars(moves: 2, optimal: 2), 3, "Shortest solution: three stars")
        c.equal(BalanceRules.stars(moves: 1, optimal: 2), 3, "Fewer than expected still three")
        c.equal(BalanceRules.stars(moves: 4, optimal: 2), 2, "Two extra moves: two stars")
        c.equal(BalanceRules.stars(moves: 5, optimal: 2), 1, "Three extra moves: one star")
        c.equal(BalancePhase.allCases.map(\.rawValue), [1, 2, 3], "Phase identifiers")
        c.equal(BalancePhase.symbolic.title, "med tall og tegn", "Phase title")
    }

    static func checkRandomizedBalance(_ c: LogicChecker, rounds: Int, seed: UInt64) {
        for phase in BalancePhase.allCases {
            var generator = SeededGenerator(seed: seed &+ UInt64(phase.rawValue * 100))
            for _ in 0..<rounds {
                checkBalancePuzzle(c, BalancePuzzle.make(phase: phase, using: &generator))
            }
        }
        for _ in 0..<20 {
            checkBalancePuzzle(c, BalancePuzzle.make(phase: .symbolic))
        }
        func sample(seed: UInt64) -> [Int] {
            var generator = SeededGenerator(seed: seed)
            return BalancePhase.allCases.flatMap { phase -> [Int] in
                let puzzle = BalancePuzzle.make(phase: phase, using: &generator)
                return [puzzle.unknown, puzzle.coefficient, puzzle.leftConstant]
            }
        }
        c.equal(sample(seed: 3), sample(seed: 3), "Seeded balance puzzles are reproducible")
    }

    /// Follows the hints from the board as it is; returns the moves used, or nil if a hinted
    /// move was refused.
    private static func followHints(_ play: inout BalanceSession, _ c: LogicChecker) -> Int? {
        var used = 0
        while !play.isSolved, used < 10 {
            guard let move = play.nextMove else { return nil }
            let outcome: AnswerOutcome
            switch move {
            case .add(let value, let inverse): outcome = play.add(value: value, inverse: inverse)
            case .divide(let divisor): outcome = play.divide(by: divisor)
            }
            guard outcome == .progress || outcome == .solved else { return nil }
            used += 1
        }
        return play.isSolved ? used : nil
    }

    static func checkBalanceSession(_ c: LogicChecker) {
        // ? + 3 = 7 with pictures.
        var session = BalanceSession(puzzle: BalancePuzzle(phase: .pictorial, unknown: 4, coefficient: 1, leftConstant: 3))
        c.equal(session.right, 7, "Right side starts at 7")
        c.equal(session.leftCards.map(\.value), [2, 1], "Left shows 2 and 1")
        c.equal(session.rightCards.map(\.value), [5, 2], "Right shows 5 and 2")
        c.equal(session.leftCards.map(\.id), session.leftCards.map(\.id), "Cards keep their identity between reads")
        c.check(session.isBalanced, "Balanced at the start")
        c.equal(session.equation, "knoppen pluss 3 er 7", "Spoken equation")
        c.equal(session.symbols, "? + 3 = 7", "Symbols")
        c.equal(session.hint, "Legg minus 2 på begge sider.", "Hint: the first step of a shortest solution")
        c.equal(session.prompt, "Hva gjemmer seg i knoppen? Legg samme kort på begge sider til knoppen står alene.", "Picture prompt says what to do")
        c.equal(session.goal, "Legg samme kort på begge sider til knoppen står alene.", "The goal in words")
        c.check(session.availableDivisors.isEmpty, "No division rail with one hidden number")
        c.equal(session.add(value: 3, inverse: true), .ignored, "3 is not a card")
        c.equal(session.add(value: 5, inverse: true), .rejected, "Minus 5 would take more than the 3 beside the bud")
        c.equal(session.feedback, "Ved siden av knoppen er det bare 3. Prøv et mindre minuskort.", "Refusal names what is there")
        c.equal(session.moves, 0, "A refused card is not a move")
        let keptRight = session.rightCards.first { $0.value == 5 }!.id
        c.equal(session.add(value: 2, inverse: true), .progress, "Minus 2 on both sides")
        c.equal(session.leftCards.map(\.value), [1], "The 2 beside the bud cancelled")
        c.equal(session.rightCards.map(\.value), [5], "The 2 on the right cancelled")
        c.equal(session.rightCards.first?.id, keptRight, "Untouched cards keep their identity")
        c.equal(session.lastEffect?.takenLeft.map(\.value), [2], "The cancelled card is reported for the animation")
        c.check(session.isBalanced, "Still balanced")
        c.equal(session.feedback, "Du la minus 2 på begge sider. 2 og minus 2 ble null.", "Move feedback")
        c.equal(session.moves, 1, "One move")
        c.equal(session.add(value: 1, inverse: true), .solved, "Minus 1 solves")
        c.equal(session.feedback, "Knoppen åpnet seg: tallet er 4! Du brukte 2 trekk.", "Solved feedback")
        c.equal(session.stars, 3, "Shortest solution earns three stars")
        c.equal(session.right, 4, "Right side shows the hidden number")
        c.equal(session.add(value: 1, inverse: true), .ignored, "Locked after solving")
        c.equal(session.hint, "Knoppen åpnet seg: tallet er 4! Du brukte 2 trekk.", "Hint after solving")

        // A plus card goes on the left and its mirror on the right.
        var mirror = BalanceSession(puzzle: BalancePuzzle(phase: .hybrid, unknown: 4, coefficient: 1, leftConstant: 9))
        c.equal(mirror.hint, "Legg pluss 1 på begge sider.", "Plus 1, then minus 10 is the shortest way for ? + 9 = 13")
        let before = Set(mirror.rightCards.map(\.id))
        c.equal(mirror.add(value: 1, inverse: false), .progress, "Plus 1")
        c.check(before.isSubset(of: Set(mirror.rightCards.map(\.id))), "Cards already there stay")
        c.equal(mirror.lastEffect?.rightCard?.value, 1, "The mirror has the same value")
        c.check(mirror.lastEffect?.rightCard?.id != mirror.lastEffect?.leftCard?.id, "The mirror is a card of its own")
        c.check(mirror.rightCards.contains { $0.id == mirror.lastEffect?.rightCard?.id }, "The mirror lies on the right side")
        c.equal(mirror.feedback, "Du la pluss 1 på begge sider.", "Plus feedback")
        c.equal(mirror.hint, "Legg minus 10 på begge sider.", "Then minus 10")
        c.equal(mirror.add(value: 10, inverse: true), .solved, "Minus 10 solves")
        c.equal(mirror.moves, 2, "Two moves")
        c.equal(mirror.stars, 3, "Shortest")

        // Taking part of a card: the card is changed into smaller ones first.
        var change = BalanceSession(puzzle: BalancePuzzle(phase: .hybrid, unknown: 4, coefficient: 1, leftConstant: 5))
        c.equal(change.leftCards.map(\.value), [5], "Left shows a 5")
        c.equal(change.add(value: 2, inverse: true), .progress, "Minus 2")
        c.equal(change.leftCards.map(\.value).sorted(), [1, 2], "5 became 2 and 1 beside the bud")
        c.equal(change.left, 3, "3 left")
        c.equal(change.right, 7, "7 on the right")
        c.equal(change.feedback, "Du la minus 2 på begge sider. 5 ble 2, 2 og 1. 2 og minus 2 ble null.", "Change feedback")
        c.check(change.leftCards.allSatisfy { !$0.isInverse } && change.rightCards.allSatisfy { !$0.isInverse }, "Only positive cards stay on the board")

        // Change-making always tells what the child sees.
        var partial = BalanceSession(puzzle: BalancePuzzle(phase: .pictorial, unknown: 2, coefficient: 1, leftConstant: 1))
        partial.add(value: 5, inverse: false)
        c.equal(partial.leftCards.map(\.value), [1, 5], "1 and 5 beside the bud")
        c.equal(partial.add(value: 2, inverse: true), .progress, "Minus 2")
        c.equal(partial.leftCards.map(\.value).sorted(), [1, 1, 2], "The 1 stays, the 5 became 2, 2 and 1, one 2 went")
        c.equal(partial.feedback, "Du la minus 2 på begge sider. 5 ble 2, 2 og 1. 2 og minus 2 ble null.", "The sentence matches the board")
        var ten = BalanceSession(puzzle: BalancePuzzle(phase: .hybrid, unknown: 1, coefficient: 1, leftConstant: 2))
        ten.add(value: 10, inverse: false)
        c.equal(ten.add(value: 5, inverse: true), .progress, "Minus 5 from 2 and 10")
        c.equal(ten.leftCards.map(\.value).sorted(), [2, 5], "The 10 became 5 and 5, one 5 went")
        c.equal(ten.feedback, "Du la minus 5 på begge sider. 10 ble 5 og 5. 5 og minus 5 ble null.", "Only card values are named")
        c.check(ten.isBalanced, "Balanced")
        var wholeCards = BalanceSession(puzzle: BalancePuzzle(phase: .pictorial, unknown: 2, coefficient: 1, leftConstant: 1))
        wholeCards.add(value: 1, inverse: false)
        wholeCards.add(value: 10, inverse: false)
        c.equal(wholeCards.add(value: 2, inverse: true), .progress, "Minus 2 from 1, 1 and 10")
        c.equal(wholeCards.leftCards.map(\.value), [10], "The two ones went, the 10 was not broken")
        c.equal(wholeCards.feedback, "Du la minus 2 på begge sider. 2 og minus 2 ble null.", "No change to tell")
        var twos = BalanceSession(puzzle: BalancePuzzle(phase: .hybrid, unknown: 1, coefficient: 1, leftConstant: 2))
        twos.add(value: 2, inverse: false)
        twos.add(value: 2, inverse: false)
        c.equal(twos.add(value: 5, inverse: true), .progress, "Minus 5 from three 2s")
        c.equal(twos.leftCards.map(\.value), [1], "Two 2s went and the third became 1 and 1")
        c.equal(twos.feedback, "Du la minus 5 på begge sider. 2 ble 1 og 1. 5 og minus 5 ble null.", "The last card's change is named")

        // No side keeps more than five cards: more are gathered into the fewest cards.
        var pile = BalanceSession(puzzle: BalancePuzzle(phase: .hybrid, unknown: 9, coefficient: 1, leftConstant: 1))
        for _ in 0..<4 { pile.add(value: 1, inverse: false) }
        c.equal(pile.leftCards.count, 5, "Five ones beside the bud stay as they are")
        c.equal(pile.add(value: 1, inverse: false), .progress, "A sixth one")
        c.check(pile.leftCards.count <= BalanceSession.maximumCardsPerSide && pile.rightCards.count <= BalanceSession.maximumCardsPerSide, "At most five cards per side")
        c.equal(pile.leftCards.map(\.value), [5, 1], "Six ones beside the bud were gathered into 5 and 1")
        c.check(pile.feedback?.hasSuffix(GameCopy.balanceGathered) == true, "Gathering is told")
        c.check(pile.isBalanced, "Gathering keeps the balance")

        // What the node's rating hears.
        c.equal(partial.challengeReports(for: .rejected), [AnswerOutcome](), "A refused move costs nothing")
        c.equal(partial.challengeReports(for: .progress), [AnswerOutcome.progress], "A move is a step")
        var rated = BalanceSession(puzzle: BalancePuzzle(phase: .pictorial, unknown: 2, coefficient: 1, leftConstant: 2))
        rated.add(value: 1, inverse: false)
        rated.add(value: 1, inverse: true)
        rated.add(value: 1, inverse: true)
        c.equal(rated.add(value: 1, inverse: true), .solved, "Solved in four moves where one was enough")
        c.equal(rated.stars, 1, "Three extra moves: one star")
        c.equal(rated.challengeReports(for: .solved), [.incorrect, .incorrect, .solved], "Two missing stars are two mistakes, then the solve")
        var node = ChallengeRun(taskCount: 4)
        for _ in 0..<4 { for report in [AnswerOutcome.incorrect, .solved] { node.record(report) } }
        c.equal(node.stars, 1, "Four boards with one missing star each give one star, like four tasks with a mistake each")

        // The board's maximum.
        var full = BalanceSession(puzzle: BalancePuzzle(phase: .hybrid, unknown: 9, coefficient: 1, leftConstant: 9))
        c.equal(full.add(value: 10, inverse: false), .rejected, "28 would pass the maximum of 25")
        c.equal(full.feedback, GameCopy.balanceTooFull, "Too-full feedback")
        c.equal(full.moves, 0, "Not a move")

        // 2 · ? + 3 = 11 with symbols.
        var division = BalanceSession(puzzle: BalancePuzzle(phase: .symbolic, unknown: 4, coefficient: 2, leftConstant: 3))
        c.equal(division.symbols, "2 · ? + 3 = 11", "Symbols with a coefficient")
        c.equal(division.equation, "2 knopper pluss 3 er 11", "Spoken with two hidden numbers")
        c.equal(division.prompt, "Hva gjemmer seg i knoppene? Hver knopp gjemmer det samme tallet. Legg samme kort på begge sider, eller del begge sidene likt, til én knopp står alene.", "Symbol prompt with two buds")
        c.equal(division.add(value: 5, inverse: true), .rejected, "Minus 5 is more than the 3 beside the buds")
        c.equal(division.feedback, "Ved siden av knoppene er det bare 3. Prøv et mindre minuskort.", "Refusal names the buds in the plural")
        c.equal(division.availableDivisors, [2], "The rail offers halves")
        c.equal(division.divide(by: 3), .ignored, "Thirds are not offered for two buds")
        c.equal(division.divide(by: 2), .rejected, "3 cannot be halved yet")
        c.equal(division.feedback, "3 kan ikke deles i 2 like deler. Legg kort på begge sider først.", "Refused division names the amount")
        c.equal(division.moves, 0, "A refused division is not a move")
        c.equal(followHints(&division, c), 3, "Two cards and a division")
        c.equal(division.coefficient, 1, "One hidden number")
        c.equal(division.right, 4, "The hidden number")
        c.equal(division.lastEffect?.divisor, 2, "Division reported")
        c.equal(division.stars, 3, "Shortest")
        c.equal(division.divide(by: 2), .ignored, "Locked after solving")

        // Halving first: 2 · ? + 4 = 10.
        var halves = BalanceSession(puzzle: BalancePuzzle(phase: .symbolic, unknown: 3, coefficient: 2, leftConstant: 4))
        c.equal(halves.hint, "Del begge sidene i 2 like deler.", "Halving first is the shortest way")
        c.equal(halves.divide(by: 2), .progress, "Halved")
        c.equal(halves.symbols, "? + 2 = 5", "Halved board")
        c.equal(halves.leftCards.map(\.value), [2], "New cards after the division")
        c.equal(halves.add(value: 2, inverse: true), .solved, "Then minus 2")
        c.equal(halves.stars, 3, "Two moves, three stars")

        var thirds = BalanceSession(puzzle: BalancePuzzle(phase: .symbolic, unknown: 5, coefficient: 3, leftConstant: 0))
        c.equal(thirds.availableDivisors, [3], "Three buds: thirds")
        c.equal(thirds.hint, "Del begge sidene i 3 like deler.", "Hint divides by three")
        c.equal(thirds.divide(by: 3), .solved, "Thirds solve 3 · ? = 15")
        c.equal(thirds.right, 5, "Hidden number")

        var slow = BalanceSession(puzzle: BalancePuzzle(phase: .hybrid, unknown: 6, coefficient: 1, leftConstant: 3))
        slow.add(value: 1, inverse: false)
        slow.add(value: 1, inverse: true)
        slow.add(value: 1, inverse: false)
        slow.add(value: 1, inverse: true)
        slow.add(value: 2, inverse: true)
        c.equal(slow.add(value: 1, inverse: true), .solved, "Solved after wandering")
        c.equal(slow.moves, 6, "Six moves")
        c.equal(slow.stars, 1, "Four extra moves: one star")

        // Random play at every phase: whatever happened before, the board stays honest and the
        // hints finish it in exactly the shortest number of moves from there.
        var generator = SeededGenerator(seed: 1357)
        let anyMove: [BalanceMove] = BalanceRules.cardValues.flatMap { [BalanceMove.add(value: $0, inverse: true), .add(value: $0, inverse: false)] } + [.divide(by: 2), .divide(by: 3)]
        for phase in BalancePhase.allCases {
            for _ in 0..<500 {
                let puzzle = BalancePuzzle.make(phase: phase, using: &generator)
                var play = BalanceSession(puzzle: puzzle)
                c.equal(followHints(&play, c), puzzle.optimalMoves, "Hints use the shortest solution")
                c.equal(play.stars, 3, "Shortest solution: three stars")
                c.equal(play.right, puzzle.unknown, "The right side ends as the hidden number")

                var wander = BalanceSession(puzzle: puzzle)
                for _ in 0..<Int.random(in: 0...6, using: &generator) {
                    guard !wander.isSolved else { break }
                    let movesBefore = wander.moves
                    let outcome: AnswerOutcome
                    switch anyMove.randomElement(using: &generator)! {
                    case .add(let value, let inverse): outcome = wander.add(value: value, inverse: inverse)
                    case .divide(let divisor): outcome = wander.divide(by: divisor)
                    }
                    c.equal(wander.moves, movesBefore + (outcome == .progress || outcome == .solved ? 1 : 0), "Only accepted moves count")
                    c.check(wander.isBalanced, "Every move keeps the balance")
                    c.check(wander.left >= 0 && wander.right <= puzzle.maximum, "Amounts stay between 0 and the maximum")
                    c.check(wander.leftCards.allSatisfy { !$0.isInverse } && wander.rightCards.allSatisfy { !$0.isInverse }, "Only positive cards rest on the board")
                    c.equal(Set(wander.leftCards.map(\.id)).count, wander.leftCards.count, "Card identities are unique")
                    c.check(wander.leftCards.count <= BalanceSession.maximumCardsPerSide && wander.rightCards.count <= BalanceSession.maximumCardsPerSide, "At most five cards per side")
                }
                if !wander.isSolved {
                    let expected = BalanceRules.shortestSolution(coefficient: wander.coefficient, left: wander.left, right: wander.right, maximum: puzzle.maximum)?.count
                    c.equal(followHints(&wander, c), expected, "From any board the hints take the shortest way")
                }
                c.check(wander.isSolved, "Every board can be finished")
            }
        }
    }

    static func checkBalanceCopy(_ c: LogicChecker) {
        c.equal(GameCopy.balanceSymbols(coefficient: 1, left: 0, right: 4), "? = 4", "Solved symbols")
        c.equal(GameCopy.balanceSymbols(coefficient: 3, left: 1, right: 13), "3 · ? + 1 = 13", "Coefficient")
        c.equal(GameCopy.balanceEquation(coefficient: 1, left: 0, right: 4), "knoppen er 4", "Solved sentence")
        c.equal(GameCopy.balancePrompt(coefficient: 1), "Hva gjemmer seg i knoppen? Legg samme kort på begge sider til knoppen står alene.", "Prompt with one bud")
        c.equal(GameCopy.balanceAdded(value: 5, inverse: true), "Du la minus 5 på begge sider.", "Added sentence")
        c.equal(GameCopy.balanceDivided(by: 2), "Begge sidene ble delt i 2 like deler.", "Division sentence")
        c.equal(GameCopy.balanceTooMuchAway(left: 0, coefficient: 1), "Det er ingenting å ta bort ved siden av knoppen.", "Nothing beside the bud")
        c.equal(GameCopy.balanceTooMuchAway(left: 0, coefficient: 3), "Det er ingenting å ta bort ved siden av knoppene.", "Nothing beside the buds")
        c.equal(GameCopy.balanceTooFull, "Så mye får ikke plass på vekten. Prøv et mindre kort.", "Too-full sentence names the rule")
        c.equal(GameCopy.balanceSolved(unknown: 3, moves: 1), "Knoppen åpnet seg: tallet er 3! Du brukte ett trekk.", "Singular move")
        c.equal(GameCopy.moves(1), "ett trekk", "A single move is written out, in the neuter")
        c.equal(GameCopy.moves(4), "4 trekk", "Moves")
    }

    // MARK: Sound cues

    /// The sound cues must stay quiet, short and clean: never above their peak (every peak at
    /// or below -22 dBFS), at most two seconds long, silent at both ends, without offset and
    /// reproducible. Every cue with a pitch must ring on the scale of the count notes and the
    /// music, the chime must be a bell that dies away without swelling again, and cues that may
    /// sound together must stay quiet as a sum. The gate keeps every cue silent while sound is
    /// off and thins out fast series, but lets counted stars through.
    static func checkSoundCues(_ c: LogicChecker) {
        for cue in SoundCue.allCases {
            // 0.0795 is -21.99 dBFS.
            c.check(cue.peak > 0 && cue.peak <= 0.0795, "\(cue.rawValue) peak \(cue.peak) must stay at or below -22 dBFS")
            c.check(cue.variants >= 1, "\(cue.rawValue) needs at least one variant")
            for variant in 0..<cue.variants {
                let samples = SoundRecipes.samples(for: cue, variant: variant)
                let label = "Sound cue \(cue.rawValue), variant \(variant)"
                c.check(!samples.isEmpty, "\(label) has samples")
                c.check(Double(samples.count) / SoundRecipes.sampleRate <= 2.0, "\(label) lasts at most two seconds")
                c.check(samples.allSatisfy { $0.isFinite }, "\(label) holds only finite samples")
                let loudest = samples.reduce(Float(0)) { max($0, abs($1)) }
                c.check(loudest <= cue.peak * 1.0001, "\(label) peak \(loudest) above \(cue.peak)")
                c.check(loudest >= cue.peak * 0.999, "\(label) peak \(loudest) below its target \(cue.peak)")
                c.check(abs(samples.first ?? 1) < 0.0005 && abs(samples.last ?? 1) < 0.0005,
                        "\(label) must start and end in silence")
                // The recipe itself must have died away before it ends (the last 10 ms at least
                // 26 dB below the peak); the short safety fade at the very end cannot hide a cut.
                let tail = samples.suffix(Int(SoundRecipes.sampleRate * 0.01))
                let tailPeak = tail.reduce(Float(0)) { max($0, abs($1)) }
                c.check(tailPeak <= loudest * 0.05, "\(label) is still sounding when it ends (\(tailPeak))")
                let mean = samples.reduce(Float(0), +) / Float(max(1, samples.count))
                c.check(abs(mean) <= cue.peak * 0.01, "\(label) has an offset of \(mean)")
                c.check(SoundRecipes.samples(for: cue, variant: variant) == samples, "\(label) must be reproducible")
            }
            if cue.variants > 1 {
                c.check(SoundRecipes.samples(for: cue, variant: 0) != SoundRecipes.samples(for: cue, variant: 1),
                        "\(cue.rawValue) variants must differ")
            }
        }
        checkCueTuning(c)
        checkChimeTimbre(c)
        checkChimeEnvelope(c)
        checkCueSums(c)
        var gate = SoundCueGate()
        c.check(!gate.allows(.tick, soundOn: false, at: 0), "No cue plays while sound is off")
        c.check(gate.allows(.tick, soundOn: true, at: 0), "The first tick plays")
        c.check(!gate.allows(.tick, soundOn: true, at: 0.01), "A second tick 10 ms later is thinned out")
        c.check(gate.allows(.chime, soundOn: true, at: 0.01), "Different cues do not block each other")
        c.check(gate.allows(.tick, soundOn: true, at: SoundCue.tick.minimumInterval + 0.001), "A tick after the interval plays")
        var quiet = SoundCueGate()
        _ = quiet.allows(.paper, soundOn: false, at: 0)
        c.check(quiet.allows(.paper, soundOn: true, at: 0.01), "A play refused while sound is off does not count as played")
        // Stars are counted one sixteenth note (0.17 s) apart, and a busy main thread may play
        // one of them late: the gate must let each one ring, also one that follows another after
        // only 0.13 s, and still thin out a faster series.
        var counted = SoundCueGate()
        for index in 0..<3 {
            c.check(counted.allows(.star, soundOn: true, at: 0.17 * Double(index)),
                    "Star \(index + 1) of three counted 0.17 s apart plays")
        }
        var delayed = SoundCueGate()
        _ = delayed.allows(.star, soundOn: true, at: 0)
        c.check(delayed.allows(.star, soundOn: true, at: 0.13), "A star 0.13 s after another plays")
        var hurried = SoundCueGate()
        _ = hurried.allows(.star, soundOn: true, at: 0)
        c.check(!hurried.allows(.star, soundOn: true, at: 0.10), "A star 0.10 s after another is thinned out")
        c.check(!hurried.allows(.star, soundOn: true, at: 0.119), "So is one just short of 0.12 s, the time from which a star rings again")
    }

    /// Every pitch a cue rings at is a tone of C D E G A, the one scale of the count notes and
    /// the music, and the rendered cue really peaks there: at least twice as strongly as a
    /// semitone to either side. Paper and applause are noise and name no pitch.
    private static func checkCueTuning(_ c: LogicChecker) {
        let expected: [SoundCue: [String]] = [
            .paper: [], .tick: ["A5", "A4", "C6", "C5", "D6", "D5", "E6", "E5"], .knock: ["D4"],
            .chime: ["E5", "G5", "C6"], .applause: [], .star: ["E6"],
        ]
        let semitone = pow(2.0, 1.0 / 12)
        for cue in SoundCue.allCases {
            let pitches = SoundRecipes.tonalFundamentals(for: cue)
            for pitch in pitches {
                c.check(cueScaleTone(pitch) != nil, "\(cue.rawValue) rings at \(pitch) Hz, which is no tone of the scale C D E G A")
                // The count notes and the music own the scale: a cue must be in tune by their rule as well.
                c.check(GardenScale.isScaleTone(pitch), "\(cue.rawValue) rings at \(pitch) Hz, which is no scale tone")
            }
            c.equal(pitches.map { cueScaleTone($0) ?? "none" }, expected[cue] ?? ["not stated"], "Tones of the cue \(cue.rawValue)")
            // The pitches are listed variant by variant: the tick's tone and body partial, four times.
            let perVariant = pitches.count / max(1, cue.variants)
            for variant in 0..<cue.variants {
                let samples = SoundRecipes.samples(for: cue, variant: variant)
                for pitch in pitches[(variant * perVariant)..<((variant + 1) * perVariant)] {
                    let level = cueLevel(samples, at: pitch)
                    let beside = max(cueLevel(samples, at: pitch / semitone), cueLevel(samples, at: pitch * semitone))
                    c.check(level >= 2 * beside,
                            "\(cue.rawValue), variant \(variant), must peak at \(pitch) Hz (level \(level), a semitone beside it \(beside))")
                }
            }
        }
    }

    /// The chime must not sound like a count. A wooden count note has a partial at twice its
    /// pitch; the bell has none there and one at 2.76 times its pitch instead. With
    /// `SoundRecipes.chimeIsBell` switched off the chime is the earlier mallet recipe, which has
    /// the wooden note's partials, and the relation is the other way round. The wooden note itself
    /// is measured at the chime's three pitches, ringing and short: it is what the bell must not be.
    private static func checkChimeTimbre(_ c: LogicChecker) {
        let chime = SoundRecipes.samples(for: .chime)
        for pitch in SoundRecipes.tonalFundamentals(for: .chime) {
            let harmonic = cueLevel(chime, at: 2 * pitch)
            let bellPartial = cueLevel(chime, at: 2.76 * pitch)
            if SoundRecipes.chimeIsBell {
                c.check(bellPartial >= 10 * harmonic,
                        "The bell chime at \(pitch) Hz needs its partial at 2.76 times the pitch (\(bellPartial)), not at twice (\(harmonic))")
            } else {
                c.check(harmonic >= 10 * bellPartial,
                        "The mallet chime at \(pitch) Hz needs its partial at twice the pitch (\(harmonic)), not at 2.76 times (\(bellPartial))")
            }
            // The count note of the same pitch (E5, G5 and C6 are the tones 12, 13 and 15 of the scale). Its recipe
            // does not follow the chime's lever, so it is measured either way and the number of checks stays the same.
            let tone = GardenScale.tones.first { abs(GardenScale.hertz($0) - pitch) < 0.01 }
            for short in [false, true] {
                let wood = tone.map { ToneRecipes.note(.wood, tone: $0, short: short) } ?? []
                let woodHarmonic = ToneRecipes.level(of: wood, at: 2 * pitch, sampleRate: GardenScale.sampleRate)
                let woodBellPartial = ToneRecipes.level(of: wood, at: 2.76 * pitch, sampleRate: GardenScale.sampleRate)
                c.check(tone != nil && woodHarmonic >= 10 * woodBellPartial,
                        "The \(short ? "short" : "ringing") wooden count note at \(pitch) Hz needs its partial at twice the pitch (\(woodHarmonic)), not at 2.76 times (\(woodBellPartial))")
            }
        }
    }

    /// Once its last note has been struck, the chime must only die away. A bell note shimmers
    /// because its two close partials drift in and out of step; if the weaker one is too strong,
    /// every note dips deep and comes back, and the chime grows louder again after it had begun
    /// to fade, at every solved task. The level is the mean power of a 25 ms window, measured at
    /// every position from the moment the last note has its full strength to the end: no window
    /// may lie more than 1.5 dB above any earlier one. The mallet chime behind
    /// `SoundRecipes.chimeIsBell` dies away evenly, so the rule holds for either recipe.
    private static func checkChimeEnvelope(_ c: LogicChecker) {
        let squares = SoundRecipes.samples(for: .chime).map { Double($0) * Double($0) }
        let rate = SoundRecipes.sampleRate
        let window = Int(rate * 0.025)
        // The last note is struck 0.15 s into the chime and has its full strength at most 6 ms
        // later (`chimeNotes` and the attacks of the two note recipes in SoundRecipes.swift).
        let first = Int(rate * 0.16)
        guard squares.count >= first + window else {
            c.check(false, "The chime is too short (\(squares.count) samples) to have a level after its last note")
            return
        }
        var energy = squares[first..<(first + window)].reduce(0, +)
        var quietest = Double.infinity
        var largestRise = -Double.infinity
        var riseTime = 0.0
        for start in first...(squares.count - window) {
            if start > first { energy += squares[start + window - 1] - squares[start - 1] }
            // Anything below -120 dBFS counts as silence, so the rounding of the running sum
            // in a silent stretch cannot pass for a level.
            let level = 10 * log10(max(energy / Double(window), 1e-12))
            if level - quietest > largestRise {
                largestRise = level - quietest
                riseTime = Double(start) / rate
            }
            quietest = min(quietest, level)
        }
        c.check(largestRise <= 1.5,
                "The chime swells again: \(largestRise) dB above an earlier level in the 25 ms from \(riseTime) s (at most 1.5 dB once its last note has been struck)")
    }

    /// Cues are never turned down under the voice or the music, so their sums are part of the
    /// level contract. Only two cues may meet by design: the applause with a star, and, when the
    /// completion card comes early under Reduce Motion, the chime with the applause. A star that
    /// is played late can also run into the next one, because the gate lets a star start before
    /// the one before it has ended: what is left of the earlier star by then must be so faint
    /// that the applause and both stars still stay inside the sum allowed for two cues.
    private static func checkCueSums(_ c: LogicChecker) {
        let together = Double(max(SoundCue.applause.peak + SoundCue.star.peak, SoundCue.chime.peak + SoundCue.applause.peak))
        c.check(together <= 0.120 + 0.000001, "Two cues that may meet peak at \(together) together, above 0.120")
        // The loudest sample of a star from the moment the gate allows the next one.
        let star = SoundRecipes.samples(for: .star)
        let nextStar = Int((SoundCue.star.minimumInterval * SoundRecipes.sampleRate).rounded())
        let leftOver = star.dropFirst(nextStar).reduce(Float(0)) { max($0, abs($1)) }
        let overlapping = Double(SoundCue.applause.peak + SoundCue.star.peak + leftOver)
        c.check(overlapping <= 0.120 + 0.000001,
                "The applause with two stars that overlap may peak at \(overlapping) together, above 0.120")
        // On top of two cues: one run of count notes and the music, each at most 0.0631 (-24 dBFS).
        // While the app speaks no count note starts and the music is turned down to 0.16.
        // The count notes' ceiling is that of one plan's buffer. For the 0.06 s in which a new plan replaces a
        // sounding one, the old plan fades while the new one plays: the two together reach about 0.07 in a slider
        // drag and about 0.09 where a strum cuts a count-along. Nothing here bounds that moment.
        let ceiling = 0.0631, ducked = 0.16
        c.check(ceiling + ceiling + together <= 0.2462 + 0.000001,
                "Music, count notes and cues together may peak at \(ceiling + ceiling + together), above 0.2462 (-12.2 dBFS)")
        c.check(ducked * ceiling + together <= 0.1301,
                "Under the voice, music and cues together may peak at \(ducked * ceiling + together), above 0.1301 (-17.7 dBFS)")
    }

    /// The name of the tone of the scale C D E G A (in every octave, C3 at 130.8128 Hz) that lies
    /// within two cents of `hertz`, or nil when there is none. The scale is written out here a
    /// second time, independently of `GardenScale`, whose own answer the tuning check asks for too.
    private static func cueScaleTone(_ hertz: Double) -> String? {
        guard hertz > 0 else { return nil }
        let semitones = 12 * log2(hertz / 130.8128)
        let nearest = semitones.rounded()
        guard abs(semitones - nearest) <= 0.02 else { return nil }
        let names = [0: "C", 2: "D", 4: "E", 7: "G", 9: "A"]
        guard let name = names[((Int(nearest) % 12) + 12) % 12] else { return nil }
        return "\(name)\(3 + Int((nearest / 12).rounded(.down)))"
    }

    /// How strongly a cue rings at `hertz`: the size of the sum of x[n] e^(-2 pi i hertz n / rate),
    /// one point of its spectrum.
    private static func cueLevel(_ samples: [Float], at hertz: Double) -> Double {
        let step = 2 * Double.pi * hertz / SoundRecipes.sampleRate
        var real = 0.0, imaginary = 0.0
        for index in samples.indices {
            let phase = step * Double(index)
            real += Double(samples[index]) * cos(phase)
            imaginary -= Double(samples[index]) * sin(phase)
        }
        return (real * real + imaginary * imaginary).squareRoot()
    }

    // MARK: Count notes

    // The scale, the recipes of the count voices, the note bank, the slider's gate, every builder of a tone
    // plan and the mixing of plans.

    /// The count notes must keep their promises. Every note is clean (unit peak, silent ends, no offset, nothing
    /// above 5 kHz) and the two count voices differ measurably at every place. Every plan sounds exactly the units
    /// the screen shows: a count-along covers every dot once, a strum counts on from its total and marks every
    /// crossing of ten, and a mixed plan never passes its ceiling.
    static func checkNumberTones(_ c: LogicChecker) {
        checkToneScale(c)
        checkCountNotes(c)
        let bank = ToneBank.render()
        checkToneBank(c, bank)
        checkToneGate(c)
        var sounds = Set<ToneSound>()
        checkCountAlongPlans(c, &sounds)
        checkStrumPlans(c, &sounds)
        checkBlockPlans(c, &sounds)
        checkBarAndBalancePlans(c, &sounds)
        checkPlanMixes(c, bank)
        // Whatever a builder produced, the bank can sound.
        c.check(sounds.count >= 47, "The builders produced only \(sounds.count) different sounds")
        for sound in sounds {
            c.check(!bank.samples(for: sound).isEmpty, "The bank holds no samples for \(sound)")
        }
    }

    // MARK: Count notes: the scale and the notes

    private static func checkToneScale(_ c: LogicChecker) {
        c.equal(GardenScale.sampleRate, 22_050, "Sample rate of the count notes")
        c.check(GardenScale.tones == 0...20, "The scale runs from tone 0 (C3) to tone 20 (C7)")
        let semitones = [0, 2, 4, 7, 9]
        let letters = ["C", "D", "E", "G", "A"]
        for tone in GardenScale.tones {
            let expected = 130.8128 * pow(2, Double(12 * (tone / 5) + semitones[tone % 5]) / 12)
            let hertz = GardenScale.hertz(tone)
            c.check(abs(hertz - expected) < 1e-9, "Tone \(tone) is \(hertz) Hz, expected \(expected)")
            c.check(GardenScale.isScaleTone(hertz), "Tone \(tone) (\(hertz) Hz) must be a scale tone")
            c.check(!GardenScale.isScaleTone(hertz * pow(2, 1.0 / 12)), "A semitone above tone \(tone) is no scale tone")
            c.check(!GardenScale.isScaleTone(hertz * pow(2, 0.03 / 12)), "Three cents above tone \(tone) is no scale tone")
            c.check(GardenScale.isScaleTone(hertz * pow(2, 0.015 / 12)), "One and a half cents above tone \(tone) still is a scale tone")
            c.equal(GardenScale.tone(named: "\(letters[tone % 5])\(3 + tone / 5)"), tone, "Tone named \(letters[tone % 5])\(3 + tone / 5)")
        }
        for (name, hertz) in [("C5", 523.251), ("E5", 659.255), ("G5", 783.991), ("C6", 1_046.502)] {
            c.check(abs(GardenScale.hertz(GardenScale.tone(named: name)) - hertz) < 0.01, "\(name) must be \(hertz) Hz")
        }
        c.equal(GardenScale.tone(named: "G5"), 13, "G5 is tone 13")
        for name in ["F5", "B4", "D7", "C2", "c5", "C", ""] {
            c.equal(GardenScale.tone(named: name), 0, "A name outside the scale (\"\(name)\") gives tone 0")
        }
        for hertz in [0.0, -440.0, 698.456, 493.883, 300.0, Double.nan, Double.infinity] {
            c.check(!GardenScale.isScaleTone(hertz), "\(hertz) Hz is no scale tone")
        }
        c.check(GardenScale.isScaleTone(65.4064) && GardenScale.isScaleTone(4_186.01), "The scale repeats in every octave")
        for dot in 0..<100 {
            c.equal(NumberTones.place(ofDot: dot), dot % 10 + 1, "Place of dot \(dot)")
            c.equal(NumberTones.tone(ofDot: dot), 10 + dot % 10, "Place note of dot \(dot)")
        }
        c.check(abs(NumberTones.eighth - 7_500.0 / 22_050.0) < 1e-12 && abs(NumberTones.sixteenth * 2 - NumberTones.eighth) < 1e-12,
                "An eighth is 7,500 frames and a sixteenth half of it")
        // The levels are levers that may be turned down, never up: no count note above its level of the level
        // contract, no mixed plan above -24 dBFS.
        let levels: [(String, Float, Float)] = [
            ("a unit note", NumberTones.unitLevel, 0.050), ("the ten note", NumberTones.tenLevel, 0.056),
            ("a note of the hundred chord", NumberTones.hundredLevel, 0.045), ("a note of the thousand chord", NumberTones.thousandLevel, 0.040),
            ("a bell note of the bud", NumberTones.bellLevel, 0.035), ("a mixed plan", TonePlan.ceiling, 0.0631),
        ]
        for (name, level, most) in levels {
            c.check(level > 0 && level <= most, "The level of \(name) is \(level); it must be at most \(most)")
        }
        c.check(GardenScale.tones.contains(NumberTones.tenTone), "The ten note must be a tone of the scale")
    }

    /// The loudest sample of a buffer.
    private static func tonePeak(_ samples: [Float]) -> Float {
        var loudest: Float = 0
        for sample in samples { loudest = max(loudest, abs(sample)) }
        return loudest
    }

    /// The root mean square of the samples between two times in seconds.
    private static func toneLevel(_ samples: [Float], from start: Double, to end: Double) -> Double {
        let first = min(samples.count, Int(start * GardenScale.sampleRate)), last = min(samples.count, Int(end * GardenScale.sampleRate))
        guard last > first else { return 0 }
        var sum = 0.0
        for sample in samples[first..<last] { sum += Double(sample) * Double(sample) }
        return (sum / Double(last - first)).squareRoot()
    }

    /// How far a note stands out at `pitch`: its level there over its level a whole tone above or below, whichever is larger.
    private static func tonePitchClarity(_ samples: [Float], at pitch: Double) -> Double {
        let wholeTone = pow(2.0, 2.0 / 12)
        let own = ToneRecipes.level(of: samples, at: pitch, sampleRate: GardenScale.sampleRate)
        let beside = max(ToneRecipes.level(of: samples, at: pitch * wholeTone, sampleRate: GardenScale.sampleRate),
                         ToneRecipes.level(of: samples, at: pitch / wholeTone, sampleRate: GardenScale.sampleRate))
        return beside > 0 ? own / beside : .infinity
    }

    /// What every count note must be, whatever its level: finite, silent at both ends, died away before it ends,
    /// without offset and without anything above 5 kHz.
    private static func checkCleanNote(_ c: LogicChecker, _ samples: [Float], _ label: String) {
        let peak = tonePeak(samples)
        c.check(!samples.isEmpty && samples.allSatisfy { $0.isFinite }, "\(label) holds only finite samples")
        c.check(samples.first == 0 && samples.last == 0, "\(label) must start and end in silence")
        let tail = tonePeak(Array(samples.suffix(Int(GardenScale.sampleRate * 0.01))))
        c.check(tail <= peak * 0.05, "\(label) is still sounding when it ends (\(tail) of \(peak))")
        // No click at the end: the fade has brought the last millisecond down to nothing, not only the last sample.
        let close = tonePeak(Array(samples.suffix(Int(GardenScale.sampleRate * 0.001))))
        c.check(close <= peak * 0.002, "\(label) ends with a step of \(close) (peak \(peak))")
        let mean = samples.reduce(Float(0), +) / Float(max(1, samples.count))
        c.check(abs(mean) <= peak * 0.01, "\(label) has an offset of \(mean)")
        let high = ToneRecipes.energyShare(samples, above: 5_000)
        c.check(high < 0.001, "\(label) has \(high * 100) % of its energy above 5 kHz")
    }

    private static func checkCountNotes(_ c: LogicChecker) {
        for tone in 10...19 {
            for short in [false, true] {
                let kind = short ? "short" : "ringing"
                let wood = ToneRecipes.note(.wood, tone: tone, short: short)
                let swell = ToneRecipes.note(.swell, tone: tone, short: short)
                for (voice, samples) in [(ToneVoice.wood, wood), (.swell, swell)] {
                    let label = "The \(kind) \(voice.rawValue) note at tone \(tone)"
                    checkCleanNote(c, samples, label)
                    c.check(abs(tonePeak(samples) - 1) < 1e-6, "\(label) must have unit peak")
                    c.check(ToneRecipes.note(voice, tone: tone, short: short) == samples, "\(label) must be reproducible")
                    c.check(short ? samples.count == 6_615 : samples.count > 12_000, "\(label) has \(samples.count) samples")
                    // A place is a pitch: the note is far stronger at its own scale tone than a whole tone beside it.
                    let clarity = tonePitchClarity(samples, at: GardenScale.hertz(tone))
                    c.check(clarity >= 5, "\(label) must sound its own pitch (\(clarity) times its neighbours)")
                }
                // The two count voices must be told apart: in how they begin, in when they are loudest and in how bright they are.
                c.check(ToneRecipes.onsetShare(wood) >= 0.20, "wood at tone \(tone) (\(kind)) must begin struck: onset share \(ToneRecipes.onsetShare(wood))")
                c.check(ToneRecipes.onsetShare(swell) <= 0.05, "swell at tone \(tone) (\(kind)) must begin softly: onset share \(ToneRecipes.onsetShare(swell))")
                c.check(ToneRecipes.peakTime(wood) <= 0.010, "wood at tone \(tone) (\(kind)) is loudest only after \(ToneRecipes.peakTime(wood)) s")
                c.check(ToneRecipes.peakTime(swell) >= 0.030, "swell at tone \(tone) (\(kind)) is loudest already after \(ToneRecipes.peakTime(swell)) s")
                c.check(ToneRecipes.brightness(swell) >= 1.5 * ToneRecipes.brightness(wood),
                        "swell at tone \(tone) (\(kind)) must be at least 1.5 times as bright as wood")
            }
        }
        // The short variant is the ringing note damped with a time constant of 0.07 s: from one window to another a
        // tenth of a second later it falls e^(-0.1 / 0.07) = 0.24 times as far as the ringing note does.
        for voice in [ToneVoice.wood, .swell] {
            for tone in 10...19 {
                let ringing = ToneRecipes.note(voice, tone: tone), short = ToneRecipes.note(voice, tone: tone, short: true)
                let fall = { (note: [Float]) in toneLevel(note, from: 0.16, to: 0.20) / toneLevel(note, from: 0.06, to: 0.10) }
                let damping = fall(short) / fall(ringing)
                c.check(damping >= 0.22 && damping <= 0.26, "The short \(voice.rawValue) note at tone \(tone) must be damped with 0.07 s (measured factor \(damping), expected 0.24)")
            }
        }
        let ten = ToneRecipes.note(.log, tone: NumberTones.tenTone)
        checkCleanNote(c, ten, "The ten note")
        // The ten note is a low note that is heard an octave up: its second partial is the strongest, and it stands
        // at its pitch, not beside it.
        let tenPitch = GardenScale.hertz(NumberTones.tenTone)
        let tenLevels = [1.0, 2.0, 1.5].map { ToneRecipes.level(of: ten, at: $0 * tenPitch, sampleRate: GardenScale.sampleRate) }
        c.check(tenLevels[1] > tenLevels[0] && tenLevels[0] > 10 * tenLevels[2] && tonePitchClarity(ten, at: tenPitch) >= 5,
                "The ten note must sound its tone with the second partial strongest (levels \(tenLevels))")
        // Its strike is a soft thump of noise, which leaves a trace above every partial of the note (the highest
        // lies below 1.6 kHz); a note made of partials alone leaves hundreds of times less there.
        let thump = ToneRecipes.energyShare(ten, above: 3_500)
        c.check(thump > 1e-6 && thump < 1e-3, "The ten note must begin with its soft thump (\(thump) of its energy above 3.5 kHz)")
        c.check(abs(tonePeak(ten) - 1) < 1e-6, "The ten note must have unit peak")
        c.check(ToneRecipes.note(.log, tone: NumberTones.tenTone) == ten, "The ten note must be reproducible")
        c.check(abs(Double(ten.count) / GardenScale.sampleRate - 1.26) < 0.001, "The ten note lasts 1.26 s")
        // A ten must carry on a small speaker: most of its energy lies above 300 Hz.
        let low = ToneRecipes.energyShare(ten, below: 300)
        c.check(low <= 0.35, "The ten note has \(low * 100) % of its energy below 300 Hz")
        for tone in [15, 17, 18, 20] {
            let bell = ToneRecipes.note(.bell, tone: tone)
            checkCleanNote(c, bell, "The bud's bell note at tone \(tone)")
            c.check(abs(tonePeak(bell) - 1) < 1e-6, "The bud's bell note at tone \(tone) must have unit peak")
            c.check(ToneRecipes.note(.bell, tone: tone) == bell, "The bud's bell note at tone \(tone) must be reproducible")
            c.check(tonePitchClarity(bell, at: GardenScale.hertz(tone)) >= 5, "The bud's bell note at tone \(tone) must sound its own pitch")
        }
        // The upper note of the hundred chord is a C4 on the same voice with every decay 1.6 times as long. No
        // function hands that one note out, so it is built here from the figures that `ToneRecipes` holds for the
        // `log` voice and its chords (partials 0.45, 1.00, 0.60 and 0.20 with decays 0.30, 0.24, 0.14 and 0.08 s, a
        // 4 ms attack, a fade over the last 15 %), without the thump of the strike, which holds less than a
        // thousandth of the note's energy.
        let stretch = 1.6, length = 4.2 * 0.30 * 1.6, pitch = GardenScale.hertz(5)
        var upper = [Float](repeating: 0, count: Int((length * GardenScale.sampleRate).rounded()))
        for index in upper.indices {
            let t = Double(index) / GardenScale.sampleRate
            var value = 0.0
            for (ratio, amplitude, decay) in [(1.0, 0.45, 0.30), (2.0, 1.00, 0.24), (3.0, 0.60, 0.14), (4.0, 0.20, 0.08)] {
                value += amplitude * exp(-t / (decay * stretch)) * sin(2 * .pi * ratio * pitch * t)
            }
            let attack = t >= 0.004 ? 1 : 0.5 - 0.5 * cos(.pi * t / 0.004)
            let left = (length - t) / (0.15 * length)
            upper[index] = Float(value * attack * (left >= 1 ? 1 : 0.5 - 0.5 * cos(.pi * max(0, left))))
        }
        let upperLow = ToneRecipes.energyShare(upper, below: 300)
        c.check(upperLow <= 0.35, "The upper note of the hundred chord has \(upperLow * 100) % of its energy below 300 Hz")
        // The measures themselves, on signals whose answers are known.
        let rate = GardenScale.sampleRate
        let lowTone = (0..<4_410).map { Float(sin(2 * Double.pi * 200 * Double($0) / rate)) }
        let highTone = (0..<4_410).map { Float(sin(2 * Double.pi * 6_000 * Double($0) / rate)) }
        c.check(ToneRecipes.energyShare(lowTone, below: 300) > 0.97 && ToneRecipes.energyShare(lowTone, above: 5_000) < 0.001,
                "A tone at 200 Hz lies below 300 Hz and not above 5 kHz")
        c.check(ToneRecipes.energyShare(highTone, above: 5_000) > 0.9 && ToneRecipes.energyShare(highTone, below: 300) < 0.001,
                "A tone at 6 kHz lies above 5 kHz and not below 300 Hz")
        c.check(ToneRecipes.brightness(highTone) > 100 * ToneRecipes.brightness(lowTone), "A high tone is brighter than a low one")
        c.check(abs(ToneRecipes.level(of: lowTone, at: 200, sampleRate: rate) - 2_205) < 1
                    && ToneRecipes.level(of: lowTone, at: 400, sampleRate: rate) < 1,
                "The level of a tone is half its length at its own frequency and nothing an octave above")
        var click = [Float](repeating: 0, count: 2_000)
        click[441] = -0.5
        c.check(abs(ToneRecipes.peakTime(click) - 0.02) < 1e-9, "The loudest sample of the test click lies at 20 ms")
        c.check(ToneRecipes.onsetShare(click) == 0 && ToneRecipes.onsetShare([]) == 0 && ToneRecipes.brightness([]) == 0,
                "A click after 15 ms has no onset share, and an empty signal no measure")
    }

    // MARK: Count notes: the bank and the gate

    private static func checkToneBank(_ c: LogicChecker, _ bank: ToneBank) {
        let again = ToneBank.render()
        var frames = 0
        for second in [false, true] {
            for tone in 10...19 {
                for short in [false, true] {
                    let sound = ToneSound.unit(tone: tone, second: second, short: short)
                    let samples = bank.samples(for: sound)
                    let note = ToneRecipes.note(second ? .swell : .wood, tone: tone, short: short)
                    c.check(samples == note.map { $0 * NumberTones.unitLevel }, "\(sound) is its voice's note at the unit level")
                    c.check(abs(tonePeak(samples) - NumberTones.unitLevel) < 1e-6, "\(sound) peaks at \(tonePeak(samples))")
                    c.check(again.samples(for: sound) == samples, "\(sound) must be the same in two banks")
                    frames += samples.count
                }
            }
        }
        for marker in [false, true] {
            let ten = bank.samples(for: .ten(marker: marker))
            c.check(ten == ToneRecipes.note(.log, tone: NumberTones.tenTone).map { $0 * NumberTones.tenLevel },
                    "The ten note (marker: \(marker)) is the log note at the ten level")
            c.check(abs(tonePeak(ten) - NumberTones.tenLevel) < 1e-6, "The ten note peaks at \(tonePeak(ten))")
            // A chord's notes each have their level; together they peak between one note's level and the sum.
            let hundred = bank.samples(for: .hundred(marker: marker))
            let thousand = bank.samples(for: .thousand(marker: marker))
            c.check(tonePeak(hundred) >= NumberTones.hundredLevel && tonePeak(hundred) <= 2 * NumberTones.hundredLevel,
                    "The hundred chord (two notes at 0.045) peaks at \(tonePeak(hundred))")
            c.check(tonePeak(thousand) >= NumberTones.thousandLevel && tonePeak(thousand) <= 4 * NumberTones.thousandLevel,
                    "The thousand chord (four notes at 0.040) peaks at \(tonePeak(thousand))")
            c.check(again.samples(for: .ten(marker: marker)) == ten && again.samples(for: .hundred(marker: marker)) == hundred
                        && again.samples(for: .thousand(marker: marker)) == thousand,
                    "The ten note and the chords must be the same in two banks")
        }
        let hundred = bank.samples(for: .hundred(marker: false)), thousand = bank.samples(for: .thousand(marker: false))
        checkCleanNote(c, hundred, "The hundred chord")
        checkCleanNote(c, thousand, "The thousand chord")
        c.check(abs(Double(hundred.count) / GardenScale.sampleRate - 2.016) < 0.001, "The hundred chord lasts 1.6 times a ten note")
        c.check(thousand.count - hundred.count == Int((3 * 0.045 * GardenScale.sampleRate).rounded()),
                "The thousand chord is rolled: its fourth note starts 0.135 s after its first")
        // It is rolled upwards: until the second note enters only the lowest sounds. Its strongest partial is the
        // second (C4), and the second partial of the top note (E5) is not there yet.
        let opening = Array(thousand.prefix(Int(0.045 * GardenScale.sampleRate)))
        let lowest = ToneRecipes.level(of: opening, at: 2 * GardenScale.hertz(0), sampleRate: GardenScale.sampleRate)
        let highest = ToneRecipes.level(of: opening, at: 2 * GardenScale.hertz(7), sampleRate: GardenScale.sampleRate)
        c.check(lowest > 5 * highest, "The thousand chord must be rolled from its lowest note up (\(lowest) against \(highest) in its first 0.045 s)")
        let chordLow = ToneRecipes.energyShare(hundred, below: 300)
        c.check(chordLow <= 0.35, "The hundred chord has \(chordLow * 100) % of its energy below 300 Hz")
        // The hundred chord is G3 and C4, the thousand chord C3, G3, C4 and E4: each chord stands at the pitches of
        // its own notes and not at those of other scale tones (A3 and D4 are no partial of any chord note).
        func chordLevel(_ chord: [Float], _ tone: Int) -> Double {
            ToneRecipes.level(of: chord, at: GardenScale.hertz(tone), sampleRate: GardenScale.sampleRate)
        }
        for (name, chord, notes, others) in [("hundred", hundred, [3, 5], [0, 4, 6, 7]), ("thousand", thousand, [0, 3, 5, 7], [4, 6])] {
            let weakest = notes.map { chordLevel(chord, $0) }.min() ?? 0
            let strongestOther = others.map { chordLevel(chord, $0) }.max() ?? 0
            c.check(weakest > 10 * strongestOther, "The \(name) chord must sound the tones \(notes) and no others (\(weakest) against \(strongestOther))")
        }
        for tone in [15, 17, 18, 20] {
            let bell = bank.samples(for: .bell(tone: tone))
            c.check(bell == ToneRecipes.note(.bell, tone: tone).map { $0 * NumberTones.bellLevel }, "The bud's bell at tone \(tone) is at the bell level")
            c.check(again.samples(for: .bell(tone: tone)) == bell, "The bud's bell at tone \(tone) must be the same in two banks")
            frames += bell.count
        }
        frames += bank.samples(for: .ten(marker: false)).count + hundred.count + thousand.count
        c.equal(bank.byteCount, frames * 4, "The bank's size is that of its 47 sounds")
        c.check(bank.byteCount <= 3_000_000, "The bank holds \(bank.byteCount) bytes, more than 3,000,000")
        c.check(bank.samples(for: .unit(tone: 9, second: false, short: false)).isEmpty
                    && bank.samples(for: .unit(tone: 20, second: true, short: true)).isEmpty
                    && bank.samples(for: .bell(tone: 16)).isEmpty,
                "A sound outside the count notes has no samples")
    }

    private static func checkToneGate(_ c: LogicChecker) {
        c.check(ToneGate.interval == 0.070 && ToneGate.quick == 0.25, "The gate thins below 0.070 s and shortens below 0.25 s")
        // A fast drag: thirty steps 0.02 s apart. Most are thinned away; none may come out as anything but a note or nothing.
        var drag = ToneGate()
        var notes = 0
        for index in 0..<30 {
            switch drag.verdict(at: 0.02 * Double(index)) {
            case .ring:
                notes += 1
                c.check(index == 0, "Only the first note of a fast drag rings (step \(index))")
            case .short:
                notes += 1
            case .thin:
                break
            }
        }
        c.check(notes >= 2 && notes <= 9, "Thirty steps 0.02 s apart gave \(notes) notes; at most nine may sound")
        var close = ToneGate()
        c.check(close.verdict(at: 5) == .ring, "The first step note rings")
        c.check(close.verdict(at: 5.10) == .short, "A step note 0.10 s after another is short")
        var apart = ToneGate()
        c.check(apart.verdict(at: 5) == .ring, "The first step note rings")
        c.check(apart.verdict(at: 5.30) == .ring, "A step note 0.30 s after another rings")
        var thinned = ToneGate()
        _ = thinned.verdict(at: 1)
        c.check(thinned.verdict(at: 1.05) == .thin, "A step note 0.05 s after another is thinned away")
        c.check(thinned.verdict(at: 1.08) == .short, "A thinned note does not count: 0.08 s after the last sounding note one sounds again")
        c.check(thinned.verdict(at: 0.5) == .ring, "A clock that was set back does not silence the gate")
    }

    // MARK: Count notes: count-alongs

    /// The first way in which `plan` fails to be the count-along of `tracks` in rows of `columns`, or nil when it
    /// is one. The rules are written out again here, independently of the builder. `lead` steps may come first;
    /// with `cards` every colour segment is a frame of its own (the cards of the balance).
    static func countAlongFault(_ plan: TonePlan, tracks: [CountTrack], columns: Int, lead: Int = 0, cards: Bool = false) -> String? {
        let eighth = NumberTones.eighth
        let pace = tracks.reduce(0) { $0 + $1.segments.reduce(0, +) }
        let counted = tracks.reduce(0) { $0 + max(0, $1.segments.reduce(0, +) - $1.startLit) }
        if plan.tracks != tracks { return "its tracks are not the tracks that were passed" }
        if plan.soundedUnits != counted || plan.visualUnits != counted {
            return "it sounds \(plan.soundedUnits) and shows \(plan.visualUnits) units, not \(counted)"
        }
        if plan.isStep { return "it is marked as a step note" }
        for (index, step) in plan.steps.enumerated() where abs(step.offset - Double(index) * eighth) > 1e-9 {
            return "step \(index) starts at \(step.offset), not on its eighth"
        }
        if abs(plan.duration - Double(plan.steps.count) * eighth) > 1e-9 { return "its duration is not steps x one eighth" }
        if plan.duration > Juice.countAlongCap { return "it lasts \(plan.duration) s, longer than the cap" }
        var next = lead
        for track in tracks {
            var segmentOfDot: [Int] = [], firstOfSegment: [Int] = []
            for (segment, size) in track.segments.enumerated() {
                firstOfSegment.append(segmentOfDot.count)
                segmentOfDot += [Int](repeating: segment, count: size)
            }
            let total = segmentOfDot.count
            guard track.startLit < total else { continue }
            func second(_ dot: Int) -> Bool { (segmentOfDot[dot] + (track.startsOnSecondVoice ? 1 : 0)) % 2 == 1 }
            var lit = track.startLit, closedTens = 0, wholeTens = 0
            var awaitsPickup = track.startLit > 0, awaitsTenStep = false
            while lit < total || awaitsTenStep || awaitsPickup {
                guard next < plan.steps.count else { return "track \(track.id) ends at dot \(lit) of \(total)" }
                let step = plan.steps[next]
                next += 1
                if step.track != track.id { return "a step of \(step.track) where \(track.id) is counted" }
                if step.events.contains(where: { $0.gain != 1 || $0.offset < step.offset - 1e-9 || $0.offset >= step.offset + eighth }) {
                    return "an event of the step at \(step.offset) lies outside its step or is not at full gain"
                }
                if awaitsPickup {
                    // Counting on: one note on the last dot already counted, which lights nothing.
                    awaitsPickup = false
                    let pickup = ToneSound.unit(tone: NumberTones.tone(ofDot: lit - 1), second: second(lit - 1), short: false)
                    if !step.pulse.isEmpty || step.lit != lit || step.ring != nil || step.events.map(\.sound) != [pickup] {
                        return "counting on from \(lit) does not begin with one pickup note that lights nothing"
                    }
                    continue
                }
                if awaitsTenStep {
                    // Up to ten the ten note is a step of its own, with the ring.
                    awaitsTenStep = false
                    if !step.pulse.isEmpty || step.lit != lit || step.ring != lit / 10 - 1 || step.events.map(\.sound) != [.ten(marker: true)] {
                        return "the ten note after dot \(lit) is not a step of its own with the ring"
                    }
                    closedTens += 1
                    continue
                }
                let pulse = step.pulse
                if pulse.isEmpty || pulse.lowerBound != lit || pulse.upperBound > total || step.lit != pulse.upperBound {
                    return "the step at \(step.offset) pulses \(pulse) and lights \(step.lit) after \(lit) dots"
                }
                let last = pulse.upperBound - 1
                lit = pulse.upperBound
                let mayBeWholeTen = pace > 40 && pulse.lowerBound % 10 == 0 && pulse.lowerBound + 10 <= total
                    && segmentOfDot[pulse.lowerBound] == segmentOfDot[pulse.lowerBound + 9]
                if mayBeWholeTen {
                    // Above 40 a whole ten of one colour is one ten note, which stands for its ten dots.
                    if pulse.count != 10 || step.ring != last / 10 || step.events.map(\.sound) != [.ten(marker: false)] {
                        return "the whole ten from dot \(pulse.lowerBound) is not one ten note with its ring"
                    }
                    wholeTens += 1
                    continue
                }
                // Otherwise: the dots of one drawn row that share a colour, as far as they go, one place note each.
                let origin = cards ? firstOfSegment[segmentOfDot[pulse.lowerBound]] : 0
                let rowEnd = origin + ((pulse.lowerBound - origin) / columns + 1) * columns - 1
                var expectedLast = pulse.lowerBound
                if pace > 10 {
                    while expectedLast + 1 < total, expectedLast + 1 <= rowEnd, (expectedLast + 1) % 10 != 0,
                          segmentOfDot[expectedLast + 1] == segmentOfDot[pulse.lowerBound] {
                        expectedLast += 1
                    }
                }
                if last != expectedLast { return "the run from dot \(pulse.lowerBound) ends at \(last), not at \(expectedLast)" }
                let spacing = pulse.count > 1 ? min(0.06, 0.25 / Double(pulse.count)) : 0
                for (index, dot) in pulse.enumerated() {
                    guard index < step.events.count else { return "dot \(dot) has no note" }
                    let event = step.events[index]
                    let note = ToneSound.unit(tone: NumberTones.tone(ofDot: dot), second: second(dot), short: dot < last)
                    if event.sound != note || abs(event.offset - step.offset - Double(index) * spacing) > 1e-9 {
                        return "dot \(dot) sounds \(event.sound) at \(event.offset)"
                    }
                }
                let closesTen = last % 10 == 9
                if closesTen && pace > 10 {
                    // The ten note follows a quarter of a second into the step, with the ring.
                    guard step.events.count == pulse.count + 1, let marker = step.events.last, marker.sound == .ten(marker: true),
                          abs(marker.offset - step.offset - 0.25) < 1e-9, step.ring == last / 10 else {
                        return "the ten that dot \(last) completes has no ten note with its ring"
                    }
                    closedTens += 1
                } else if step.events.count != pulse.count || step.ring != nil {
                    return "the step at \(step.offset) sounds or rings more than its dots"
                }
                awaitsTenStep = closesTen && pace <= 10
            }
            let tens = (track.startLit..<total).filter { $0 % 10 == 9 }.count
            if closedTens + wholeTens != tens || (pace <= 40 && wholeTens > 0) {
                return "track \(track.id) completes \(tens) tens but sounds \(closedTens) markers and \(wholeTens) whole tens"
            }
        }
        if next != plan.steps.count { return "it has \(plan.steps.count - next) steps too many" }
        return nil
    }

    private static func rememberSounds(_ plan: TonePlan, _ sounds: inout Set<ToneSound>) {
        for step in plan.steps {
            for event in step.events { sounds.insert(event.sound) }
        }
    }

    private static func checkCountAlongPlans(_ c: LogicChecker, _ sounds: inout Set<ToneSound>) {
        func verify(_ tracks: [CountTrack], _ columns: Int) {
            let plan = TonePlan.countAlong(tracks, columns: columns)
            let fault = countAlongFault(plan, tracks: tracks, columns: columns)
            c.check(fault == nil, "The count-along of \(tracks.map { "\($0.segments) from \($0.startLit)" }) in rows of \(columns): \(fault ?? "")")
            c.check(plan.steps.count <= 14, "The count-along of \(tracks.map(\.segments)) in rows of \(columns) has \(plan.steps.count) steps")
            rememberSounds(plan, &sounds)
        }
        // Rows of five for totals to 40, rows of ten for totals to 100: every total, every split into two colours,
        // every case of counting on and every pair of frames.
        for (columns, top) in [(5, 40), (10, 100)] {
            for total in 1...top {
                verify([CountTrack(id: "frame", segments: [total])], columns)
                for first in 1..<total {
                    verify([CountTrack(id: "frame", segments: [first, total - first])], columns)
                    verify([CountTrack(id: "frame", segments: [first, total - first], startLit: first)], columns)
                    verify([CountTrack(id: "left", segments: [first]),
                            CountTrack(id: "right", segments: [total - first], startsOnSecondVoice: true)], columns)
                }
            }
        }
        // Three to five colours, as the pieces of Bygg tallet give them.
        var generator = SeededGenerator(seed: 14_001)
        for (columns, top) in [(5, 40), (10, 100)] {
            for _ in 0..<1_000 {
                let total = Int.random(in: 3...top, using: &generator)
                let colours = Int.random(in: 3...min(5, total), using: &generator)
                let cuts = [0] + (1..<total).shuffled(using: &generator).prefix(colours - 1).sorted() + [total]
                verify([CountTrack(id: "frame", segments: zip(cuts, cuts.dropFirst()).map { $1 - $0 })], columns)
            }
        }
        // The pace and the grammar, on the cases a child meets first.
        let seven = TonePlan.countAlong([CountTrack(id: "frame", segments: [3, 4])], columns: 5)
        c.equal(seven.steps.count, 7, "3 + 4 is counted dot by dot")
        c.check(seven.steps.allSatisfy { $0.events.count == 1 } && seven.span == 6 * NumberTones.eighth, "Each of the seven dots has its own note")
        let ten = TonePlan.countAlong([CountTrack(id: "frame", segments: [10])], columns: 5)
        c.equal(ten.steps.count, 11, "A frame of ten takes ten dots and the ten note: eleven steps")
        c.check(ten.duration <= Juice.cellAfterCountCap, "A frame of ten (\(ten.duration) s) must still leave time for the guide's cell")
        let fourteen = TonePlan.countAlong([CountTrack(id: "frame", segments: [14])], columns: 5)
        c.equal(fourteen.steps.map(\.pulse), [0..<5, 5..<10, 10..<14], "14 is counted row by row")
        c.equal(fourteen.steps.map(\.ring), [nil, 0, nil], "The ring closes round the first ten of 14")
        let forty = TonePlan.countAlong([CountTrack(id: "frame", segments: [40])], columns: 5)
        c.equal(forty.eventCount, 44, "40 in rows of five: forty place notes and four ten notes")
        c.check(forty.eventCount > 40 && forty.steps.count == 8, "The count-along of 40 has more than 40 events in eight steps")
        let hundred = TonePlan.countAlong([CountTrack(id: "frame", segments: [60, 40])], columns: 10)
        c.check(hundred.steps.count == 10 && hundred.steps.allSatisfy { $0.events.map(\.sound) == [.ten(marker: false)] },
                "60 + 40 is counted in ten whole tens")
        // More colours than fit: segments are merged until the plan keeps the cap, and every dot is still counted once.
        let striped = [CountTrack(id: "frame", segments: [Int](repeating: 2, count: 20))]
        let merged = TonePlan.countAlong(striped, columns: 5)
        c.check(merged.duration <= Juice.countAlongCap && merged.tracks == striped && merged.soundedUnits == 40 && merged.visualUnits == 40,
                "Twenty colours of two dots are merged until the count keeps the cap")
        c.check(merged.steps.map(\.pulse).reduce(0..<0) { $0.upperBound == $1.lowerBound ? $0.lowerBound..<$1.upperBound : 0..<0 } == 0..<40,
                "A merged count still covers every dot once")
        // A segment below zero holds no dots, also when it is merged away.
        let odd = TonePlan.countAlong([CountTrack(id: "frame", segments: [Int](repeating: 2, count: 19) + [-2, 2])], columns: 5)
        c.check(odd.soundedUnits == 40 && odd.visualUnits == 40 && odd.duration <= Juice.countAlongCap, "A segment below zero counts as empty")
        // Nothing to count: no step, and no pickup without a count.
        for empty in [[CountTrack](), [CountTrack(id: "frame", segments: [])], [CountTrack(id: "frame", segments: [6], startLit: 6)]] {
            let plan = TonePlan.countAlong(empty, columns: 5)
            c.check(plan.steps.isEmpty && plan.soundedUnits == 0 && plan.visualUnits == 0 && plan.duration == 0, "A count of nothing has no step")
        }
        // The chooser's wave: silent, one whole ten per eighth, and nothing dimmed (every dot counts as lit throughout).
        for tens in 1...10 {
            let wave = TonePlan.tensWave(track: "start.level.5", tens: tens)
            c.equal(wave.steps.count, tens, "A wave of \(tens) tens has as many steps")
            c.check(wave.eventCount == 0 && wave.soundedUnits == 0 && wave.visualUnits == 0 && wave.span == 0, "A wave of \(tens) tens is silent and counts nothing")
            for (index, step) in wave.steps.enumerated() {
                c.check(abs(step.offset - Double(index) * NumberTones.eighth) < 1e-9 && step.track == "start.level.5"
                            && step.pulse == (index * 10)..<(index * 10 + 10) && step.ring == nil && step.events.isEmpty && step.lit == tens * 10,
                        "Step \(index) of a wave of \(tens) tens pulses one whole ten, an eighth after the last, without dimming, ring or sound")
            }
        }
        c.check(TonePlan.tensWave(track: "start.level.2", tens: 0).steps.isEmpty, "A wave of no tens has no step")
    }

    // MARK: Count notes: strums and step notes

    /// The sounds of `count` units added to a total of `base`, written out independently of the builder: place
    /// notes with the ten note after every tenth place, and from 20 units on one ten note for every whole ten.
    private static func expectedToneRun(base: Int, count: Int, second: Bool) -> [ToneSound] {
        var sounds: [ToneSound] = []
        var dot = base
        while dot < base + count {
            if count >= 20, dot % 10 == 0, dot + 10 <= base + count {
                sounds.append(.ten(marker: false))
                dot += 10
            } else {
                sounds.append(.unit(tone: 10 + dot % 10, second: second, short: true))
                if dot % 10 == 9 { sounds.append(.ten(marker: true)) }
                dot += 1
            }
        }
        return sounds
    }

    /// Whether the events are exactly these sounds, evenly `spacing` apart from `start`, each at `gain`.
    private static func toneEventsMatch(_ events: [ToneEvent], _ sounds: [ToneSound], from start: Double = 0, spacing: Double, gain: Float = 1) -> Bool {
        guard events.count == sounds.count else { return false }
        for (index, event) in events.enumerated() {
            if event.sound != sounds[index] || event.gain != gain || abs(event.offset - start - Double(index) * spacing) > 1e-9 { return false }
        }
        return true
    }

    /// The sounds with the last place note ringing.
    private static func withLastNoteRinging(_ sounds: [ToneSound]) -> [ToneSound] {
        var sounds = sounds
        for index in sounds.indices.reversed() {
            if case .unit(let tone, let second, _) = sounds[index] {
                sounds[index] = .unit(tone: tone, second: second, short: false)
                break
            }
        }
        return sounds
    }

    private static func expectedStrumSpacing(_ events: Int, within span: Double = 0.30) -> Double {
        events > 1 ? min(0.068, span / Double(events - 1)) : 0
    }

    private static func checkStrumPlans(_ c: LogicChecker, _ sounds: inout Set<ToneSound>) {
        for base in 0..<100 {
            for count in 1...(100 - base) {
                let expected = expectedToneRun(base: base, count: count, second: false)
                let crossings = (base + count) / 10 - base / 10
                let wholeTens = expected.filter { $0 == .ten(marker: false) }.count
                let markers = expected.filter { $0 == .ten(marker: true) }.count
                // The independent count of what must sound: every unit once, by itself or inside a whole ten.
                c.check(expected.count - wholeTens - markers + 10 * wholeTens == count && (count >= 20 ? wholeTens >= 1 : wholeTens == 0)
                            && markers + wholeTens == crossings,
                        "Adding \(count) to \(base) must sound \(count) units and close \(crossings) tens")
                let adding = TonePlan.strum(base: base, adding: count)
                let events = adding.steps.flatMap(\.events)
                c.check(toneEventsMatch(events, withLastNoteRinging(expected), spacing: expectedStrumSpacing(expected.count)),
                        "The strum of \(count) on \(base) must be its place notes, short but the last, with a ten note at every crossing and whole tens from 20 units on")
                c.check(adding.soundedUnits == count && adding.visualUnits == count && adding.eventCount == expected.count
                            && adding.span <= 0.30 + 1e-9 && !adding.isStep && adding.tracks.isEmpty,
                        "The strum of \(count) on \(base) sounds \(adding.soundedUnits) units over \(adding.span) s")
                c.check(abs(adding.span - Double(expected.count - 1) * expectedStrumSpacing(expected.count)) < 1e-9,
                        "The span of the strum of \(count) on \(base) is the time from its first onset to its last, not \(adding.span) s")
                // Taking away mirrors adding: the same notes backwards, all short, at gain 0.7.
                let removing = TonePlan.strum(base: base, removing: count)
                c.check(toneEventsMatch(removing.steps.flatMap(\.events), Array(expected.reversed()), spacing: expectedStrumSpacing(expected.count), gain: 0.7),
                        "Taking \(count) away down to \(base) must mirror adding them, short and at gain 0.7")
                c.check(removing.soundedUnits == count && removing.visualUnits == count && removing.span <= 0.30 + 1e-9 && !removing.isStep,
                        "Taking \(count) away down to \(base) sounds \(removing.soundedUnits) units")
                if count == 1 || count == 9 || count == 39 {
                    rememberSounds(adding, &sounds)
                    rememberSounds(removing, &sounds)
                }
            }
        }
        // The examples of the mapping: 3 on 4 continues at the fifth place (A, C', D'); 8 on 7 crosses the ten; 39 is
        // three tens and nine units.
        c.equal(TonePlan.strum(base: 4, adding: 3).steps.flatMap(\.events).map(\.sound),
                [.unit(tone: 14, second: false, short: true), .unit(tone: 15, second: false, short: true), .unit(tone: 16, second: false, short: false)],
                "A piece of 3 on a total of 4 continues at the fifth place")
        c.equal(TonePlan.strum(base: 7, adding: 8).steps.flatMap(\.events).map(\.sound)[3], .ten(marker: true),
                "A piece of 8 on a total of 7 sounds the ten note after the tenth place")
        let big = TonePlan.strum(base: 0, adding: 39).steps.flatMap(\.events).map(\.sound)
        c.check(big.count == 12 && big.prefix(3).allSatisfy { $0 == .ten(marker: false) }, "A piece of 39 is three ten notes and nine place notes")
        c.check(TonePlan.strum(base: 3, adding: 4, second: true).steps.flatMap(\.events).allSatisfy {
            if case .unit(_, let second, _) = $0.sound { return second } else { return false }
        }, "A strum on the second voice sounds only that voice")
        c.check(TonePlan.strum(base: 5, adding: 0).steps.isEmpty && TonePlan.strum(base: 5, removing: 0).steps.isEmpty
                    && TonePlan.strum(base: 5, adding: 0).visualUnits == 0, "A strum of nothing has no step")
        // Step notes: one unit, whatever the jump; the ten note exactly on reaching a multiple of ten upwards.
        for second in [false, true] {
            for amount in 0..<100 {
                let up = TonePlan.step(from: amount, to: amount + 1, second: second)
                var rising: [ToneSound] = [.unit(tone: 10 + amount % 10, second: second, short: false)]
                if (amount + 1) % 10 == 0 { rising.append(.ten(marker: true)) }
                c.check(toneEventsMatch(up.steps.flatMap(\.events), rising, spacing: 0.068),
                        "The step from \(amount) to \(amount + 1) sounds the place note of the dot that arrived, and the ten note at a full ten")
                let down = TonePlan.step(from: amount + 1, to: amount, second: second)
                c.check(toneEventsMatch(down.steps.flatMap(\.events), [.unit(tone: 10 + amount % 10, second: second, short: true)], spacing: 0, gain: 0.7),
                        "The step from \(amount + 1) to \(amount) sounds the short place note of the dot that left, at gain 0.7, and no ten note")
                for plan in [up, down] {
                    c.check(plan.isStep && plan.soundedUnits == 1 && plan.visualUnits == 1 && plan.tracks.isEmpty, "A step between \(amount) and \(amount + 1) is one unit and a step")
                    let short = plan.shortened
                    let before = plan.steps.flatMap(\.events), after = short.steps.flatMap(\.events)
                    let same = before.count == after.count && zip(before, after).allSatisfy { old, new in
                        guard old.offset == new.offset, old.gain == new.gain else { return false }
                        if case .unit(let tone, let voice, _) = old.sound { return new.sound == .unit(tone: tone, second: voice, short: true) }
                        return old.sound == new.sound
                    }
                    c.check(same && short.isStep && short.visualUnits == 1 && short.soundedUnits == 1,
                            "The shortened step between \(amount) and \(amount + 1) has the same events as short notes")
                }
                if amount % 10 == 9 || amount == 3 {
                    rememberSounds(up, &sounds)
                    rememberSounds(down, &sounds)
                    rememberSounds(up.shortened, &sounds)
                }
            }
        }
        c.equal(TonePlan.step(from: 3, to: 7).steps.flatMap(\.events).map(\.sound), [.unit(tone: 16, second: false, short: false)],
                "A jump of several steps sounds only its last unit")
        c.equal(TonePlan.step(from: 17, to: 12).steps.flatMap(\.events).map(\.sound), [.unit(tone: 12, second: false, short: true)],
                "A jump downwards sounds only the last dot that left")
        let still = TonePlan.step(from: 6, to: 6)
        c.check(still.steps.isEmpty && still.isStep && still.visualUnits == 0, "A step that moves nothing sounds nothing")
    }

    // MARK: Count notes: place value and the garden

    /// How many of each kind of sound a plan holds: unit notes, ten notes, hundred and thousand chords that stand
    /// for their value, and markers.
    private static func toneSoundCounts(_ plan: TonePlan) -> (units: Int, tens: Int, hundreds: Int, thousands: Int, markers: Int) {
        var counts = (units: 0, tens: 0, hundreds: 0, thousands: 0, markers: 0)
        for step in plan.steps {
            for event in step.events {
                switch event.sound {
                case .unit: counts.units += 1
                case .ten(let marker): if marker { counts.markers += 1 } else { counts.tens += 1 }
                case .hundred(let marker): if marker { counts.markers += 1 } else { counts.hundreds += 1 }
                case .thousand(let marker): if marker { counts.markers += 1 } else { counts.thousands += 1 }
                case .bell: break
                }
            }
        }
        return counts
    }

    /// The first way in which the steps of a place-by-place count are wrong, or nil: an eighth apart, every item
    /// of every track covered once and in order, one to a step up to 12 items, two up to 24, three beyond, and more
    /// only where three would not keep the count inside the cap (a pile larger than a number's digits). `places`
    /// are the item counts place by place where several places share a track; by default every track is a place.
    private static func placeCountFault(_ plan: TonePlan, tracks: [(id: String, items: Int)], places: [Int]? = nil) -> String? {
        var next = 0
        let perStep = plan.steps.map(\.pulse.count).max() ?? 0
        let items = tracks.reduce(0) { $0 + $1.items }
        let piles = (places ?? tracks.map(\.items)).filter { $0 > 0 }
        var wanted = items <= 12 ? 1 : (items <= 24 ? 2 : 3)
        while wanted < items, Double(piles.reduce(0) { $0 + ($1 + wanted - 1) / wanted }) * NumberTones.eighth > Juice.countAlongCap { wanted += 1 }
        if perStep != wanted && items > 0 { return "\(perStep) items to a step for \(items) items, not \(wanted)" }
        if plan.duration > Juice.countAlongCap { return "it lasts \(plan.duration) s, longer than the cap" }
        for track in tracks where track.items > 0 {
            var lit = 0
            while lit < track.items {
                guard next < plan.steps.count else { return "\(track.id) ends at item \(lit)" }
                let step = plan.steps[next]
                if step.track != track.id || abs(step.offset - Double(next) * NumberTones.eighth) > 1e-9 { return "step \(next) is misplaced" }
                if step.pulse.lowerBound != lit || step.pulse.isEmpty || step.pulse.count > perStep || step.lit != step.pulse.upperBound || step.ring != nil {
                    return "step \(next) pulses \(step.pulse) after \(lit) items"
                }
                if step.events.contains(where: { $0.gain != 1 || $0.offset < step.offset - 1e-9 || $0.offset >= step.offset + NumberTones.eighth }) {
                    return "an event of step \(next) lies outside its step"
                }
                lit = step.pulse.upperBound
                next += 1
            }
            if lit != track.items { return "\(track.id) lights \(lit) of \(track.items) items" }
        }
        return next == plan.steps.count ? nil : "steps left over"
    }

    private static func checkBlockPlans(_ c: LogicChecker, _ sounds: inout Set<ToneSound>) {
        // Every number that the place-value island can show: the sounds are the digits, highest place first.
        var mostSteps = 0
        for number in 11...9_999 {
            let digits = [number / 1_000, (number / 100) % 10, (number / 10) % 10, number % 10]
            let plan = TonePlan.blocks(ones: digits[3], tens: digits[2], hundreds: digits[1], thousands: digits[0])
            let counts = toneSoundCounts(plan)
            c.check(counts.thousands == digits[0] && counts.hundreds == digits[1] && counts.tens == digits[2] && counts.units == digits[3] && counts.markers == 0,
                    "The blocks of \(number) must sound its digits")
            c.check(plan.soundedUnits == number && plan.visualUnits == number && plan.steps.count <= 14 && plan.duration <= Juice.countAlongCap,
                    "The blocks of \(number) sound \(plan.soundedUnits) in \(plan.steps.count) steps")
            let tracks = (0..<4).filter { digits[$0] > 0 }.map { (id: "place.column.\(3 - $0)", items: digits[$0]) }
            let fault = placeCountFault(plan, tracks: tracks)
            c.check(fault == nil && plan.tracks == tracks.map { CountTrack(id: $0.id, segments: [$0.items]) },
                    "The blocks of \(number) are counted column by column from the highest place: \(fault ?? "tracks")")
            mostSteps = max(mostSteps, plan.steps.count)
            if number == 9_876 || number == 347 { rememberSounds(plan, &sounds) }
        }
        c.equal(mostSteps, 14, "The longest count of blocks has fourteen steps")
        // A pile can hold more than a number's digits: a block that was broken leaves ten of the place below. Every
        // block is still counted once, and the count still keeps the cap, with more blocks to a step where needed.
        var fullestStep = 0
        for thousands in [0, 8] {
            for hundreds in [0, 9, 13, 19] {
                for tens in [0, 9, 14, 24, 34, 94] {
                    for ones in [0, 5, 10, 12, 19] where thousands + hundreds + tens + ones > 0 {
                        let plan = TonePlan.blocks(ones: ones, tens: tens, hundreds: hundreds, thousands: thousands)
                        let number = thousands * 1_000 + hundreds * 100 + tens * 10 + ones
                        let counts = toneSoundCounts(plan)
                        let piles = [thousands, hundreds, tens, ones]
                        c.check(counts.thousands == thousands && counts.hundreds == hundreds && counts.tens == tens && counts.units == ones
                                    && counts.markers == (ones >= 10 ? 1 : 0) && plan.soundedUnits == number && plan.visualUnits == number,
                                "The pile \(piles) must sound every block once: \(plan.soundedUnits) of \(number)")
                        let tracks = (0..<4).filter { piles[$0] > 0 }.map { (id: "place.column.\(3 - $0)", items: piles[$0]) }
                        let fault = placeCountFault(plan, tracks: tracks)
                        c.check(fault == nil && plan.steps.count <= 14 && plan.duration <= Juice.countAlongCap,
                                "The pile \(piles) is counted column by column inside the cap, in \(plan.steps.count) steps: \(fault ?? "")")
                        fullestStep = max(fullestStep, plan.steps.map(\.pulse.count).max() ?? 0)
                    }
                }
            }
        }
        c.check(fullestStep > 3, "The piles of this check must include one that needs more than three blocks to a step (\(fullestStep))")
        let ones = TonePlan.blocks(ones: 7, tens: 0, hundreds: 0, thousands: 0).steps.flatMap(\.events).map(\.sound)
        c.equal(ones, (0..<7).map { .unit(tone: 10 + $0, second: false, short: false) }, "Seven unit blocks are the first seven place notes, each ringing in its own step")
        // The home garden: the same count on one track, at most 13 steps for 0 to 999.
        for count in 0...999 {
            let digits = [count / 100, (count / 10) % 10, count % 10]
            let plan = TonePlan.total(hundreds: digits[0], tens: digits[1], ones: digits[2])
            let counts = toneSoundCounts(plan)
            c.check(counts.hundreds == digits[0] && counts.tens == digits[1] && counts.units == digits[2] && counts.thousands == 0 && counts.markers == 0,
                    "A garden of \(count) must sound its plants")
            c.check(plan.soundedUnits == count && plan.visualUnits == count && plan.steps.count <= 13, "A garden of \(count) sounds \(plan.soundedUnits) in \(plan.steps.count) steps")
            let plants = digits.reduce(0, +)
            let fault = placeCountFault(plan, tracks: [(id: "home.garden", items: plants)], places: digits)
            c.check(fault == nil && plan.tracks == (plants > 0 ? [CountTrack(id: "home.garden", segments: digits.filter { $0 > 0 })] : []),
                    "A garden of \(count) is counted plant by plant on one track: \(fault ?? "tracks")")
        }
        // One block added: its own sound, then the sound of every carry a tenth of a second apart.
        for power in 0...3 {
            let value = [1, 10, 100, 1_000][power]
            let own: [ToneSound] = [.unit(tone: 10, second: false, short: false), .ten(marker: false), .hundred(marker: false), .thousand(marker: false)]
            let carried: [ToneSound] = [.ten(marker: true), .ten(marker: true), .hundred(marker: true), .thousand(marker: true)]
            for count in 1...10 {
                for carries in 0...3 {
                    let plan = TonePlan.blockAdded(power: power, countAfter: count, carries: carries)
                    var expected = [power == 0 ? ToneSound.unit(tone: 9 + count, second: false, short: false) : own[power]]
                    for carry in 1...3 where carry <= carries && power + carry <= 3 { expected.append(carried[power + carry]) }
                    c.check(toneEventsMatch(plan.steps.flatMap(\.events), expected, spacing: 0.10),
                            "Block \(count) of place \(power) with \(carries) carries sounds itself and each carry 0.10 s later")
                    c.check(plan.soundedUnits == value && plan.visualUnits == value && plan.span <= 0.30 + 1e-9 && !plan.isStep,
                            "Block \(count) of place \(power) with \(carries) carries is \(value) units")
                    rememberSounds(plan, &sounds)
                }
            }
            for count in 1...12 {
                let plan = TonePlan.blockRemoved(power: power, countBefore: count)
                let expected = power == 0 ? ToneSound.unit(tone: 10 + (count - 1) % 10, second: false, short: true) : own[power]
                c.check(toneEventsMatch(plan.steps.flatMap(\.events), [expected], spacing: 0, gain: 0.7) && plan.soundedUnits == value && plan.visualUnits == value,
                        "Block \(count) of place \(power) taken away sounds itself once, at gain 0.7")
            }
        }
        c.equal(TonePlan.blockAdded(power: 0, countAfter: 10, carries: 1).steps.flatMap(\.events).map(\.sound),
                [.unit(tone: 19, second: false, short: false), .ten(marker: true)], "A tenth unit is the tenth place note, then the ten note")
        // A block broken: the big block as a marker at gain 0.6, then exactly ten sounds of the place below, falling.
        for power in 1...3 {
            let plan = TonePlan.borrow(from: power)
            let events = plan.steps.flatMap(\.events)
            let big: [ToneSound] = [.ten(marker: true), .hundred(marker: true), .thousand(marker: true)]
            let small: [ToneSound] = power == 1
                ? (0..<10).map { .unit(tone: 19 - $0, second: false, short: true) }
                : [ToneSound](repeating: power == 2 ? .ten(marker: false) : .hundred(marker: false), count: 10)
            c.check(events.count == 11 && events[0].sound == big[power - 1] && events[0].gain == 0.6 && events[0].offset == 0,
                    "Breaking a block of place \(power) begins with its own sound as a marker at gain 0.6")
            c.check(toneEventsMatch(Array(events.dropFirst()), small, from: 0.03, spacing: 0.03, gain: 0.7),
                    "Breaking a block of place \(power) sounds exactly ten of the place below, 0.03 s apart")
            let value = [10, 100, 1_000][power - 1]
            c.check(plan.soundedUnits == value && plan.visualUnits == value && plan.span <= 0.30 + 1e-9, "Breaking a block of place \(power) is \(value) units")
            rememberSounds(plan, &sounds)
        }
        c.check(TonePlan.borrow(from: 0).steps.isEmpty && TonePlan.blockAdded(power: 4, countAfter: 1, carries: 0).steps.isEmpty
                    && TonePlan.blockRemoved(power: -1, countBefore: 1).steps.isEmpty, "A place that does not exist sounds nothing")
    }

    // MARK: Count notes: bars and the balance

    private static func checkBarAndBalancePlans(_ c: LogicChecker, _ sounds: inout Set<ToneSound>) {
        // Two bars joined: one run from place 1 to the sum, the target on voice 1, the moved bar on voice 2.
        for target in 1...9 {
            for moved in 1...(10 - target) {
                let plan = TonePlan.barsJoined(target: target, moved: moved)
                var expected: [ToneSound] = (0..<(target + moved)).map { .unit(tone: 10 + $0, second: $0 >= target, short: $0 < target + moved - 1) }
                if target + moved == 10 { expected.append(.ten(marker: true)) }
                c.check(toneEventsMatch(plan.steps.flatMap(\.events), expected, spacing: expectedStrumSpacing(expected.count)),
                        "\(target) and \(moved) joined run from place 1 to \(target + moved) in two voices, and a ten ends on the ten note")
                c.check(plan.soundedUnits == target + moved && plan.visualUnits == target + moved && plan.span <= 0.30 + 1e-9,
                        "\(target) and \(moved) joined are \(target + moved) units")
                rememberSounds(plan, &sounds)
            }
        }
        // A bar cut: the lower part on voice 1, a sixteenth of rest, the upper part from its own place 1 on voice 2.
        for bottom in 1...9 {
            for top in 1...(10 - bottom) {
                let plan = TonePlan.barCut(bottom: bottom, top: top)
                let spacing = bottom + top > 2 ? min(0.068, (0.30 - NumberTones.sixteenth) / Double(bottom + top - 2)) : 0
                let lower: [ToneSound] = (0..<bottom).map { .unit(tone: 10 + $0, second: false, short: true) }
                let upper: [ToneSound] = (0..<top).map { .unit(tone: 10 + $0, second: true, short: $0 < top - 1) }
                let events = plan.steps.flatMap(\.events)
                let breath = Double(bottom - 1) * spacing + NumberTones.sixteenth
                c.check(events.count == bottom + top && toneEventsMatch(Array(events.prefix(bottom)), lower, spacing: spacing)
                            && toneEventsMatch(Array(events.suffix(top)), upper, from: breath, spacing: spacing),
                        "\(bottom + top) cut into \(bottom) and \(top) sounds its two parts with a sixteenth of rest between")
                c.check(plan.soundedUnits == bottom + top && plan.visualUnits == bottom + top && plan.span <= 0.30 + 1e-9 && plan.steps.count == 2,
                        "\(bottom + top) cut into \(bottom) and \(top) is \(bottom + top) units within a strum's span")
                rememberSounds(plan, &sounds)
                // The two parts counted after a solved cut: voice 1, then voice 2, one step per bar.
                let parts = TonePlan.bars([bottom, top], track: "bar.shelf")
                let first: [ToneSound] = (0..<bottom).map { .unit(tone: 10 + $0, second: false, short: $0 < bottom - 1) }
                c.check(parts.steps.count == 2 && parts.steps.map(\.track) == ["bar.shelf", "bar.shelf"]
                            && toneEventsMatch(parts.steps[0].events, first, spacing: bottom > 1 ? min(0.06, 0.25 / Double(bottom)) : 0)
                            && toneEventsMatch(parts.steps[1].events, upper, from: NumberTones.eighth, spacing: top > 1 ? min(0.06, 0.25 / Double(top)) : 0),
                        "The parts \(bottom) and \(top) are counted one bar per step, voice 1 and then voice 2")
                c.check(parts.soundedUnits == bottom + top && parts.visualUnits == bottom + top && parts.steps.map(\.pulse) == [0..<1, 1..<2]
                            && parts.steps.map(\.lit) == [1, 2] && parts.tracks == [CountTrack(id: "bar.shelf", segments: [1, 1])],
                        "The parts \(bottom) and \(top) light one bar per step")
            }
        }
        // A built total: every tens rod is a ready-made ten, then the unit bar's run.
        for total in 2...20 {
            let values = [Int](repeating: 10, count: total / 10) + (total % 10 > 0 ? [total % 10] : [])
            let plan = TonePlan.bars(values, track: "bar.zone")
            var fine = plan.steps.count == values.count && plan.tracks == [CountTrack(id: "bar.zone", segments: [Int](repeating: 1, count: values.count))]
            for (index, step) in plan.steps.enumerated() where fine {
                let offset = Double(index) * NumberTones.eighth
                let units = values[index] % 10
                let expected: [ToneSound] = values[index] == 10
                    ? [.ten(marker: false)]
                    : (0..<units).map { .unit(tone: 10 + $0, second: false, short: $0 < units - 1) }
                fine = step.track == "bar.zone" && abs(step.offset - offset) < 1e-9 && step.pulse == index..<(index + 1) && step.lit == index + 1 && step.ring == nil
                    && toneEventsMatch(step.events, expected, from: offset, spacing: expected.count > 1 ? min(0.06, 0.25 / Double(expected.count)) : 0)
            }
            c.check(fine, "A built \(total) is counted as its tens rods, one ten note each, and its unit bar")
            c.check(plan.soundedUnits == total && plan.visualUnits == total && plan.duration <= Juice.countAlongCap, "A built \(total) is \(total) units")
            rememberSounds(plan, &sounds)
        }
        c.check(TonePlan.bars([], track: "bar.zone").steps.isEmpty && TonePlan.bars([0, -3], track: "bar.zone").tracks.isEmpty, "No bars: no step")
        // A plus card: its run on voice 1 and the same notes on voice 2 one sixteenth later.
        for value in 1...10 {
            let plan = TonePlan.card(value)
            var run: [ToneSound] = (0..<value).map { .unit(tone: 10 + $0, second: false, short: $0 < value - 1) }
            if value == 10 { run.append(.ten(marker: true)) }
            let echo = run.map { sound -> ToneSound in
                if case .unit(let tone, _, let short) = sound { return .unit(tone: tone, second: true, short: short) }
                return sound
            }
            let spacing = run.count > 1 ? min(0.068, (0.30 - NumberTones.sixteenth) / Double(run.count - 1)) : 0
            let events = plan.steps.flatMap(\.events)
            c.check(events.count == 2 * run.count && toneEventsMatch(Array(events.prefix(run.count)), run, spacing: spacing)
                        && toneEventsMatch(Array(events.suffix(run.count)), echo, from: NumberTones.sixteenth, spacing: spacing),
                    "A card of \(value) is its run on voice 1 and the same notes on voice 2 one sixteenth later")
            c.check(plan.soundedUnits == 2 * value && plan.visualUnits == 2 * value && plan.span <= 0.30 + 1e-9, "A card of \(value) is \(2 * value) units, one card on each side")
            rememberSounds(plan, &sounds)
            // A minus card that meets its amount: up, the same notes down, then a rest. Nothing rings on.
            let cancel = TonePlan.cancel(value)
            let up: [ToneSound] = (0..<value).map { .unit(tone: 10 + $0, second: false, short: true) }
            let cancelSpacing = min(0.068, 0.30 / Double(2 * value - 1))
            let cancelled = cancel.steps.flatMap(\.events)
            c.check(cancelled.count == 2 * value && toneEventsMatch(Array(cancelled.prefix(value)), up, spacing: cancelSpacing)
                        && toneEventsMatch(Array(cancelled.suffix(value)), Array(up.reversed()), from: Double(value) * cancelSpacing, spacing: cancelSpacing, gain: 0.7),
                    "Cancelling \(value) is the amount up and the same notes down at gain 0.7, all short")
            let lastOnset = cancelled.map(\.offset).max() ?? 0
            c.check(cancel.steps.last?.events.isEmpty == true && lastOnset <= cancel.duration - NumberTones.sixteenth && cancel.span <= 0.30 + 1e-9,
                    "Cancelling \(value) ends in a rest: no event in its last sixteenth")
            c.check(cancel.soundedUnits == 2 * value && cancel.visualUnits == 2 * value, "Cancelling \(value) is \(2 * value) units")
            rememberSounds(cancel, &sounds)
        }
        c.check(TonePlan.card(0).steps.isEmpty && TonePlan.cancel(0).steps.isEmpty, "A card of nothing sounds nothing")
        // Equal parts: the run of one part exactly once per part, the voices alternating.
        for count in 2...3 {
            for part in 1...15 {
                let plan = TonePlan.equalParts(part: part, count: count)
                var expected: [ToneSound] = []
                for index in 0..<count { expected += expectedToneRun(base: 0, count: part, second: index % 2 == 1) }
                c.check(toneEventsMatch(plan.steps.flatMap(\.events), withLastNoteRinging(expected), spacing: expectedStrumSpacing(expected.count)) && plan.steps.count == count,
                        "\(count) equal parts of \(part) are the part's run exactly \(count) times, the voices alternating")
                c.check(plan.soundedUnits == part * count && plan.visualUnits == part * count && plan.span <= 0.30 + 1e-9,
                        "\(count) equal parts of \(part) are \(part * count) units")
                if part == 4 || part == 10 { rememberSounds(plan, &sounds) }
            }
        }
        // The bud: always four bell notes, never a count, then the cards' units on the right side. A side holds at
        // most five cards: every amount as the board lays it out, and a few other hands.
        var hands = (0...30).map { BalanceRules.cards(for: $0).map(\.value) }
        hands += [[1, 1, 1, 1, 1], [2, 2, 2, 2, 2], [5, 5], [1, 2, 5], [2, 5, 1, 1], [1, 10], [10, 1, 1], [5, 2, 5, 2, 5], [10, 10, 10, 5, 5]]
        for cards in hands {
            let plan = TonePlan.budOpened(cards: cards)
            let bells: [ToneSound] = [.bell(tone: 15), .bell(tone: 17), .bell(tone: 18), .bell(tone: 20)]
            let opening = plan.steps.first
            c.check(opening?.track == "balance.right" && opening?.pulse.isEmpty == true && opening?.lit == 0 && opening?.ring == nil
                        && toneEventsMatch(opening?.events ?? [], bells, spacing: 0.09),
                    "The bud of \(cards) opens with its four bell notes, 0.09 s apart, which light nothing")
            let fault = countAlongFault(plan, tracks: [CountTrack(id: "balance.right", segments: cards)], columns: 5, lead: 1, cards: true)
            c.check(fault == nil, "The bud of \(cards) then counts the cards' units: \(fault ?? "")")
            rememberSounds(plan, &sounds)
        }
    }

    // MARK: Count notes: mixes

    /// A plan's notes added up from the bank, written out independently of `mixed(with:)`: each sound at its onset
    /// and gain, before any ceiling. A mix is at most 5.5 s long; what rings longer is closed by a raised-cosine
    /// fade over the last 0.15 s (the two figures that `TonePlan` holds privately as `longest` and `closingFade`).
    private static func toneReferenceMix(_ plan: TonePlan, _ bank: ToneBank) -> [Float] {
        let rate = GardenScale.sampleRate
        let limit = Int(5.5 * rate)
        var placed: [(start: Int, samples: [Float], gain: Float)] = []
        var length = 0
        for event in plan.steps.flatMap(\.events) where event.offset >= 0 && event.offset < 5.5 {
            let samples = bank.samples(for: event.sound)
            let start = Int((event.offset * rate).rounded())
            placed.append((start, samples, event.gain))
            length = max(length, start + samples.count)
        }
        var mix = [Float](repeating: 0, count: min(length, limit))
        mix.withUnsafeMutableBufferPointer { out in
            for note in placed {
                note.samples.withUnsafeBufferPointer { source in
                    var index = 0
                    while index < source.count, note.start + index < out.count {
                        out[note.start + index] += source[index] * note.gain
                        index += 1
                    }
                }
            }
            if length > limit {
                let fade = Int(0.15 * rate)
                var index = 0
                while index < fade {
                    out[out.count - 1 - index] *= Float(0.5 - 0.5 * cos(.pi * Double(index) / Double(fade)))
                    index += 1
                }
            }
        }
        return mix
    }

    private static func checkPlanMixes(_ c: LogicChecker, _ bank: ToneBank) {
        let pieces = CountTrack(id: "build.target", segments: [8, 6])
        var plans: [(String, TonePlan)] = [
            ("the strum of 3 on 4", .strum(base: 4, adding: 3)),
            ("the strum of 8 on 7", .strum(base: 7, adding: 8)),
            ("the strum of 19 on 1", .strum(base: 1, adding: 19)),
            ("the strum of 39", .strum(base: 0, adding: 39)),
            ("the strum of 100", .strum(base: 0, adding: 100)),
            ("8 taken away from 15", .strum(base: 7, removing: 8)),
            ("a strum on the second voice", .strum(base: 2, adding: 5, second: true)),
            ("a step note", .step(from: 3, to: 4)),
            ("a step to a full ten", .step(from: 9, to: 10)),
            ("a falling step", .step(from: 10, to: 9, second: true)),
            ("a short step", TonePlan.step(from: 5, to: 6).shortened),
            ("two bars joined to ten", .barsJoined(target: 3, moved: 7)),
            ("a bar cut", .barCut(bottom: 3, top: 4)),
            ("a built 14", .bars([10, 4], track: "bar.zone")),
            ("the parts of a cut", .bars([3, 4], track: "bar.shelf")),
            ("a unit block", .blockAdded(power: 0, countAfter: 4, carries: 0)),
            ("a carry", .blockAdded(power: 0, countAfter: 10, carries: 1)),
            ("a carry into the thousands", .blockAdded(power: 0, countAfter: 10, carries: 3)),
            ("a tile", .blockAdded(power: 2, countAfter: 3, carries: 0)),
            ("a cube", .blockAdded(power: 3, countAfter: 1, carries: 0)),
            ("a rod taken away", .blockRemoved(power: 1, countBefore: 4)),
            ("a ten broken", .borrow(from: 1)),
            ("a hundred broken", .borrow(from: 2)),
            ("a thousand broken", .borrow(from: 3)),
            ("the blocks of 347", .blocks(ones: 7, tens: 4, hundreds: 3, thousands: 0)),
            ("the blocks of 5700", .blocks(ones: 0, tens: 0, hundreds: 7, thousands: 5)),
            ("the blocks of 9999", .blocks(ones: 9, tens: 9, hundreds: 9, thousands: 9)),
            ("a card of 5", .card(5)),
            ("a card of 10", .card(10)),
            ("a cancelled 5", .cancel(5)),
            ("three equal parts of 8", .equalParts(part: 8, count: 3)),
            ("the bud of 7", .budOpened(cards: [5, 2])),
            ("a garden of 347", .total(hundreds: 3, tens: 4, ones: 7)),
            ("a garden of 999", .total(hundreds: 9, tens: 9, ones: 9)),
            ("the count of 3 + 4", .countAlong([CountTrack(id: "frame", segments: [3, 4])], columns: 5)),
            ("the count of 10", .countAlong([CountTrack(id: "frame", segments: [10])], columns: 5)),
            ("the count of 14", .countAlong([CountTrack(id: "frame", segments: [14])], columns: 5)),
            ("the count of 8 + 6", .countAlong([pieces], columns: 5)),
            ("the count of 40", .countAlong([CountTrack(id: "frame", segments: [40])], columns: 5)),
            ("the count of 60 + 40", .countAlong([CountTrack(id: "frame", segments: [60, 40])], columns: 10)),
            ("the count of 99", .countAlong([CountTrack(id: "frame", segments: [99])], columns: 10)),
            ("counting on from 13 by 7", .countAlong([CountTrack(id: "pair.frame", segments: [13, 7], startLit: 13)], columns: 5)),
            ("the two groups of 12 and 9", .countAlong([CountTrack(id: "split.left", segments: [12]),
                                                        CountTrack(id: "split.right", segments: [9], startsOnSecondVoice: true)], columns: 5)),
            ("five pieces", .countAlong([CountTrack(id: "frame", segments: [7, 9, 3, 12, 8])], columns: 5)),
        ]
        for total in [1, 5, 9, 11, 20, 25, 37, 39, 45, 50, 64, 73, 81, 88, 96, 100] {
            plans.append(("the count of \(total)", .countAlong([CountTrack(id: "frame", segments: [total])], columns: total > 40 ? 10 : 5)))
        }
        c.equal(plans.count, 60, "The fixed list of sampled mixes")
        let limit = Int(5.5 * GardenScale.sampleRate)
        var overForty = 0, scaledDown = 0, closedAtLimit = 0
        // The largest step from one sample to the next that each sound of the bank makes by itself.
        var soundSteps: [ToneSound: Float] = [:]
        func largestStep(_ samples: [Float]) -> Float {
            var largest: Float = 0
            samples.withUnsafeBufferPointer { source in
                var index = 1
                while index < source.count {
                    largest = max(largest, abs(source[index] - source[index - 1]))
                    index += 1
                }
            }
            return largest
        }
        for (label, plan) in plans {
            let mix = plan.mixed(with: bank)
            let peak = tonePeak(mix)
            // No click: a mix never steps further than its notes do together (mixing only adds, fades and scales down).
            var allowed: Float = 0
            for event in plan.steps.flatMap(\.events) {
                if soundSteps[event.sound] == nil { soundSteps[event.sound] = largestStep(bank.samples(for: event.sound)) }
                allowed += abs(event.gain) * (soundSteps[event.sound] ?? 0)
            }
            c.check(largestStep(mix) <= allowed + 1e-6, "The mix of \(label) steps by \(largestStep(mix)); its notes allow \(allowed)")
            // The mix is its notes added up, and above the ceiling it is scaled down as a whole: never clipped, and
            // no note scaled by itself.
            let reference = toneReferenceMix(plan, bank)
            var rawPeak: Float = 0, furthest: Float = 0
            reference.withUnsafeBufferPointer { source in
                var index = 0
                while index < source.count {
                    rawPeak = max(rawPeak, abs(source[index]))
                    index += 1
                }
            }
            let scale = rawPeak > TonePlan.ceiling ? TonePlan.ceiling / rawPeak : 1
            if reference.count == mix.count {
                reference.withUnsafeBufferPointer { source in
                    mix.withUnsafeBufferPointer { mixed in
                        var index = 0
                        while index < source.count {
                            furthest = max(furthest, abs(mixed[index] - source[index] * scale))
                            index += 1
                        }
                    }
                }
            }
            c.check(reference.count == mix.count && furthest <= 1e-6,
                    "The mix of \(label) must be its notes added up and scaled as a whole by \(scale) (\(mix.count) samples, off by \(furthest))")
            if rawPeak > TonePlan.ceiling { scaledDown += 1 }
            if reference.count == limit { closedAtLimit += 1 }
            c.check(!mix.isEmpty && mix.allSatisfy { $0.isFinite } && mix.count <= limit, "The mix of \(label) is finite and at most 5.5 s long (\(mix.count) samples)")
            c.check(peak <= TonePlan.ceiling && peak > 0, "The mix of \(label) peaks at \(peak): above the ceiling, or silent")
            c.check(mix.first == 0 && mix.last == 0, "The mix of \(label) must start and end in silence")
            c.check(plan.mixed(with: bank) == mix, "The mix of \(label) must be reproducible")
            let onsets = plan.steps.flatMap { $0.events.map(\.offset) }
            c.equal(plan.eventCount, onsets.count, "The number of events of \(label)")
            c.check(abs(plan.span - ((onsets.max() ?? 0) - (onsets.min() ?? 0))) < 1e-12, "The span of \(label) is the time from its first onset to its last")
            if onsets.count > 40 { overForty += 1 }
        }
        c.check(overForty >= 3, "The sampled mixes must include plans of more than 40 events (\(overForty))")
        c.check(scaledDown >= 10 && closedAtLimit >= 1,
                "The sampled mixes must include some that the ceiling scales and one that is closed at 5.5 s (\(scaledDown), \(closedAtLimit))")
        // What is not above the ceiling is not scaled: one note keeps its level, and a gain is applied.
        c.check(abs(tonePeak(TonePlan.step(from: 3, to: 4).mixed(with: bank)) - min(NumberTones.unitLevel, TonePlan.ceiling)) < 1e-6,
                "A single step note keeps its level")
        c.check(abs(tonePeak(TonePlan.step(from: 4, to: 3).mixed(with: bank)) - min(0.7 * NumberTones.unitLevel, TonePlan.ceiling)) < 1e-6,
                "A falling step note is at 0.7 of its level")
        c.check(abs(tonePeak(TonePlan.blockAdded(power: 1, countAfter: 1, carries: 0).mixed(with: bank)) - min(NumberTones.tenLevel, TonePlan.ceiling)) < 1e-6,
                "A single ten note keeps its level")
        // An onset is placed by its own offset from the start of the plan, however the plan is cut into steps.
        let late = TonePlan(steps: [CountStep(offset: 0.2, track: "", lit: 0, pulse: 0..<0, ring: nil,
                                              events: [ToneEvent(offset: 0.5, sound: .unit(tone: 10, second: false, short: false), gain: 1)])],
                            tracks: [], visualUnits: 1, isStep: false)
        let lateMix = late.mixed(with: bank)
        let note = bank.samples(for: .unit(tone: 10, second: false, short: false))
        let held = min(1, TonePlan.ceiling / NumberTones.unitLevel)
        c.check(lateMix.count == 11_025 + note.count && lateMix.prefix(11_025).allSatisfy { $0 == 0 }
                    && zip(lateMix.suffix(note.count), note).allSatisfy { abs($0 - $1 * held) < 1e-7 },
                "An event half a second into a plan sounds 11,025 samples into its mix, wherever its step begins")
        c.check(TonePlan(steps: [], tracks: [], visualUnits: 0, isStep: false).mixed(with: bank).isEmpty, "An empty plan mixes to nothing")
        // An event that cannot sound (an offset that is no number or far too late, a gain that is no number, a sound
        // the bank does not hold) is left out of the mix, and an offset that is no number out of the span.
        var broken = late
        broken.steps[0].events += [
            ToneEvent(offset: .nan, sound: .ten(marker: false), gain: 1), ToneEvent(offset: .infinity, sound: .ten(marker: false), gain: 1),
            ToneEvent(offset: 5.5, sound: .hundred(marker: false), gain: 1), ToneEvent(offset: 0.6, sound: .bell(tone: 3), gain: 1),
            ToneEvent(offset: 0.7, sound: .ten(marker: false), gain: .nan), ToneEvent(offset: 0.8, sound: .ten(marker: false), gain: .infinity),
        ]
        c.check(broken.mixed(with: bank) == lateMix, "Events that cannot sound are left out of the mix")
        c.check(abs(broken.span - 5.0) < 1e-12, "The span of a plan leaves out an offset that is no number")
        // An onset before the start of the plan, however far, sounds at the start.
        var early = late
        early.steps[0].events[0].offset = -1e300
        let earlyMix = early.mixed(with: bank)
        c.check(earlyMix.count == note.count && zip(earlyMix, note).allSatisfy { abs($0 - $1 * held) < 1e-7 },
                "An event far before the start of a plan sounds at its start")
    }

    // MARK: The activities' tones

    // The plans that the activities sound: seeded rounds of every activity with random legal (and some refused)
    // moves, each plan held against the move that was made.

    /// What sounds must be what the session holds. In 2,000 seeded rounds of every activity, each valid step sounds
    /// exactly the units of its move, each solved task counts exactly the solved quantity in the session's own
    /// parts, and a wrong answer, a refused move or a move that changes nothing has no plan at all.
    static func checkSessionTones(_ c: LogicChecker) {
        checkBuildTones(c)
        checkPairTones(c)
        checkSplitTones(c)
        checkWorkshopTones(c)
        checkBarTones(c)
        checkPlaceValueTones(c)
        checkBalanceTones(c)
    }

    private static let toneRounds = 2_000

    /// A plan that must exist, be the plan `expected` and sound and show exactly `units` units.
    private static func checkMovePlan(_ c: LogicChecker, _ plan: TonePlan?, _ expected: TonePlan, units: Int, _ label: @autoclosure () -> String) {
        c.check(plan == expected, "\(label()): not the plan of that move")
        c.check(plan?.soundedUnits == units && plan?.visualUnits == units,
                "\(label()): sounds \(plan?.soundedUnits ?? -1) and shows \(plan?.visualUnits ?? -1) units, not \(units)")
    }

    /// A count-along that must exist, count `tracks` correctly and sound and show exactly `units` units.
    private static func checkCountedPlan(_ c: LogicChecker, _ plan: TonePlan?, tracks: [CountTrack], columns: Int, units: Int,
                                         lead: Int = 0, cards: Bool = false, _ label: @autoclosure () -> String) {
        let fault = plan.map { countAlongFault($0, tracks: tracks, columns: columns, lead: lead, cards: cards) } ?? "there is no plan"
        c.check(fault == nil, "\(label()): \(fault ?? "")")
        c.check(plan?.soundedUnits == units && plan?.visualUnits == units,
                "\(label()): sounds \(plan?.soundedUnits ?? -1) and shows \(plan?.visualUnits ?? -1) units, not \(units)")
    }

    // MARK: The activities' tones: Bygg tallet

    private static func checkBuildTones(_ c: LogicChecker) {
        var generator = SeededGenerator(seed: 14_101)
        for round in 0..<toneRounds {
            let level = LearningLevel.allCases[round % LearningLevel.allCases.count]
            var session = BuildSession(puzzle: BuildPuzzle.make(level: level, using: &generator), level: level)
            let target = CountTrack(id: "build.target", segments: [session.target])
            checkCountedPlan(c, SessionTones.given(build: session), tracks: [target], columns: level.dotColumns, units: session.target,
                             "Round \(round), tapping the target \(session.target)")
            c.check(SessionTones.build(before: session, after: session, outcome: .solved) == nil, "Round \(round): an open build task has no solved plan")
            var moves = 0
            while !session.isSolved, moves < 30 {
                moves += 1
                let before = session
                let roll = moves <= 6 ? Int.random(in: 0..<10, using: &generator) : 10
                var placing: NumberPiece?
                var takingBack: NumberPiece?
                switch roll {
                case 0...5: placing = session.availablePieces.randomElement(using: &generator)
                case 6, 7: takingBack = session.selected.randomElement(using: &generator)
                case 8: placing = session.selected.randomElement(using: &generator)   // already placed: nothing happens
                case 9: session.clearSelection()                                       // starting again sounds no plan
                default:
                    // To the end: the pieces that complete the target, or one piece back when nothing fits.
                    placing = session.completion?.first
                    takingBack = placing == nil ? session.selected.last : nil
                }
                if let piece = placing {
                    let outcome = session.choose(piece)
                    let plan = SessionTones.build(before: before, after: session, outcome: outcome)
                    let label = "Round \(round), piece \(piece.value) on \(before.currentTotal) of \(session.target) (\(outcome))"
                    switch outcome {
                    case .progress:
                        checkMovePlan(c, plan, .strum(base: before.currentTotal, adding: piece.value), units: piece.value, label)
                    case .solved:
                        // The target, piece by piece in the order the pieces were laid.
                        let pieces = CountTrack(id: "build.target", segments: session.selected.map(\.value))
                        checkCountedPlan(c, plan, tracks: [pieces], columns: level.dotColumns, units: session.target, label)
                        c.check(SessionTones.build(before: session, after: session, outcome: .solved) == plan, "\(label): a later tap counts the same")
                    case .rejected, .incorrect, .ignored:
                        c.check(plan == nil, "\(label): a piece that was not placed must not sound")
                    }
                } else if let piece = takingBack {
                    let removed = session.remove(piece)
                    let plan = SessionTones.build(before: before, after: session, outcome: removed ? .progress : .ignored)
                    checkMovePlan(c, plan, .strum(base: session.currentTotal, removing: piece.value), units: piece.value,
                                  "Round \(round), piece \(piece.value) taken back from \(before.currentTotal)")
                } else {
                    // Starting again is not sounded by the screen. Asked all the same, the only answer is for one
                    // piece that went: the plan of taking it back.
                    let gone = before.selected.filter { piece in !session.isSelected(piece) }
                    let expected: TonePlan? = gone.count == 1 ? .strum(base: session.currentTotal, removing: gone[0].value) : nil
                    c.check(SessionTones.build(before: before, after: session, outcome: .progress) == expected,
                            "Round \(round): \(gone.count) pieces went at once; only a single piece has a plan")
                }
            }
            c.check(session.isSolved, "Round \(round): the build task must end solved")
            for outcome in [AnswerOutcome.rejected, .incorrect, .ignored] {
                c.check(SessionTones.build(before: session, after: session, outcome: outcome) == nil, "Round \(round): \(outcome) has no plan")
            }
        }
    }

    // MARK: The activities' tones: Finn tallvennen

    private static func checkPairTones(_ c: LogicChecker) {
        var generator = SeededGenerator(seed: 14_102)
        for round in 0..<toneRounds {
            let level = LearningLevel.allCases[round % LearningLevel.allCases.count]
            var session = PairSession(puzzle: PairPuzzle.make(level: level, using: &generator), level: level)
            // While the task is open only the given dots may be counted: counting the empty slots is the task.
            let given = SessionTones.given(pair: session)
            checkCountedPlan(c, given, tracks: [CountTrack(id: "pair.frame", segments: [session.given])], columns: level.dotColumns,
                             units: session.given, "Round \(round), tapping the given \(session.given) of \(session.target)")
            c.check(given.steps.allSatisfy { $0.lit <= session.given && $0.pulse.upperBound <= session.given },
                    "Round \(round): the tap count of \(session.given) + ? must never reach an empty slot")
            c.check(SessionTones.pair(after: session, outcome: .solved) == nil,
                    "Round \(round): before the right answer no plan counts the empty slots of \(session.given) + ?")
            for choice in session.choices.shuffled(using: &generator) {
                let outcome = session.answer(choice)
                let plan = SessionTones.pair(after: session, outcome: outcome)
                let label = "Round \(round), answer \(choice) to \(session.given) + ? = \(session.target) (\(outcome))"
                if outcome == .solved {
                    // Counting on: the given dots stay lit, a pickup note, then the answer's dots on the second voice.
                    let frame = CountTrack(id: "pair.frame", segments: [session.given, session.answer], startLit: session.given)
                    checkCountedPlan(c, plan, tracks: [frame], columns: level.dotColumns, units: session.answer, label)
                    c.check(plan?.steps.first?.pulse.isEmpty == true && plan?.steps.first?.events.count == 1, "\(label): counting on begins with one pickup note")
                } else {
                    c.check(plan == nil, "\(label): a wrong or late answer must not sound")
                }
            }
            c.check(session.isSolved, "Round \(round): the pair task must end solved")
            c.check(SessionTones.pair(after: session, outcome: .progress) == nil && SessionTones.pair(after: session, outcome: .rejected) == nil,
                    "Round \(round): only a solved pair has a plan")
        }
    }

    // MARK: The activities' tones: Del opp

    private static func checkSplitTones(_ c: LogicChecker) {
        var generator = SeededGenerator(seed: 14_103)
        for round in 0..<toneRounds {
            let level = LearningLevel.allCases[round % LearningLevel.allCases.count]
            let puzzle = SplitPuzzle.make(level: level, using: &generator)
            var session = SplitSession(puzzle: puzzle, level: level)
            // A twin with the same dots and another wanted split: every plan must be the same, because the notes
            // follow what the child has set and never how far that is from the answer.
            var twin = SplitSession(puzzle: SplitPuzzle(total: puzzle.total, wantedLeft: puzzle.wantedLeft == 1 ? 2 : puzzle.wantedLeft - 1), level: level)
            twin.setLeft(session.left)
            for _ in 0..<8 {
                let before = session, twinBefore = twin
                switch Int.random(in: 0..<4, using: &generator) {
                case 0:
                    let value = Int.random(in: 0...puzzle.total, using: &generator)
                    session.setLeft(value)
                    twin.setLeft(value)
                case 1:
                    session.increase()
                    twin.increase()
                case 2:
                    session.decrease()
                    twin.decrease()
                default:
                    // A check that is not right yet: the knock of a wrong answer, and no plan.
                    if session.left != session.wantedLeft {
                        c.check(session.check() == .incorrect, "Round \(round): a split that is not the wanted one is incorrect")
                    }
                }
                let plan = SessionTones.splitStep(before: before, after: session)
                let label = "Round \(round), the left group from \(before.left) to \(session.left) of \(session.total)"
                if before.left == session.left {
                    c.check(plan == nil, "\(label): nothing moved, nothing sounds")
                } else {
                    checkMovePlan(c, plan, .step(from: before.left, to: session.left), units: 1, label)
                    c.check(plan?.isStep == true, "\(label): a slider step is a step note")
                }
                c.check(SessionTones.splitStep(before: twinBefore, after: twin) == plan, "\(label): the note must not depend on the wanted split")
            }
            // A tap counts one group as the child has set it, whatever the task wants.
            for left in [true, false] {
                let track = left
                    ? CountTrack(id: "split.left", segments: [session.left])
                    : CountTrack(id: "split.right", segments: [session.right], startsOnSecondVoice: true)
                let tapped = SessionTones.given(split: session, left: left)
                checkCountedPlan(c, tapped, tracks: [track], columns: level.dotColumns, units: left ? session.left : session.right,
                                 "Round \(round), tapping the \(left ? "left" : "right") group of \(session.left) and \(session.right)")
                c.check(SessionTones.given(split: twin, left: left) == tapped, "Round \(round): a tapped group must not depend on the wanted split")
            }
            let before = session
            session.setLeft(session.wantedLeft)
            c.check(SessionTones.splitStep(before: before, after: session) == (before.left == session.left ? nil : .step(from: before.left, to: session.left)),
                    "Round \(round): the last move to the wanted split is a step like any other")
            c.check(session.check() == .solved, "Round \(round): the wanted split is solved")
            let groups = [CountTrack(id: "split.left", segments: [session.left]),
                          CountTrack(id: "split.right", segments: [session.right], startsOnSecondVoice: true)]
            checkCountedPlan(c, SessionTones.splitSolved(session), tracks: groups, columns: level.dotColumns, units: session.total,
                             "Round \(round), the solved split \(session.left) and \(session.right)")
        }
    }

    // MARK: The activities' tones: Tallverkstedet

    private static func checkWorkshopTones(_ c: LogicChecker) {
        var generator = SeededGenerator(seed: 14_104)
        for round in 0..<toneRounds {
            var session = WorkshopSession(maximum: maximums[round % maximums.count])
            // Up to a random size first, then to and fro: some of these steps are refused at a limit.
            let climb = Int.random(in: 0...session.maximum, using: &generator)
            for move in 0..<(climb + 10) {
                let before = session
                switch Int.random(in: 0..<(move < climb ? 2 : 4), using: &generator) {
                case 0: session.increaseFirst()
                case 1: session.increaseSecond()
                case 2: session.decreaseFirst()
                default: session.decreaseSecond()
                }
                let plan = SessionTones.workshopStep(before: before, after: session)
                let label = "Round \(round), the workshop from \(before.equation) to \(session.equation)"
                if before.first != session.first {
                    checkMovePlan(c, plan, .step(from: before.first, to: session.first), units: 1, label)
                } else if before.second != session.second {
                    checkMovePlan(c, plan, .step(from: before.second, to: session.second, second: true), units: 1, label)
                } else {
                    c.check(plan == nil, "\(label): a refused step must not sound")
                }
            }
            let columns = session.dotColumns
            let sum = CountTrack(id: "workshop.total", segments: [session.first, session.second])
            let played = SessionTones.workshopSum(session)
            checkCountedPlan(c, played, tracks: [sum], columns: columns, units: session.total, "Round \(round), playing \(session.equation)")
            c.check(played.steps.count <= 14, "Round \(round): playing \(session.equation) takes \(played.steps.count) steps")
            checkCountedPlan(c, SessionTones.given(workshop: session, part: 0), tracks: [CountTrack(id: "workshop.first", segments: [session.first])],
                             columns: columns, units: session.first, "Round \(round), tapping the first number of \(session.equation)")
            checkCountedPlan(c, SessionTones.given(workshop: session, part: 1),
                             tracks: [CountTrack(id: "workshop.second", segments: [session.second], startsOnSecondVoice: true)],
                             columns: columns, units: session.second, "Round \(round), tapping the second number of \(session.equation)")
            c.check(SessionTones.given(workshop: session, part: 2) == played, "Round \(round): tapping the total plays the sum")
            c.check(SessionTones.given(workshop: session, part: 3).steps.isEmpty, "Round \(round): there is no fourth part to count")
        }
        // A new upper limit changes both numbers at once: that is no step.
        var shrinking = WorkshopSession(maximum: 40)
        for _ in 0..<16 {
            shrinking.increaseFirst()
            shrinking.increaseSecond()
        }
        let before = shrinking
        shrinking.updateMaximum(10)
        c.check(before.first != shrinking.first && before.second != shrinking.second
                    && SessionTones.workshopStep(before: before, after: shrinking) == nil,
                "A new limit that changes both workshop numbers sounds no step")
    }

    // MARK: The activities' tones: Tallstolpene

    private static func checkBarTones(_ c: LogicChecker) {
        var generator = SeededGenerator(seed: 14_105)
        let kinds: [(mode: BarPuzzle.Mode, maximum: Int)] = [(.build, 5), (.split, 6), (.build, 10), (.split, 10), (.build, 20)]
        for round in 0..<toneRounds {
            let kind = kinds[round % kinds.count]
            var session = BarSession(puzzle: kind.mode == .build
                ? BarPuzzle.makeBuild(maximum: kind.maximum, using: &generator)
                : BarPuzzle.makeSplit(maximum: kind.maximum, using: &generator))
            c.check(SessionTones.bar(before: session, after: session, outcome: .solved) == nil, "Round \(round): an open bar task has no solved plan")
            var moves = 0
            while !session.isSolved, moves < 60 {
                moves += 1
                let before = session
                let label = "Round \(round), move \(moves) (\(kind.mode) to \(kind.maximum), shelf \(before.shelf.map(\.value)), built \(before.placedTotal))"
                // What the move is, as the child makes it: the check knows the bars, the plan must find them.
                enum Move { case place(NumberPiece), takeBack, join(moved: NumberPiece, target: NumberPiece), cut(NumberPiece, bottom: Int), nothing }
                var move = Move.nothing
                let wide = before.shelf.filter { $0.value >= 2 }
                if moves <= 8 {
                    switch Int.random(in: 0..<10, using: &generator) {
                    case 0...2:
                        if let bar = before.shelf.randomElement(using: &generator) { move = .place(bar) }
                    case 3, 4:
                        let two = before.shelf.shuffled(using: &generator).prefix(2)
                        if two.count == 2 { move = .join(moved: two[two.startIndex], target: two[two.startIndex + 1]) }
                    case 5...7:
                        if let bar = wide.randomElement(using: &generator) { move = .cut(bar, bottom: Int.random(in: 1..<bar.value, using: &generator)) }
                    case 8:
                        move = .takeBack
                    default:
                        if let bar = before.shelf.first { move = .join(moved: bar, target: bar) }   // onto itself: nothing happens
                    }
                } else if kind.mode == .split {
                    // To the end: everything back into one bar, then the wanted cut.
                    if before.shelf.count > 1 {
                        move = .join(moved: before.shelf[1], target: before.shelf[0])
                    } else if let bar = before.shelf.first {
                        move = .cut(bar, bottom: before.wantedParts[0])
                    }
                } else {
                    // To the end: what the hint names.
                    switch before.buildHintStep {
                    case .parts(let values)?, .place(let values)?:
                        if let bar = before.shelf.first(where: { $0.value == values.first }) { move = .place(bar) }
                    case .cut(let value, let bottom)?:
                        if let bar = before.shelf.first(where: { $0.value == value }) { move = .cut(bar, bottom: bottom) }
                    case .state?, nil:
                        move = .takeBack
                    }
                }
                let outcome: AnswerOutcome
                var expected: TonePlan?
                var units = 0
                switch move {
                case .place(let bar):
                    outcome = session.place(bar.id)
                    expected = .strum(base: before.placedTotal, adding: bar.value)
                    units = bar.value
                case .takeBack:
                    outcome = session.takeBackLast()
                    units = before.placed.last?.value ?? 0
                    expected = .strum(base: session.placedTotal, removing: units)
                case .join(let moved, let target):
                    outcome = session.combine(moved.id, onto: target.id)
                    expected = .barsJoined(target: target.value, moved: moved.value)
                    units = target.value + moved.value
                case .cut(let bar, let bottom):
                    outcome = session.split(bar.id, bottom: bottom)
                    expected = .barCut(bottom: bottom, top: bar.value - bottom)
                    units = bar.value
                case .nothing:
                    outcome = .ignored
                }
                let plan = SessionTones.bar(before: before, after: session, outcome: outcome)
                switch outcome {
                case .progress:
                    checkMovePlan(c, plan, expected ?? TonePlan(steps: [], tracks: [], visualUnits: 0, isStep: false), units: units, label)
                case .solved:
                    // A built total: its tens rods and its unit bar. A solved cut: its two parts as they stand.
                    let bars = session.mode == .build
                        ? [Int](repeating: 10, count: session.target / 10) + (session.target % 10 > 0 ? [session.target % 10] : [])
                        : session.shelf.map(\.value)
                    checkMovePlan(c, plan, .bars(bars, track: session.mode == .build ? "bar.zone" : "bar.shelf"), units: session.target, label)
                    c.check(plan?.steps.count == bars.count && plan?.tracks.first?.segments.count == bars.count, "\(label): one step per bar")
                case .rejected, .incorrect, .ignored:
                    c.check(plan == nil, "\(label): \(outcome) must not sound")
                }
            }
            c.check(session.isSolved, "Round \(round): the bar task must end solved")
            c.check(SessionTones.bar(before: session, after: session, outcome: .progress) == nil
                        && SessionTones.bar(before: session, after: session, outcome: .incorrect) == nil,
                    "Round \(round): a move that moved no bar has no plan")
        }
        // Two neighbours of different heights, joined either way: the target, not the moved bar, sounds on voice 1.
        for (target, moved) in [(0, 1), (1, 0), (0, 2), (2, 0), (1, 2), (2, 1)] {
            var session = BarSession(puzzle: BarPuzzle(mode: .build, target: 9, parts: [2, 3, 4], bars: [2, 3, 4].map(NumberPiece.init)))
            let before = session
            c.check(session.combine(before.shelf[moved].id, onto: before.shelf[target].id) == .progress, "Bars \(target) and \(moved) of 2, 3, 4 can be joined")
            let plan = SessionTones.bar(before: before, after: session, outcome: .progress)
            c.check(plan == .barsJoined(target: before.shelf[target].value, moved: before.shelf[moved].value),
                    "Bar \(moved) moved onto bar \(target) of 2, 3, 4: the target's units come first, on voice 1")
        }
    }

    // MARK: The activities' tones: Plassverdi

    private static func checkPlaceValueTones(_ c: LogicChecker) {
        var generator = SeededGenerator(seed: 14_106)
        // The six tasks of the island, and four more that the session type allows.
        let kinds: [(task: PlaceValueTask, level: PlaceValueLevel)] = [
            (.show, .teens), (.show, .tens), (.read, .tens), (.takeAway, .tens), (.show, .hundreds), (.read, .thousands),
            (.show, .thousands), (.takeAway, .hundreds), (.takeAway, .thousands), (.read, .hundreds),
        ]
        var largestPile = 0
        for round in 0..<toneRounds {
            let kind = kinds[round % kinds.count]
            var session = PlaceValueSession(puzzle: PlaceValuePuzzle.make(task: kind.task, level: kind.level, using: &generator))
            var choices = session.choices.shuffled(using: &generator)
            // Counting the blocks of a reading task is the task: no plan does it before the answer is given.
            c.check(SessionTones.place(before: session, after: session, outcome: .solved) == nil,
                    "Round \(round): an open place-value task (\(kind.task)) has no solved plan")
            var moves = 0
            while !session.isSolved, moves < 80 {
                moves += 1
                let before = session
                let label = "Round \(round), move \(moves) (\(kind.task) \(kind.level.title), \(before.number) of \(before.target))"
                enum Move { case add(PlaceValueUnit), remove(PlaceValueUnit), breakUp(PlaceValueUnit), restore, answer(Int) }
                let move: Move
                let roll = moves <= 10 ? Int.random(in: 0..<10, using: &generator) : 10
                let anyUnit = PlaceValueUnit.allCases.randomElement(using: &generator) ?? .ones
                switch (kind.task, roll) {
                case (.read, 0...1): move = .add(anyUnit)                       // the blocks of a reading task cannot be touched
                case (.read, _): move = .answer(choices.isEmpty ? session.target : choices.removeFirst())
                case (.show, 0...5): move = .add(anyUnit)                       // sometimes too much, sometimes a place the level lacks
                case (.show, 6): move = .remove(anyUnit)
                case (.show, 7): move = .breakUp(anyUnit)
                case (.show, 8): move = .answer(session.target)                 // no reading task: nothing happens
                case (.show, 9): move = .restore                                // nothing to restore: nothing happens
                case (.show, _):
                    // To the end: the highest place that is still missing.
                    let missing = PlaceValueBlocks(number: session.target - session.number)
                    move = .add(PlaceValueUnit.allCases.reversed().first { missing[$0] > 0 } ?? .ones)
                case (.takeAway, 0...3): move = .remove(.ones)
                // Refused while the ones still cover the rest. In every third round any block may be broken, as a tap
                // on its column does: hundreds and thousands then leave piles that are larger than a number's digits.
                case (.takeAway, 4...5): move = .breakUp(round % 3 == 0 ? anyUnit : .tens)
                case (.takeAway, 6...7): move = .restore
                case (.takeAway, 8): move = .remove(.tens)                      // too much: refused
                case (.takeAway, 9): move = .add(.ones)                         // no show task: nothing happens
                case (.takeAway, _): move = session.blocks[.ones] == 0 ? .breakUp(.tens) : .remove(.ones)
                }
                let outcome: AnswerOutcome
                var expected: TonePlan?
                var units = 0
                switch move {
                case .add(let unit):
                    outcome = session.add(unit)
                    // Written out here: the block's own sound, then one marker per carry for the place it carried
                    // into, lowest place first, a tenth of a second apart.
                    let own: [ToneSound] = [.unit(tone: 10 + before.blocks[.ones] % 10, second: false, short: false),
                                            .ten(marker: false), .hundred(marker: false), .thousand(marker: false)]
                    let into: [ToneSound] = [.ten(marker: true), .hundred(marker: true), .thousand(marker: true)]
                    let sounds = [own[unit.rawValue]] + session.lastCarries.keys.sorted().map { into[$0.rawValue] }
                    let events = sounds.enumerated().map { ToneEvent(offset: Double($0.offset) * 0.10, sound: $0.element, gain: 1) }
                    expected = TonePlan(steps: [CountStep(offset: 0, track: "", lit: 0, pulse: 0..<0, ring: nil, events: events)],
                                        tracks: [], visualUnits: unit.value, isStep: false)
                    units = unit.value
                case .remove(let unit):
                    outcome = session.removeOne(unit)
                    expected = .blockRemoved(power: unit.rawValue, countBefore: before.blocks[unit])
                    units = unit.value
                case .breakUp(let unit):
                    outcome = session.borrow(unit)
                    expected = .borrow(from: unit.rawValue)
                    units = unit.value                                          // ten of the place below
                case .restore:
                    outcome = session.restoreLast()
                    expected = .blockAdded(power: 0, countAfter: before.blocks[.ones] + 1, carries: 0)
                    units = 1
                case .answer(let choice):
                    outcome = session.answer(choice)
                }
                let plan = SessionTones.place(before: before, after: session, outcome: outcome)
                switch outcome {
                case .progress:
                    checkMovePlan(c, plan, expected ?? TonePlan(steps: [], tracks: [], visualUnits: 0, isStep: false), units: units, label)
                case .solved:
                    // The blocks on the workspace, place by place from the highest.
                    let blocks = session.blocks
                    let counted = TonePlan.blocks(ones: blocks[.ones], tens: blocks[.tens], hundreds: blocks[.hundreds], thousands: blocks[.thousands])
                    checkMovePlan(c, plan, counted, units: session.answer, label)
                    c.check(plan?.tracks == PlaceValueUnit.allCases.reversed().filter { blocks[$0] > 0 }.map { CountTrack(id: "place.column.\($0.rawValue)", segments: [blocks[$0]]) },
                            "\(label): one column per place that holds blocks, each with its blocks")
                    // In the island's own tasks the solved blocks are the digits of the answer. Elsewhere a broken
                    // hundred or thousand can leave a larger pile; its count keeps the cap all the same.
                    let digits = PlaceValueBlocks(number: session.answer)
                    c.check(blocks == digits || round % kinds.count >= 6, "\(label): the solved blocks are the digits of \(session.answer)")
                    c.check((plan?.steps.count ?? 99) <= 14 && (plan?.duration ?? 99) <= Juice.countAlongCap, "\(label): at most fourteen steps")
                    largestPile = max(largestPile, blocks.totalBlocks)
                case .rejected, .incorrect, .ignored:
                    c.check(plan == nil, "\(label): \(outcome) must not sound")
                }
            }
            c.check(session.isSolved, "Round \(round): the place-value task must end solved")
            c.check(SessionTones.place(before: session, after: session, outcome: .progress) == nil, "Round \(round): a move that moved no block has no plan")
        }
        c.check(largestPile > 36, "The rounds must reach a solved pile larger than any number's digits (\(largestPile) blocks)")
    }

    // MARK: The activities' tones: Likevekt

    private static func checkBalanceTones(_ c: LogicChecker) {
        var generator = SeededGenerator(seed: 14_107)
        for round in 0..<toneRounds {
            let phase = BalancePhase.allCases[round % BalancePhase.allCases.count]
            var session = BalanceSession(puzzle: BalancePuzzle.make(phase: phase, using: &generator))
            c.check(SessionTones.balance(before: session, after: session, outcome: .solved) == nil, "Round \(round): a board that is not solved opens no bud")
            var moves = 0
            while !session.isSolved, moves < 60 {
                moves += 1
                let before = session
                let move: BalanceMove
                if moves <= 5 {
                    // Any card or division, also ones the board refuses.
                    move = Int.random(in: 0..<10, using: &generator) < 7
                        ? .add(value: BalanceRules.cardValues.randomElement(using: &generator) ?? 1, inverse: Bool.random(using: &generator))
                        : .divide(by: Int.random(in: 2...3, using: &generator))
                } else if before.left > 0 {
                    // To the end: the biggest minus card that the left side can give, then the division.
                    move = .add(value: BalanceRules.cardValues.filter { $0 <= before.left }.max() ?? 1, inverse: true)
                } else {
                    move = .divide(by: before.coefficient)
                }
                let outcome: AnswerOutcome
                let label: String
                var expected: TonePlan?
                var units = 0
                switch move {
                case .add(let value, let inverse):
                    outcome = session.add(value: value, inverse: inverse)
                    label = "Round \(round), \(inverse ? "minus" : "plus") \(value) on \(before.symbols) (\(outcome))"
                    expected = inverse ? .cancel(value) : .card(value)
                    units = 2 * value                                           // the card and its mirror
                case .divide(let divisor):
                    outcome = session.divide(by: divisor)
                    label = "Round \(round), \(before.symbols) divided by \(divisor) (\(outcome))"
                    expected = .equalParts(part: session.right, count: divisor)
                    units = before.right                                        // part x count
                }
                let plan = SessionTones.balance(before: before, after: session, outcome: outcome)
                switch outcome {
                case .progress:
                    checkMovePlan(c, plan, expected ?? TonePlan(steps: [], tracks: [], visualUnits: 0, isStep: false), units: units, label)
                case .solved:
                    // The bud's arpeggio, then the revealed number on the cards of the right side.
                    let cards = session.rightCards.map(\.value)
                    checkCountedPlan(c, plan, tracks: [CountTrack(id: "balance.right", segments: cards)], columns: 5, units: session.unknown,
                                     lead: 1, cards: true, label)
                    c.check(plan == .budOpened(cards: cards) && plan?.steps.first?.events.count == 4, "\(label): the bud opens with its four bell notes")
                case .rejected, .incorrect, .ignored:
                    c.check(plan == nil, "\(label): must not sound")
                }
            }
            c.check(session.isSolved, "Round \(round): the balance must end solved")
            c.check(SessionTones.balance(before: session, after: session, outcome: .progress) == nil, "Round \(round): a move that was not made has no plan")
        }
    }

    // MARK: The garden's music

    // The score against the composer's rules, the nine rendered stems, the level of every mix, the guides'
    // phrases, and the small pure rules beside them (the mix table, the task phases, the music switch, the
    // ducking curve and the speech gate).

    /// The music must stay what it was written to be: every line inside the composer's rules, every stem clean
    /// and seamless, every mix under its ceiling also at the tops of the two loudness levers, and the bed inside
    /// its memory. Each stem is rendered once.
    static func checkGardenScore(_ c: LogicChecker) {
        checkScoreNotation(c)
        checkComposerRules(c)
        let bed = checkRenderedStems(c)
        checkBedLevels(c, bed)
        checkMixTable(c)
        checkTaskPhases(c)
        let phraseBytes = checkGuidePhrases(c)
        checkBedMemory(c, phraseBytes: phraseBytes)
        checkMusicSwitch(c)
        checkDucking(c)
    }

    // MARK: The garden's music: the score

    /// The loudest sample the bed may reach on the home screen, the level chooser and the map: -24 dBFS.
    private static let bedCeiling: Float = 0.0631
    /// The count voices. They sound nothing but quantities, so no stem and no phrase may use them.
    private static let countVoices: Set<ToneVoice> = [.wood, .swell, .log]
    /// The steps of the scale by name; a tone's step is its number modulo five.
    private static let scaleStepNames = ["C", "D", "E", "G", "A"]
    /// The roots of the four-bar harmony as steps of the scale: C, A, C, G. The score holds it as the chords of
    /// the ground and the notes of the pulse; the checks below tie the ground to it.
    private static let harmonyRoots = [0, 4, 0, 3]

    private static func scaleStep(_ tone: Int) -> Int { ((tone % 5) + 5) % 5 }

    /// A melodic line under the composer's rules: its notes, how many bars it has, the bar of the four-bar
    /// harmony it starts in, the tones its voice may play, and whether it is a stem that loops.
    private struct MelodyLine {
        let name: String
        let notes: [ScoreNote]
        let bars: Int
        let firstBar: Int
        let range: ClosedRange<Int>
        let loops: Bool

        /// The notes in the order they sound; a looping line is followed by its own beginning.
        func sequence(continuedBy extra: Int) -> [ScoreNote] {
            loops ? notes + notes.prefix(extra) : notes
        }
    }

    /// The range of each song's voice: C5 to D6 for the home song and the hedgehog, G4 to G5 for the snail and
    /// the bumblebee, G5 to G6 for the butterfly.
    private static func leadRange(_ song: GardenSong) -> ClosedRange<Int> {
        switch song {
        case .home, .hedgehog: return 10...16
        case .snail, .bee: return 8...13
        case .butterfly: return 13...18
        }
    }

    /// The melodies: the five leads and the counter-line (which loop), and each guide's motif, half close and
    /// close. A motif stands in the first two bars of the harmony (C, A), a cadence in the last two (C, G).
    private static func melodyLines() -> [MelodyLine] {
        var lines = GardenSong.allCases.map {
            MelodyLine(name: "the \($0.rawValue) lead", notes: Songbook.lead($0), bars: StemRole.lead.bars, firstBar: 0,
                       range: leadRange($0), loops: true)
        }
        lines.append(MelodyLine(name: "the answer", notes: Songbook.answer, bars: StemRole.answer.bars, firstBar: 0,
                                range: 8...13, loops: true))
        for song in GardenSong.allCases where song != .home {
            lines.append(MelodyLine(name: "the \(song.rawValue)'s motif", notes: Songbook.motif(song), bars: 2, firstBar: 0,
                                    range: leadRange(song), loops: false))
            lines.append(MelodyLine(name: "the \(song.rawValue)'s half close", notes: Songbook.cadence(song, close: false),
                                    bars: 2, firstBar: 2, range: leadRange(song), loops: false))
            lines.append(MelodyLine(name: "the \(song.rawValue)'s close", notes: Songbook.cadence(song, close: true),
                                    bars: 2, firstBar: 2, range: leadRange(song), loops: false))
        }
        return lines
    }

    /// Every written bar adds up to sixteen sixteenths, rests included, and every line has its bars: sixteen for a
    /// lead, twenty for the counter-line, twelve for the heartbeat, two for each phrase of a guide.
    private static func checkScoreNotation(_ c: LogicChecker) {
        let written = Songbook.barLengths
        c.equal(written.count, 15, "Written lines of the score")
        for line in written {
            let expected = line.line == "home lead" ? 16 : line.line == "answer" ? 20 : line.line == "pulse" ? 12 : 2
            c.equal(line.sixteenths.count, expected, "Bars of the line \(line.line)")
            c.check(line.sixteenths.allSatisfy { $0 == 16 },
                    "Every bar of the line \(line.line) must add up to 16 sixteenths, got \(line.sixteenths)")
        }
        c.equal(Songbook.airBells.map { GardenScale.hertz($0) }.map { ($0 * 10).rounded() / 10 },
                [1568.0, 1318.5, 1046.5, 1174.7, 1568.0, 1046.5], "The air's bells are G6, E6, C6, D6, G6, C6")
        c.equal(Songbook.finalChord, [10, 12, 13, 15], "The final chord is C5, E5, G5, C6")
        for song in GardenSong.allCases {
            c.equal(Songbook.lead(song).isEmpty, false, "The \(song.rawValue) song has a lead")
            c.equal(Songbook.motif(song).isEmpty, song == .home, "Only the guides have a motif (\(song.rawValue))")
            c.equal(Songbook.cadence(song, close: false).isEmpty, song == .home, "Only the guides have a half close (\(song.rawValue))")
            c.equal(Songbook.cadence(song, close: true).isEmpty, song == .home, "Only the guides have a close (\(song.rawValue))")
            c.equal(Songbook.notes(of: .lead, lead: song), Songbook.lead(song), "The lead stem plays the \(song.rawValue) lead")
        }
        c.equal(Songbook.notes(of: .answer, lead: .home), Songbook.answer, "The answer stem plays the counter-line")
        // A guide's lead is motif, half close, motif, close, the motif one scale step higher, half close, motif, close.
        for song in GardenSong.allCases where song != .home {
            let motif = Songbook.motif(song), half = Songbook.cadence(song, close: false), close = Songbook.cadence(song, close: true)
            let raised = motif.map { ScoreNote(bar: $0.bar, sixteenth: $0.sixteenth, tone: $0.tone + 1, length: $0.length) }
            var expected: [ScoreNote] = []
            for (index, section) in [motif, half, motif, close, raised, half, motif, close].enumerated() {
                expected += section.map { ScoreNote(bar: $0.bar + 2 * index, sixteenth: $0.sixteenth, tone: $0.tone, length: $0.length) }
            }
            c.check(Songbook.lead(song) == expected, "The \(song.rawValue) lead must be built from its motif and its two closes")
        }
    }

    /// The composer's rules, one assertion per rule and line, each rule on the lines it names. They are numbered
    /// here so that a failure can name its rule:
    ///
    /// 1. Every pitch is a tone of the scale and every voice stays in its range. No stem and no phrase plays on a
    ///    count voice, and nothing in the bed strikes C4, the pitch of the ten note.
    /// 2. Every bar adds up to sixteen sixteenths and nothing is finer than a sixteenth; no two notes of a stem
    ///    start closer than a sixteenth; a lead has at most 7 onsets in a bar, the counter-line 2, the pulse 3,
    ///    and the ground exactly one chord.
    /// 3. Every four-bar phrase of a lead ends on C, E or G; a lead and every tune's close end on C.
    /// 4. On beat 1 of a C bar or an A bar no note is D; on beat 1 of a G bar none is C.
    /// 5. A lead and the counter-line have no onset in the last beat of their loop, so their seams carry only tails.
    /// 6. Nothing sounds like a count: no three notes in a row of equal length that rise step by step, and no C5
    ///    followed directly by D5. Every cell of a tune has at least two onsets and holds a leap of two scale
    ///    steps or a repeated pitch.
    /// 7. Nothing resembles the playground chant: never the steps G A G E, G E A G or E A G E in a row, in any octave.
    /// 7b. Nor the three-note station chime: from a G up four scale tones to E and down two to C.
    /// 8. Variation: bars 9 to 12 of a lead differ from bars 1 to 4, the counter-line rests for at least four
    ///    whole bars, and the pulse's third cycle differs from its first.
    /// 9. Nothing shrill: no fundamental above 1,600 Hz, and less than 0.1 % of the energy of a stem or a mix at
    ///    or above 5 kHz (less than 3 % for the air, whose shaker is the only sound up there).
    ///
    /// Rules 7 and 7b are there because drafts ran into those two figures. Two more were found in the same way
    /// and are held out beside them, on the same lines: the four notes of a well-known clock chime, which the
    /// butterfly's bell rang in their order, and the first line of a spring song that every nursery sings, which
    /// the hedgehog's tune ran from its second beat. Eight more were found when the finished score was compared
    /// with several hundred known tunes and signals, in the home song, in the butterfly's half close and close
    /// and in the hedgehog's half close; they are held out in the same way (`checkNoRewrittenFigure`). Rules
    /// catch only what somebody has noticed.
    ///
    /// A melody that loops is followed by its own beginning, so the rules about notes in a row also hold across
    /// the seam of a lead and of the counter-line.
    private static func checkComposerRules(_ c: LogicChecker) {
        checkStemNotes(c)
        let lines = melodyLines()
        c.equal(lines.count, 18, "Melodic lines under the composer's rules")
        for line in lines {
            // Rule 1: every voice stays in its range.
            let outside = line.notes.first { !line.range.contains($0.tone) }
            c.check(outside == nil, "Rule 1: \(line.name) leaves its range \(line.range) with tone \(outside?.tone ?? 0) in bar \((outside?.bar ?? 0) + 1)")
            // Rule 2: at most seven onsets in a bar of a melody, two in the counter-line.
            let limit = line.name == "the answer" ? 2 : 7
            let fullest = (0..<line.bars).map { bar in line.notes.filter { $0.bar == bar }.count }.max() ?? 0
            c.check(fullest <= limit, "Rule 2: \(line.name) has \(fullest) onsets in one bar, more than \(limit)")
            c.check(line.notes.allSatisfy { (0..<line.bars).contains($0.bar) }, "Rule 2: \(line.name) has a note outside its \(line.bars) bars")
            checkStrongBeats(c, line)
            checkNotACount(c, line)
            checkNoKnownFigure(c, line)
            checkNoChimeOrSong(c, line)
            checkNoRewrittenFigure(c, line)
        }
        for song in GardenSong.allCases {
            let lead = Songbook.lead(song)
            let name = "the \(song.rawValue) lead"
            // Rule 3: every four-bar phrase of a lead ends on C, E or G, and the lead itself on C.
            for phrase in 0..<4 {
                let last = lead.last { $0.bar / 4 == phrase }
                c.check(last.map { [0, 2, 3].contains(scaleStep($0.tone)) } ?? false,
                        "Rule 3: bars \(4 * phrase + 1) to \(4 * phrase + 4) of \(name) must end on C, E or G, not on \(last.map { scaleStepNames[scaleStep($0.tone)] } ?? "nothing")")
            }
            c.check(lead.last.map { scaleStep($0.tone) == 0 } ?? false, "Rule 3: \(name) must end on C")
            // Rule 5: nothing starts in the last beat of the loop, so the seam carries only tails.
            c.check(!lead.contains { $0.bar == StemRole.lead.bars - 1 && $0.sixteenth >= 12 }, "Rule 5: \(name) has an onset in the last beat of its loop")
            // Rule 8: the third four bars are not the first four again.
            let opening = lead.filter { $0.bar < 4 }
            let third = lead.filter { (8..<12).contains($0.bar) }.map { ScoreNote(bar: $0.bar - 8, sixteenth: $0.sixteenth, tone: $0.tone, length: $0.length) }
            c.check(opening != third, "Rule 8: bars 9 to 12 of \(name) must differ from bars 1 to 4")
        }
        for song in GardenSong.allCases where song != .home {
            // Rule 3: a tune's close ends on C.
            c.check(Songbook.cadence(song, close: true).last.map { scaleStep($0.tone) == 0 } ?? false, "Rule 3: the \(song.rawValue)'s close must end on C")
            // Rule 6: every cell of a tune is a small figure: at least two onsets, and a leap or a repeated pitch.
            for cell in 0..<4 {
                let tones = Songbook.motif(song).filter { ($0.bar * 16 + $0.sixteenth) / 8 == cell }.map { $0.tone }
                c.check(tones.count >= 2, "Rule 6: cell \(cell + 1) of the \(song.rawValue)'s tune has \(tones.count) onsets, fewer than two")
                let figure = zip(tones, tones.dropFirst()).contains { abs($0 - $1) >= 2 || $0 == $1 }
                c.check(figure, "Rule 6: cell \(cell + 1) of the \(song.rawValue)'s tune needs a leap of two scale steps or a repeated pitch")
            }
        }
        // Rule 5 and rule 8 for the counter-line: a silent last beat, and at least four whole bars of rest.
        c.check(!Songbook.answer.contains { $0.bar == StemRole.answer.bars - 1 && $0.sixteenth >= 12 }, "Rule 5: the answer has an onset in the last beat of its loop")
        let restBars = (0..<StemRole.answer.bars).filter { bar in !Songbook.answer.contains { $0.bar == bar } }
        c.check(restBars.count >= 4, "Rule 8: the answer must rest for at least four whole bars, it rests in \(restBars.count)")
        // Rule 8 for the heartbeat: its third cycle of four bars is thinner than its first.
        let pulse = Songbook.notes(of: .pulse, lead: .home)
        let firstCycle = pulse.filter { $0.bar < 4 }
        let thirdCycle = pulse.filter { $0.bar >= 8 }.map { ScoreNote(bar: $0.bar - 8, sixteenth: $0.sixteenth, tone: $0.tone, length: $0.length) }
        c.check(firstCycle != thirdCycle, "Rule 8: the third cycle of the pulse must differ from its first")
    }

    /// Rules 1, 2 and 9 on the notes of every stem: real tones only, none above 1,600 Hz, no count voice, no low
    /// wooden C, every note inside its bar, and no more onsets in a bar than the stem may have.
    private static func checkStemNotes(_ c: LogicChecker) {
        for role in StemRole.allCases {
            for song in role == .lead ? GardenSong.allCases : [.home] {
                let name = role == .lead ? "the \(song.rawValue) lead" : "the \(role) stem"
                let notes = Songbook.notes(of: role, lead: song)
                let voice = Songbook.voice(of: role, lead: song)
                c.check(!notes.isEmpty, "\(name) has notes")
                c.check(notes.allSatisfy { GardenScale.tones.contains($0.tone) }, "Rule 1: every pitch of \(name) must be a tone of the scale")
                c.check(voice.map { !countVoices.contains($0) } ?? true, "Rule 1: \(name) must not play on a count voice")
                // C4 on a struck voice is the ten note's pitch; the pad's low C is a plain sine and no voice.
                c.check(voice == nil || !notes.contains { $0.tone == 5 }, "Rule 1: \(name) must not strike C4")
                let highest = notes.map { GardenScale.hertz($0.tone) }.max() ?? 0
                c.check(highest <= 1_600, "Rule 9: \(name) has a fundamental at \(highest) Hz, above 1,600 Hz")
                // Rule 2: nothing finer than a sixteenth, every note inside its bar and its stem.
                c.check(notes.allSatisfy { (0..<role.bars).contains($0.bar) && (0..<16).contains($0.sixteenth) && $0.length >= 1 && $0.sixteenth + $0.length <= 16 },
                        "Rule 2: every note of \(name) must lie inside a bar of the stem")
                var apart = true, fullest = 0, chords = 0
                for bar in 0..<role.bars {
                    let inBar = notes.filter { $0.bar == bar }
                    let starts = Set(inBar.map { $0.sixteenth })
                    fullest = max(fullest, starts.count)
                    if role == .ground {
                        // One chord: every tone of the bar starts on its first sixteenth and lasts the bar.
                        if starts == [0] && inBar.count >= 3 && inBar.allSatisfy({ $0.length == 16 }) { chords += 1 }
                    } else {
                        // A single line: no two notes start together, and none starts before the last one's written end.
                        for (note, next) in zip(inBar, inBar.dropFirst()) where next.sixteenth < note.sixteenth + note.length { apart = false }
                    }
                }
                c.check(apart, "Rule 2: two notes of \(name) start closer than a sixteenth or overlap")
                switch role {
                case .ground: c.equal(chords, role.bars, "Rule 2: the ground has exactly one chord in every bar")
                case .pulse: c.check(fullest <= 3, "Rule 2: the pulse has \(fullest) onsets in one bar, more than 3")
                case .lead: c.check(fullest <= 7, "Rule 2: \(name) has \(fullest) onsets in one bar, more than 7")
                case .answer: c.check(fullest <= 2, "Rule 2: the answer has \(fullest) onsets in one bar, more than 2")
                case .air: c.check(fullest <= 1, "Rule 2: the air has \(fullest) bells in one bar, more than 1")
                }
            }
        }
        // The ground follows the harmony: every chord holds its bar's root.
        let ground = Songbook.notes(of: .ground, lead: .home)
        for bar in 0..<StemRole.ground.bars {
            c.check(ground.contains { $0.bar == bar && scaleStep($0.tone) == harmonyRoots[bar % 4] },
                    "The ground's chord in bar \(bar + 1) must hold the root \(scaleStepNames[harmonyRoots[bar % 4]])")
        }
        // Each shared stem has the voice it was written for, whichever song leads: the pad's sines are no voice.
        for song in GardenSong.allCases {
            c.equal([StemRole.ground, .pulse, .answer, .air].map { Songbook.voice(of: $0, lead: song) }, [nil, .mallet, .kalimba, .bell],
                    "The voices of the ground, the pulse, the answer and the air beside the \(song.rawValue) lead")
        }
        // The air: six bells, none above G6, and no shaker on a sixteenth that holds a bell or another shaker.
        let bells = Songbook.notes(of: .air, lead: .home)
        c.equal(bells.map { $0.tone }, Songbook.airBells, "The air stem rings its six bells in turn")
        c.equal(bells.map { $0.bar * 16 + $0.sixteenth }, (0..<6).map { (2 * $0 + 1) * 16 + 10 }, "A bell in every second bar, an eighth after beat 3")
        c.check(Songbook.airBells.allSatisfy { GardenScale.hertz($0) <= 1_600 }, "Rule 9: no bell of the air above 1,600 Hz")
        let shakers = Songbook.shakers
        var places = Set(bells.map { $0.bar * 16 + $0.sixteenth })
        var separate = true
        for hit in shakers where !places.insert(hit.bar * 16 + hit.sixteenth).inserted { separate = false }
        c.check(separate, "Rule 2: two sounds of the air start on the same sixteenth")
        let ghosts = shakers.filter { $0.isGhost }
        let steady: [Int] = shakers.filter { !$0.isGhost }.map { $0.bar * 16 + $0.sixteenth }
        var expected: [Int] = []
        for bar in 0..<StemRole.air.bars { expected += [bar * 16 + 4, bar * 16 + 12] }
        c.equal(steady, expected, "A shaker on sixteenths 4 and 12 of every bar")
        let ghostPlaces: Set<Int> = [2, 6, 10, 14]
        c.check(ghosts.allSatisfy { ghostPlaces.contains($0.sixteenth) && $0.bar >= 0 && $0.bar < StemRole.air.bars },
                "Ghost shakers only on sixteenths 2, 6, 10 and 14")
        c.equal(ghosts.count, 12, "Ghost shakers on a quarter of their 48 places")
        // No phrase uses a count voice either: a guide plays its own voice, and the final chord is a bell.
        for song in GardenSong.allCases {
            c.check(!countVoices.contains(song.voice), "Rule 1: the \(song.rawValue) song must not play on a count voice")
        }
        c.check(!countVoices.contains(Songbook.finalChordVoice), "Rule 1: the final chord must not play on a count voice")
        c.check(Songbook.finalChord.allSatisfy { GardenScale.tones.contains($0) }, "Rule 1: the final chord holds tones of the scale")
    }

    /// Rule 4: on beat 1 of a C bar or an A bar no D, on beat 1 of a G bar no C.
    private static func checkStrongBeats(_ c: LogicChecker, _ line: MelodyLine) {
        let clash = line.notes.first { note in
            guard note.sixteenth == 0 else { return false }
            let root = harmonyRoots[(line.firstBar + note.bar) % 4]
            return root == 3 ? scaleStep(note.tone) == 0 : scaleStep(note.tone) == 1
        }
        c.check(clash == nil, "Rule 4: \(line.name) starts bar \((clash?.bar ?? 0) + 1) on \(clash.map { scaleStepNames[scaleStep($0.tone)] } ?? "") against the harmony")
    }

    /// Rule 6: no three notes in a row of equal length that rise by one scale step each, and no C5 followed
    /// directly by D5: either would sound like the beginning of a count.
    private static func checkNotACount(_ c: LogicChecker, _ line: MelodyLine) {
        let notes = line.sequence(continuedBy: 2)
        var steps = false, opening = false
        for index in notes.indices.dropLast() {
            let first = notes[index], second = notes[index + 1]
            if first.tone == 10 && second.tone == 11 { opening = true }
            guard index + 2 < notes.count else { continue }
            let third = notes[index + 2]
            if first.length == second.length && second.length == third.length
                && second.tone == first.tone + 1 && third.tone == second.tone + 1 { steps = true }
        }
        c.check(!steps, "Rule 6: \(line.name) has three notes of equal length that rise step by step")
        c.check(!opening, "Rule 6: \(line.name) has C5 followed directly by D5")
    }

    /// Rules 7 and 7b: not the playground chant (the steps G A G E, G E A G or E A G E in a row, in any octave)
    /// and not the three-note station chime (from a G up four scale tones to E and down two to C).
    private static func checkNoKnownFigure(_ c: LogicChecker, _ line: MelodyLine) {
        let notes = line.sequence(continuedBy: 3)
        let steps = notes.map { scaleStep($0.tone) }
        let chants = [[3, 4, 3, 2], [3, 2, 4, 3], [2, 4, 3, 2]]
        var chant = false, chime = false
        for index in notes.indices {
            if index + 3 < notes.count && chants.contains(Array(steps[index...(index + 3)])) { chant = true }
            if index + 2 < notes.count && steps[index] == 3
                && notes[index + 1].tone == notes[index].tone + 4 && notes[index + 2].tone == notes[index + 1].tone - 2 { chime = true }
        }
        c.check(!chant, "Rule 7: \(line.name) contains the chant G A G E, G E A G or E A G E")
        c.check(!chime, "Rule 7b: \(line.name) contains the figure G, up to E, down to C")
    }

    /// Not the clock chime and not the spring song, both read with a repeated note counted once, so that a note
    /// struck twice does not hide the figure.
    ///
    /// The chime has four notes, mi, re, do and the sol below them, and rings them in five orders; each is
    /// given here by the scale step of its first note and its three moves in tones of the scale. The song's
    /// first line climbs do, mi, sol, do and turns la, do, la, sol; what gives it away is the turn, so the two
    /// runs of five notes that hold the turn are held out, in any octave.
    private static func checkNoChimeOrSong(_ c: LogicChecker, _ line: MelodyLine) {
        var notes: [ScoreNote] = []
        for note in line.sequence(continuedBy: 8) where notes.last?.tone != note.tone { notes.append(note) }
        let steps = notes.map { scaleStep($0.tone) }
        let chimeOrders: [(first: Int, moves: [Int])] =
            [(2, [-1, -1, -2]), (0, [2, -1, -3]), (0, [1, 1, -2]), (2, [-2, 1, -3]), (3, [3, 1, -2])]
        let songTurns = [[3, 0, 4, 0, 4], [0, 4, 0, 4, 3]]
        var chime = false, song = false
        for index in notes.indices {
            if index + 3 < notes.count {
                let moves = (0..<3).map { notes[index + $0 + 1].tone - notes[index + $0].tone }
                if chimeOrders.contains(where: { $0.first == steps[index] && $0.moves == moves }) { chime = true }
            }
            if index + 4 < notes.count && songTurns.contains(Array(steps[index...(index + 4)])) { song = true }
        }
        c.check(!chime, "Not the clock chime: \(line.name) rings mi, re, do and the low sol in one of the chime's five orders")
        c.check(!song, "Not the spring song: \(line.name) contains the turn sol do la do la or do la do la sol")
    }

    /// Not the eight figures that the finished score ran into and that were rewritten. A figure is given by the
    /// scale step of its first note (C 0, D 1, E 2, G 3, A 4) and its moves in tones of the scale, so it is
    /// found in any octave. Seven are read with a repeated note counted once; the five tones have a repeated
    /// note of their own and are read note by note.
    ///
    /// Five stood in four bars of the home song. Its seventh bar climbed mi, sol, do and fell la, sol:
    /// children's songs of several countries open or go on with those five notes, and with the do before them
    /// they were the head of the spring song. Its eleventh bar went do, re, do, la, sol down to the mi of the
    /// twelfth: the first line of a song about a loved one over the ocean. Its fifteenth went sol, mi, re after
    /// do, mi and before another mi: with the counter-line's do after the re that began like a morning piece
    /// everybody knows, and an anthem has mi, sol, mi, re, mi in the same lengths. And its last bar went mi, do
    /// after the long re: with the do and the sol that open the song again, re, mi, do, do, sol are the five
    /// tones of a film about visitors from space. The sixth stood in the butterfly's half close, which ended
    /// its flutter sol, do, sol, do on the mi above: the thinking tune of a television quiz in its own rhythm,
    /// and the second bar of a serenade. The seventh was the butterfly's close, which fell mi, re, do, la, sol
    /// and came home la, do: the signature tune of a television series for small children with one note moved
    /// a step (the scale has no ti), on that tune's own beats, and note for note the cadence of a Korean folk
    /// song. The eighth stood in the hedgehog's half close, which went sol, mi, up to do and down la, sol
    /// with the sol held: five notes in a row from the first line of a Christmas song about a reindeer that
    /// every child knows, in nearly that song's rhythm.
    private static func checkNoRewrittenFigure(_ c: LogicChecker, _ line: MelodyLine) {
        let written = line.sequence(continuedBy: 8)
        var once: [ScoreNote] = []
        for note in written where once.last?.tone != note.tone { once.append(note) }
        let figures: [(first: Int, moves: [Int], repeats: Bool, message: String)] = [
            (2, [1, 2, -1, -1], false, "Not the swallow's song: \(line.name) climbs mi, sol, do and falls la, sol"),
            (0, [1, -1, -1, -1, -1], false, "Not the ocean song: \(line.name) goes do, re, do, la, sol, mi"),
            (0, [2, 1, -1, -1], false, "Not the morning piece: \(line.name) goes do, mi, sol, mi, re"),
            (2, [1, -1, -1, 1], false, "Not the anthem: \(line.name) goes sol, mi, re between two mi"),
            (1, [1, -2, 0, 3], true, "Not the five tones: \(line.name) goes re, mi, do and from the same do up to sol"),
            (3, [2, -2, 2, 2], false, "Not the quiz tune: \(line.name) ends the flutter sol, do, sol, do on the mi above"),
            (2, [-1, -1, -1, -1, 1, 1], false, "Not the series theme: \(line.name) falls mi, re, do, la, sol and closes la, do"),
            (3, [-1, 3, -1, -1], false, "Not the reindeer song: \(line.name) goes sol, mi, up to do and down la, sol"),
        ]
        for figure in figures {
            let notes = figure.repeats ? written : once
            let found = notes.indices.contains { start in
                start + figure.moves.count < notes.count && scaleStep(notes[start].tone) == figure.first
                    && figure.moves.indices.allSatisfy { notes[start + $0 + 1].tone - notes[start + $0].tone == figure.moves[$0] }
            }
            c.check(!found, figure.message)
        }
    }

    // MARK: The garden's music: the rendered stems

    /// The nine stems as they were rendered, with what the level checks need of each. The four shared stems come
    /// first (ground, pulse, answer, air), then the five leads in the order of `GardenSong`.
    private struct RenderedBed {
        var samples: [[Float]] = []
        var slots: [[Float]] = []          // the largest magnitude in each window of 1,875 frames
        var folds: [[Float]] = []          // the stem laid over itself in pieces of four bars and added up
        var meanSquare: [Double] = []
        var highShare: [Double] = []       // the share of the energy at and above 5 kHz

        /// The places of the five stems of a song in `samples`, in the order of `StemRole`.
        func stems(lead: GardenSong) -> [Int] {
            [0, 1, 4 + (GardenSong.allCases.firstIndex(of: lead) ?? 0), 2, 3]
        }

        /// True when all nine stems are there with their lengths; the levels cannot be measured otherwise.
        var isComplete: Bool {
            let frames = [StemRole.ground, .pulse, .answer, .air].map { $0.frames } + GardenSong.allCases.map { _ in StemRole.lead.frames }
            return samples.map { $0.count } == frames
        }
    }

    /// Every stem rendered once: its exact length, finite samples, no offset, a seam that is no larger than the
    /// steps inside the stem, the same samples on every run, and nothing shrill.
    private static func checkRenderedStems(_ c: LogicChecker) -> RenderedBed {
        var bed = RenderedBed()
        var list: [(name: String, role: StemRole, song: GardenSong)] =
            [("the ground", .ground, .home), ("the pulse", .pulse, .home), ("the answer", .answer, .home), ("the air", .air, .home)]
        list += GardenSong.allCases.map { ("the \($0.rawValue) lead", .lead, $0) }
        c.equal(StemRole.allCases.map { $0.frames }, [720_000, 720_000, 960_000, 1_200_000, 720_000], "Stem lengths in frames")
        // Any two stems of different lengths have the four bars of the harmony as their common period.
        for first in StemRole.allCases {
            for second in StemRole.allCases where first.frames != second.frames {
                var common = first.frames, rest = second.frames
                while rest != 0 { (common, rest) = (rest, common % rest) }
                c.equal(common, stemPeriod, "The common period of the \(first) and the \(second) stem")
            }
        }
        // The renderer keeps one sound per pitch for the struck voices: their notes must not depend on `hold`.
        for voice in [ToneVoice.kalimba, .mallet, .bell, .pluck] {
            c.check(ToneRecipes.note(voice, tone: 12, hold: 0.1) == ToneRecipes.note(voice, tone: 12, hold: 1.5),
                    "A note of the struck voice \(voice.rawValue) must not depend on how long it is held")
        }
        for stem in list {
            let samples = StemRenderer.render(stem.role, lead: stem.song)
            c.equal(samples.count, stem.role.frames, "Frames of \(stem.name)")
            var peak: Float = 0, inner: Float = 0, finite = true
            var sum = 0.0, squares = 0.0
            var fold = [Float](repeating: 0, count: stemPeriod)
            samples.withUnsafeBufferPointer { source in
                fold.withUnsafeMutableBufferPointer { folded in
                    guard let values = source.baseAddress, let pieces = folded.baseAddress, source.count > 0 else { return }
                    var index = 0, place = 0
                    var last: Float = values[0]
                    while index < source.count {
                        let value = values[index]
                        if !value.isFinite { finite = false }
                        if abs(value) > peak { peak = abs(value) }
                        if abs(value - last) > inner { inner = abs(value - last) }
                        last = value
                        sum += Double(value)
                        squares += Double(value) * Double(value)
                        pieces[place] += value
                        index += 1
                        place += 1
                        if place == stemPeriod { place = 0 }
                    }
                }
            }
            let count = Double(max(1, samples.count))
            c.check(finite, "\(stem.name) holds only finite samples")
            c.check(peak > 0, "\(stem.name) is not silent")
            c.check(abs(sum / count) <= 0.01 * Double(peak), "\(stem.name) has an offset of \(sum / count)")
            let seam = abs((samples.first ?? 0) - (samples.last ?? 0))
            c.check(seam <= inner, "\(stem.name) would click at its seam: a step of \(seam) against \(inner) inside")
            // Reproducible: the first two bars rendered alone, twice, are identical, and they are the stem's own
            // opening (apart from the mean, which is removed from what was rendered).
            var opening = [Float](repeating: 0, count: 120_000), again = [Float](repeating: 1, count: 120_000)
            opening.withUnsafeMutableBufferPointer { StemRenderer.render(stem.role, lead: stem.song, into: $0) }
            again.withUnsafeMutableBufferPointer { StemRenderer.render(stem.role, lead: stem.song, into: $0) }
            c.check(opening == again, "\(stem.name) must be reproducible")
            var drift: Float = 0
            let shift = (samples.first ?? 0) - opening[0]
            var index = 0
            while index < min(opening.count, samples.count) {
                drift = max(drift, abs(samples[index] - opening[index] - shift))
                index += 7
            }
            c.check(drift <= 0.000001, "The first two bars of \(stem.name) rendered alone differ from the stem by \(drift)")
            // Rule 9: nothing shrill. Only the shaker of the air has energy at and above 5 kHz.
            let high = ToneRecipes.energyShare(samples, above: 5_000)
            let allowed = stem.role == .air ? 0.03 : 0.001
            c.check(high < allowed, "Rule 9: \(stem.name) has \(100 * high) % of its energy at or above 5 kHz")
            bed.slots.append(samples.withUnsafeBufferPointer { StemRenderer.slotPeaks($0) })
            c.equal(bed.slots.last?.count ?? 0, stem.role.frames / 1_875, "Windows of \(stem.name)")
            c.check(bed.slots.last?.max() == peak, "The slot peaks of \(stem.name) hold its peak")
            bed.meanSquare.append(squares / count)
            bed.highShare.append(high)
            bed.folds.append(fold)
            bed.samples.append(samples)
        }
        for first in 4..<bed.samples.count {
            for second in (first + 1)..<bed.samples.count {
                c.check(bed.samples[first] != bed.samples[second], "\(list[first].name) and \(list[second].name) must differ")
            }
        }
        // A buffer of another length is filled safely: nothing is written beyond a short one, and a long one is
        // silent after the loop.
        var long = [Float](repeating: 1, count: StemRole.pulse.frames + 64)
        long.withUnsafeMutableBufferPointer { StemRenderer.render(.pulse, lead: .home, into: $0) }
        c.check(long.suffix(64).allSatisfy { $0 == 0 } && Array(long.prefix(StemRole.pulse.frames)) == bed.samples[1],
                "A buffer longer than the stem holds the stem and then silence")
        c.equal(StemRenderer.slotPeaks(UnsafeBufferPointer(start: nil, count: 0)).count, 0, "No slot peaks of nothing")
        c.equal([Float](repeating: 0.5, count: 10).withUnsafeBufferPointer { StemRenderer.slotPeaks($0, window: 4) }, [0.5, 0.5, 0.5],
                "A last window that is not full still has its peak")
        c.equal([Float](repeating: 0.5, count: 10).withUnsafeBufferPointer { StemRenderer.slotPeaks($0, window: Int.max) }, [0.5],
                "A window larger than the samples is one window")
        checkStemsOnTheGrid(c, bed)
        c.equal([Float](repeating: 0.5, count: 10).withUnsafeBufferPointer { StemRenderer.slotPeaks($0, window: 0).count + StemRenderer.slotPeaks($0, window: -4).count }, 0,
                "No slot peaks for a window of no size")
        return bed
    }

    /// The stems play the score where it is written: on the grid of 3,750 frames to a sixteenth, which the count
    /// notes and the guides' bobs share. Wherever a note enters after everything before it has rung out, the stem
    /// is silent just before the note and sounds at once with it. The levels alone would not show a stem whose
    /// notes had slipped or gone missing: every other check bounds them from above.
    private static func checkStemsOnTheGrid(_ c: LogicChecker, _ bed: RenderedBed) {
        guard bed.isComplete else { return }
        let sixteenth = 3_750
        c.check(abs(Double(sixteenth) / GardenScale.sampleRate - NumberTones.sixteenth) < 0.000001, "A sixteenth of the bed is the sixteenth of the count notes")
        // How long a note sounds from its onset, at most: no struck note of the bed rings for two seconds; the
        // reed is held for 92 % of its written length and dies away within a quarter of a second.
        func ring(_ voice: ToneVoice?, _ note: ScoreNote) -> Int {
            voice == .reed ? Int(0.92 * Double(note.length * sixteenth)) + 5_513 : 44_100
        }
        /// The loudest sample in `count` frames from `start`, read round the loop.
        func loudest(_ samples: [Float], from start: Int, count: Int) -> Float {
            var peak: Float = 0
            var frame = ((start % samples.count) + samples.count) % samples.count
            for _ in 0..<count {
                peak = max(peak, abs(samples[frame]))
                frame += 1
                if frame == samples.count { frame = 0 }
            }
            return peak
        }
        var stems: [(name: String, place: Int, role: StemRole, song: GardenSong)] =
            [("the pulse", 1, .pulse, .home), ("the answer", 2, .answer, .home)]
        for (index, song) in GardenSong.allCases.enumerated() { stems.append(("the \(song.rawValue) lead", 4 + index, .lead, song)) }
        for stem in stems {
            let samples = bed.samples[stem.place]
            let peak = bed.slots[stem.place].max() ?? 0
            let notes = Songbook.notes(of: stem.role, lead: stem.song)
            let voice = Songbook.voice(of: stem.role, lead: stem.song)
            var entries = 0, onGrid = true
            for (index, note) in notes.enumerated() {
                let start = (note.bar * 16 + note.sixteenth) * sixteenth
                // The frame at which every other note has rung out, those at the loop's end included.
                var free = Int.min
                for (other, earlier) in notes.enumerated() where other != index {
                    var begin = (earlier.bar * 16 + earlier.sixteenth) * sixteenth
                    if begin >= start { begin -= stem.role.frames }
                    free = max(free, begin + ring(voice, earlier))
                }
                guard start - free >= 1_000 else { continue }
                entries += 1
                if loudest(samples, from: start - 1_000, count: 1_000) > 0.02 * peak || loudest(samples, from: start, count: 1_875) < 0.25 * peak {
                    onGrid = false
                }
            }
            c.check(entries >= 2, "\(stem.name) has \(entries) notes that enter in silence, too few to hold it to the grid")
            c.check(onGrid, "\(stem.name) does not sound its notes where they are written")
        }
        // The air's shakers are noise, not notes. The one on beat 2 of a bar that will ring a bell enters in
        // silence: the bell of two bars before has rung out and that bar's own comes later.
        let air = bed.samples[3]
        let airPeak = bed.slots[3].max() ?? 0
        var shaken = true
        for bar in stride(from: 1, to: StemRole.air.bars, by: 2) {
            let start = (bar * 16 + 4) * sixteenth
            if loudest(air, from: start - 1_000, count: 1_000) > 0.02 * airPeak || loudest(air, from: start, count: 1_875) < 0.1 * airPeak { shaken = false }
        }
        c.check(shaken, "The air does not sound its shaker on beat 2 where it is written")
        // The ground has no strike: a chord swells for a second, from half a second before its bar. It shows at the A4,
        // which only the second chord of every four holds: nothing of it sounds until then, about a third of it is
        // there in the last quarter second before the bar, and all of it later in the bar.
        var padEnters = true
        for bar in stride(from: 1, to: StemRole.ground.bars, by: 4) {
            let start = bar * 60_000, quarter = 5_512
            func level(from frame: Int) -> Double {
                ToneRecipes.level(of: Array(bed.samples[0][frame..<(frame + quarter)]), at: GardenScale.hertz(9), sampleRate: GardenScale.sampleRate)
            }
            let full = level(from: start + 4 * quarter)
            let before = level(from: start - 3 * quarter) / full, entering = level(from: start - quarter) / full
            if full == 0 || before > 0.08 || entering < 0.2 || entering > 0.45 { padEnters = false }
        }
        c.check(padEnters, "The ground's chords do not enter half a second before their bars")
    }

    // MARK: The garden's music: the levels of the mixes

    /// Four bars in frames: the period that any two stems of different lengths have in common.
    private static let stemPeriod = 240_000
    /// The windows of the whole cycle: the stems are 384, 512 and 640 windows long and meet again after 7,680,
    /// which are 240 bars.
    private static let bedCycleSlots = 7_680

    /// The mean of the product of two stems over the whole cycle in which both repeat.
    ///
    /// Two stems of one length meet sample by sample. Two of different lengths meet in every combination of
    /// positions that agree modulo their common period, each equally often, so the sum of their products over
    /// the cycle is the sum of the products of the two stems folded to that period.
    private static func meanProduct(_ first: Int, _ second: Int, in bed: RenderedBed) -> Double {
        let sameLength = bed.samples[first].count == bed.samples[second].count
        let one = sameLength ? bed.samples[first] : bed.folds[first]
        let other = sameLength ? bed.samples[second] : bed.folds[second]
        var sum = 0.0
        one.withUnsafeBufferPointer { a in
            other.withUnsafeBufferPointer { b in
                guard let left = a.baseAddress, let right = b.baseAddress else { return }
                var index = 0
                while index < min(a.count, b.count) {
                    sum += Double(left[index]) * Double(right[index])
                    index += 1
                }
            }
        }
        // The cycle is as long as the least common multiple of the two lengths.
        let cycle = sameLength ? Double(one.count) : Double(bed.samples[first].count) / Double(stemPeriod) * Double(bed.samples[second].count)
        return sum / cycle
    }

    /// What one mix was measured at.
    private struct MixLevel {
        var bound: Float = 0        // the largest sum over the stems of gain x the stem's peak in a window
        var peak: Float = 0         // the same, with the exact sample sum in every window whose bound is above the ceiling
        var rmsSum = 0.0            // the sum over the stems of gain x RMS
        var highShare = 0.0         // at most this share of the mix's energy lies at and above 5 kHz
    }

    /// Measures a mix of five stems over the whole cycle of 240 bars, from the stems' windows.
    private static func mixLevel(of volume: [Float], stems: [Int], bed: RenderedBed, products: inout [[Double?]]) -> MixLevel {
        var result = MixLevel()
        let sounding = stems.indices.filter { volume[$0] != 0 }
        var bounds = [Float](repeating: 0, count: bedCycleSlots)
        for index in sounding {
            let gain = volume[index]
            bed.slots[stems[index]].withUnsafeBufferPointer { source in
                bounds.withUnsafeMutableBufferPointer { out in
                    guard let slots = source.baseAddress, let sums = out.baseAddress else { return }
                    var slot = 0, place = 0
                    while slot < bedCycleSlots {
                        sums[slot] += gain * slots[place]
                        slot += 1
                        place += 1
                        if place == source.count { place = 0 }
                    }
                }
            }
        }
        for slot in 0..<bedCycleSlots {
            let bound = bounds[slot]
            result.bound = max(result.bound, bound)
            guard bound > bedCeiling else {
                result.peak = max(result.peak, bound)
                continue
            }
            // The stems' peaks need not coincide inside the window: add the samples themselves.
            var window = [Float](repeating: 0, count: 1_875)
            for index in sounding {
                let samples = bed.samples[stems[index]]
                let start = (slot % (samples.count / 1_875)) * 1_875
                for frame in 0..<1_875 { window[frame] += volume[index] * samples[start + frame] }
            }
            result.peak = max(result.peak, window.reduce(0) { max($0, abs($1)) })
        }
        // Loudness as a sum of the stems' own, and the mix's own energy from the stems' products.
        var energy = 0.0, high = 0.0
        for index in sounding {
            let place = stems[index]
            result.rmsSum += Double(volume[index]) * bed.meanSquare[place].squareRoot()
            high += Double(volume[index]) * (bed.highShare[place] * bed.meanSquare[place]).squareRoot()
            for other in sounding {
                let second = stems[other]
                let product: Double
                if place == second {
                    product = bed.meanSquare[place]
                } else if let known = products[min(place, second)][max(place, second)] {
                    product = known
                } else {
                    product = meanProduct(place, second, in: bed)
                    products[min(place, second)][max(place, second)] = product
                }
                energy += Double(volume[index]) * Double(volume[other]) * product
            }
        }
        // The high parts of the stems can at most add up in step, which bounds the high part of the mix.
        result.highShare = energy > 0 ? high * high / energy : 0
        return result
    }

    /// Every row of the mix table, for every lead, with and without resting, dozing and a phrase, and with 0 to 4
    /// leaves: the bed's peak, its bound in a task, the room it leaves a guide's phrase, and its loudness alone
    /// and under speech. The same holds at the tops of the two loudness levers, so the ranges that the levers
    /// are documented with are true of the code.
    private static func checkBedLevels(_ c: LogicChecker, _ bed: RenderedBed) {
        c.check(bed.isComplete, "The levels of the bed can only be measured on nine stems of the right lengths")
        guard bed.isComplete else { return }
        // The levels are proven with lead and counter-line playing, also when the app is shipped with them
        // muted: a muted mix only leaves stems out, and whoever takes the lever back must find the bed proven.
        let shippedMuted = MixTable.leadsMuted
        MixTable.leadsMuted = false
        defer { MixTable.leadsMuted = shippedMuted }
        var products = [[Double?]](repeating: [Double?](repeating: nil, count: bed.samples.count), count: bed.samples.count)
        // The folding that the energies of the mixes rest on, against the plain sum over the 48 bars after which
        // the ground and the home lead are both back at their start.
        var plain = 0.0
        let ground = bed.samples[0], lead = bed.samples[4]
        let together = ground.count / stemPeriod * lead.count
        ground.withUnsafeBufferPointer { a in
            lead.withUnsafeBufferPointer { b in
                guard let left = a.baseAddress, let right = b.baseAddress else { return }
                var index = 0, first = 0, second = 0
                while index < together {
                    plain += Double(left[first]) * Double(right[second])
                    index += 1
                    first += 1
                    second += 1
                    if first == a.count { first = 0 }
                    if second == b.count { second = 0 }
                }
            }
        }
        let folded = meanProduct(0, 4, in: bed)
        let scale = (bed.meanSquare[0] * bed.meanSquare[4]).squareRoot()
        c.check(abs(plain / Double(together) - folded) <= 0.000001 * scale,
                "The product of the ground and the home lead over their common cycle is \(plain / Double(together)), folded \(folded)")
        let levers: [(name: String, bedTrim: Float?, taskGround: Float?)] =
            [("as shipped", nil, nil), ("with the pad raised to 1.7", 0.80, 1.7), ("with the trim at 1.0", 1.0, 1.0)]
        for lever in levers {
            var measured: [[Float]: MixLevel] = [:]
            for song in GardenSong.allCases {
                var places: [MusicPlace] = [.home, .chooser, .map(song)]
                for phase in [TaskPhase.fresh, .working, .solved] {
                    for leaves in 0...4 { places.append(.task(phase, leaves: leaves)) }
                }
                places += [.card, .ending]
                for place in places {
                    for flags in 0..<8 {
                        let resting = flags & 1 != 0, dozing = flags & 2 != 0, phrase = flags & 4 != 0
                        let mix: StemMix
                        if let bedTrim = lever.bedTrim, let taskGround = lever.taskGround {
                            mix = MixTable.mix(for: place, resting: resting, dozing: dozing, phrase: phrase, bedTrim: bedTrim, taskGround: taskGround)
                        } else {
                            mix = MixTable.mix(for: place, resting: resting, dozing: dozing, phrase: phrase)
                        }
                        let lead = MixTable.lead(for: place, current: song)
                        let volume = StemRole.allCases.map { mix[$0] }
                        // A silent lead makes every song the same mix: measure each distinct mix once.
                        let key = volume + [mix[.lead] == 0 ? -1 : Float(GardenSong.allCases.firstIndex(of: lead) ?? 0)]
                        let level: MixLevel
                        if let known = measured[key] {
                            level = known
                        } else {
                            level = mixLevel(of: volume, stems: bed.stems(lead: lead), bed: bed, products: &products)
                            measured[key] = level
                        }
                        let name = "\(place)\(resting ? ", resting" : "")\(dozing ? ", dozing" : "")\(phrase ? ", under a phrase" : "") with the \(lead.rawValue) lead, \(lever.name)"
                        if phrase {
                            c.check(level.bound + GuidePhrase.ceiling <= bedCeiling,
                                    "The bed at \(name) and a phrase may peak at \(level.bound + GuidePhrase.ceiling), above \(bedCeiling)")
                        } else if case .task = place {
                            c.check(level.bound <= MixTable.taskCeiling, "The bed at \(name) may peak at \(level.bound), above \(MixTable.taskCeiling)")
                        } else if place == .ending {
                            c.check(level.bound <= MixTable.taskCeiling, "The bed at \(name) may peak at \(level.bound), above \(MixTable.taskCeiling)")
                        } else {
                            c.check(level.peak <= bedCeiling, "The bed at \(name) peaks at \(level.peak), above \(bedCeiling)")
                        }
                        c.check(level.rmsSum <= 0.0200, "The bed at \(name) is too loud: its stems' RMS add up to \(level.rmsSum), above 0.0200")
                        c.check(level.rmsSum * Double(Ducking.duckedGain) <= 0.0050,
                                "The bed at \(name) is too loud under speech: \(level.rmsSum * Double(Ducking.duckedGain)), above 0.0050")
                        c.check(level.highShare < 0.001, "Rule 9: the mix at \(name) has up to \(100 * level.highShare) % of its energy at or above 5 kHz")
                    }
                }
            }
        }
        // The music and the count notes together: a tone plan may add its own ceiling to the bed's. (One plan:
        // while a new plan replaces a sounding one, the old one fades under it for 0.06 s, and the two together
        // can pass the ceiling of one by up to about 0.03.)
        c.check(MixTable.taskCeiling + TonePlan.ceiling <= 0.1031 + 0.000001, "Music and count notes in a task may peak above 0.1031 (-19.7 dBFS)")
        c.check(bedCeiling + TonePlan.ceiling <= 0.1262 + 0.000001, "Music and count notes outside a task may peak above 0.1262 (-18 dBFS)")
        c.check(GuidePhrase.ceiling <= 0.0300 && GuidePhrase.rmsCeiling <= 0.0126, "A guide's phrase may peak at 0.0300 and reach an RMS of 0.0126 at most")
        c.check(Ducking.duckedGain <= 0.16, "Under speech the bed is turned down to 0.16 at most")
    }

    /// The bed and everything else that is held as samples stays inside the memory that was planned for it.
    private static func checkBedMemory(_ c: LogicChecker, phraseBytes: [Int]) {
        let bed = StemRole.allCases.reduce(0) { $0 + $1.frames } * MemoryLayout<Float>.size
        c.equal(bed, 17_280_000, "Bytes of the bed: four shared stems and one lead")
        c.check(bed <= 18_000_000, "The bed must stay within 18,000,000 bytes")
        for (index, bytes) in phraseBytes.enumerated() {
            c.check(bytes <= 1_500_000, "The phrases of guide \(index + 1) take \(bytes) bytes, above 1,500,000")
        }
        // The other holders of samples: the count notes, the phrase cache (its budget is a constant of the engine
        // in GardenMusic.swift), two mixed tone plans of at most 5.5 s while one fades, and the cues at 44,100 Hz.
        let bank = ToneBank.render().byteCount
        let phraseCache = 1_500_000
        let plans = 2 * Int(5.5 * GardenScale.sampleRate) * MemoryLayout<Float>.size
        var cues = 0
        for cue in SoundCue.allCases {
            for variant in 0..<cue.variants { cues += SoundRecipes.samples(for: cue, variant: variant).count * MemoryLayout<Float>.size }
        }
        c.check(cues <= 756_756, "The cues take \(cues) bytes, above 756,756")
        c.check(bed + bank + phraseCache + plans + cues <= 23_500_000,
                "All samples together take \(bed + bank + phraseCache + plans + cues) bytes, above 23,500,000")
    }

    // MARK: The garden's music: the mix table

    /// The table of stem volumes, row by row, and the properties that keep the music from reacting to a wrong answer.
    private static func checkMixTable(_ c: LogicChecker) {
        func row(_ place: MusicPlace, resting: Bool = false, dozing: Bool = false, phrase: Bool = false, taskGround: Float = 1) -> [Float] {
            let mix = MixTable.mix(for: place, resting: resting, dozing: dozing, phrase: phrase, bedTrim: 1, taskGround: taskGround)
            return StemRole.allCases.map { mix[$0] }
        }
        func same(_ volumes: [Float], _ expected: [Float]) -> Bool {
            volumes.count == expected.count && zip(volumes, expected).allSatisfy { abs($0 - $1) < 0.000001 }
        }
        // The rows are read with the tunes playing. The lever that mutes them may be shipped either way (muted
        // is how a build goes out whose music nobody has heard yet), and the checks must pass both ways.
        let shippedMuted = MixTable.leadsMuted
        MixTable.leadsMuted = false
        defer { MixTable.leadsMuted = shippedMuted }
        let g: Float = 1.3
        c.check(same(row(.home), [1.0, 1.0, 1.0, 0.8, 0.8]), "Mix at home: \(row(.home))")
        c.check(same(row(.chooser), [1.0, 0.7, 0.8, 0, 0]), "Mix on the chooser: \(row(.chooser))")
        for song in GardenSong.allCases {
            c.check(same(row(.map(song)), [1.0, 1.0, 0.9, 0.6, 0.6]), "Mix on the \(song.rawValue) map: \(row(.map(song)))")
            c.check(same(row(.map(song), resting: true), [1.0, 1.0, 0, 0, 0.6]), "Mix on the \(song.rawValue) map while the lead rests")
        }
        let fresh: [[Float]] = [[g, 0, 0, 0, 0], [g, 0.6, 0, 0, 0], [g, 0.6, 0, 0, 0.35], [g, 0.6, 0, 0, 0.5], [g, 0.6, 0, 0, 0.5]]
        let working: [[Float]] = [[g, 0.6, 0, 0, 0], [g, 0.6, 0, 0, 0], [g, 0.6, 0, 0, 0.35], [g, 0.6, 0, 0, 0.5], [g, 0.6, 0, 0, 0.5]]
        for leaves in 0...4 {
            c.check(same(row(.task(.fresh, leaves: leaves), taskGround: g), fresh[leaves]), "Mix of a fresh task with \(leaves) leaves")
            c.check(same(row(.task(.working, leaves: leaves), taskGround: g), working[leaves]), "Mix of a task in work with \(leaves) leaves")
            c.check(same(row(.task(.solved, leaves: leaves), taskGround: g), [g, 0.8, 0, 0, 0.5]), "Mix of a solved task with \(leaves) leaves")
        }
        c.check(same(row(.card, taskGround: g), [1.0, 0.7, 0, 0, 0.5]), "Mix on the completion card")
        c.check(same(row(.ending, taskGround: g), [g, 0, 0, 0, 0]), "Mix at the ending")
        c.check(same(row(.home, resting: true), [1.0, 1.0, 0, 0, 0.8]), "Mix at home while the lead rests")
        c.check(same(row(.chooser, resting: true), [1.0, 0.7, 0.8, 0, 0]), "The chooser's tune does not rest")
        c.check(same(row(.home, dozing: true), [1.0, 0, 0, 0, 0]), "Mix at home after three idle minutes")
        c.check(same(row(.task(.solved, leaves: 3), dozing: true, taskGround: g), [g, 0, 0, 0, 0]), "Mix of a task after three idle minutes")
        c.check(same(row(.home, phrase: true), [1.0, 0.7, 0, 0, 0.5]), "Mix at home under a phrase")
        c.check(same(row(.task(.solved, leaves: 0), phrase: true, taskGround: 1.7), [1.0, 0.7, 0, 0, 0.5]), "Mix of a solved task under a phrase, the pad raised")
        c.check(same(row(.task(.fresh, leaves: 0), phrase: true), [1.0, 0, 0, 0, 0]), "Mix of a fresh task under a phrase")
        c.check(same(StemRole.allCases.map { MixTable.mix(for: .home, bedTrim: 0.5)[$0] }, [0.5, 0.5, 0.5, 0.4, 0.4]), "The trim multiplies every stem")
        c.check(same(StemRole.allCases.map { MixTable.mix(for: .home)[$0] }, row(.home).map { $0 * MixTable.bedTrim }), "The trim defaults to the lever")
        c.check(same(StemRole.allCases.map { MixTable.mix(for: .ending)[$0] }, [MixTable.taskGround * MixTable.bedTrim, 0, 0, 0, 0]), "The pad of a task defaults to the lever")
        c.equal(MixTable.mix(for: .home).volume.count, StemRole.allCases.count, "A mix holds one volume per stem")
        c.equal(StemMix(volume: [0.5])[.air], 0, "A mix that holds too few volumes answers 0")
        // The shipped levers lie inside the ranges that the level checks cover.
        c.check((0...1.0).contains(MixTable.bedTrim), "The trim \(MixTable.bedTrim) must lie between 0 and 1.0")
        c.check((0...1.7).contains(MixTable.taskGround), "The pad of a task \(MixTable.taskGround) must lie between 0 and 1.7")
        c.equal(MixTable.taskCeiling, 0.0400, "The ceiling of the bed in a task")

        var places: [MusicPlace] = [.home, .chooser, .card, .ending] + GardenSong.allCases.map { .map($0) }
        for phase in [TaskPhase.fresh, .working, .solved] {
            for leaves in 0...4 { places.append(.task(phase, leaves: leaves)) }
        }
        for place in places {
            // The limits under a phrase hold wherever the pad's lever stands: that is what lets the pad be raised.
            for pad: Float in [0, 1, 1.7] {
                for flags in 0..<4 {
                    let limits = row(place, resting: flags & 1 != 0, dozing: flags & 2 != 0, phrase: true, taskGround: pad)
                    c.check(limits[0] <= 1.0 && limits[1] <= 0.7 && limits[2] == 0 && limits[3] == 0 && limits[4] <= 0.5,
                            "Under a phrase the mix at \(place) must stay inside 1.0, 0.7, 0, 0, 0.5 with the pad at \(pad): \(limits)")
                }
            }
            c.check(zip(row(place, phrase: true, taskGround: 1.7), row(place, taskGround: 1.7)).allSatisfy { $0 <= $1 },
                    "A phrase never raises a stem at \(place)")
            c.check(row(place, dozing: true).dropFirst().allSatisfy { $0 == 0 }, "After three idle minutes only the ground is left at \(place)")
            switch place {
            case .task, .card, .ending:
                c.check(row(place)[StemRole.lead.rawValue] == 0 && row(place)[StemRole.answer.rawValue] == 0, "No lead and no answer at \(place)")
                // No melody while a task is open, on the card or at the ending, whatever else is asked for.
                var silent = true
                for flags in 0..<8 {
                    for (trim, pad) in [(MixTable.bedTrim, MixTable.taskGround), (0.80, 1.7), (1.0, 1.0)] {
                        let mix = MixTable.mix(for: place, resting: flags & 1 != 0, dozing: flags & 2 != 0, phrase: flags & 4 != 0,
                                               bedTrim: trim, taskGround: pad)
                        if mix[.lead] != 0 || mix[.answer] != 0 { silent = false }
                    }
                }
                c.check(silent, "A melodic stem plays at \(place) with some setting of resting, dozing, phrase or the levers")
                for song in GardenSong.allCases {
                    c.equal(MixTable.lead(for: place, current: song), song, "The lead in memory stays at \(place)")
                }
            case .home, .chooser:
                c.equal(MixTable.lead(for: place, current: .bee), .home, "The home song plays at \(place)")
            case .map(let song):
                c.equal(MixTable.lead(for: place, current: .home), song, "The map plays its island's song")
            }
        }
        c.equal(row(.chooser)[StemRole.air.rawValue], 0, "The chooser has no air")
        // In a map task a leaf never takes a layer away, and a puzzle only gains layers: fresh, working, solved.
        for phase in [TaskPhase.fresh, .working, .solved] {
            for leaves in 0..<4 {
                c.check(zip(row(.task(phase, leaves: leaves)), row(.task(phase, leaves: leaves + 1))).allSatisfy { $0 <= $1 },
                        "Leaf \(leaves + 1) must not lower a stem of a task that is \(phase)")
            }
        }
        for leaves in 0...4 {
            let sums = [TaskPhase.fresh, .working, .solved].map { row(.task($0, leaves: leaves)).reduce(0, +) }
            c.check(sums[0] <= sums[1] && sums[1] <= sums[2], "With \(leaves) leaves the mix must grow from fresh to working to solved: \(sums)")
            c.check(zip(row(.task(.fresh, leaves: leaves)), row(.task(.working, leaves: leaves))).allSatisfy { $0 <= $1 }
                    && zip(row(.task(.working, leaves: leaves)), row(.task(.solved, leaves: leaves))).allSatisfy { $0 <= $1 },
                    "With \(leaves) leaves no stem may fall from fresh to working to solved")
        }
        // The lever that silences the tunes: lead and answer are 0 everywhere, and nothing else changes.
        MixTable.leadsMuted = true
        for place in places {
            c.check(row(place)[StemRole.lead.rawValue] == 0 && row(place)[StemRole.answer.rawValue] == 0, "With the leads muted, lead and answer are 0 at \(place)")
        }
        c.check(same(row(.home), [1.0, 1.0, 0, 0, 0.8]), "With the leads muted the home screen keeps pad, pulse and air")
        c.check(same(row(.chooser), [1.0, 0.7, 0, 0, 0]) && same(row(.map(.bee)), [1.0, 1.0, 0, 0, 0.6]), "With the leads muted the chooser and the map keep their other stems")
        MixTable.leadsMuted = false
        // The mix as the app asks for it follows the lever as it is shipped.
        MixTable.leadsMuted = shippedMuted
        let shipped = MixTable.mix(for: .home, bedTrim: 1)
        c.check((shipped[.lead] == 0 && shipped[.answer] == 0) == shippedMuted, "The home mix must follow the lever that mutes the tunes (shipped: \(shippedMuted))")
        MixTable.leadsMuted = false
        // The songs of the six islands are their guides' songs; an unknown island gets the garden's own.
        for island in IslandMap.standard.islands {
            c.equal(GardenSong.forIsland(id: island.id).rawValue, island.guide.rawValue, "The song of the island \(island.id)")
        }
        c.equal(GardenSong.forIsland(id: "nowhere"), .home, "An unknown island plays the garden's own song")
        c.equal(GardenSong.allCases.map { $0.voice }, [.kalimba, .mallet, .bell, .reed, .pluck], "The voices of the five songs")
        c.equal(StemRole.allCases.map { $0.bars }, [12, 12, 16, 20, 12], "Stem lengths in bars")
    }

    /// A phase only changes through an outcome, a wrong answer changes nothing and a phase is never lowered.
    private static func checkTaskPhases(_ c: LogicChecker) {
        let phases = [TaskPhase.fresh, .working, .solved]
        c.check(TaskPhase.fresh < TaskPhase.working && TaskPhase.working < TaskPhase.solved, "The phases are ordered")
        for phase in phases {
            for outcome in [AnswerOutcome.incorrect, .rejected, .ignored] {
                c.equal(TaskPhase.after(outcome, from: phase), phase, "\(outcome) must leave the phase \(phase) unchanged")
            }
            c.equal(TaskPhase.after(.solved, from: phase), .solved, "A solve gives solved from \(phase)")
            c.equal(TaskPhase.after(.progress, from: phase), max(phase, .working), "A valid step from \(phase)")
            for outcome in [AnswerOutcome.solved, .progress, .rejected, .incorrect, .ignored] {
                c.check(TaskPhase.after(outcome, from: phase) >= phase, "\(outcome) must not lower the phase \(phase)")
            }
        }
        c.equal(TaskPhase.after(.progress, from: .fresh), .working, "The first valid step raises fresh to working")
        // Del stolpen: a wrong cut in two changes the shelf, so the session has started, but the music has not.
        var generator = SeededGenerator(seed: 14)
        let puzzle = BarPuzzle.makeSplit(maximum: 10, total: 8, using: &generator)
        var session = BarSession(puzzle: puzzle)
        let wrong = (1..<puzzle.target).first { !puzzle.parts.contains($0) } ?? 1
        let outcome = session.shelf.first.map { session.split($0.id, bottom: wrong) } ?? .ignored
        c.equal(outcome, .incorrect, "A wrong cut of \(puzzle.target) into \(wrong) and \(puzzle.target - wrong), wanted \(puzzle.parts)")
        c.check(session.hasStarted, "A wrong cut still changes the shelf")
        c.equal(TaskPhase.after(outcome, from: .fresh), .fresh, "After a wrong cut the phase is still fresh")
    }

    // MARK: The garden's music: the guides' phrases

    /// The cell a guide answers with, the timetable of every phrase, and its level and length once rendered.
    /// Returns the bytes that each guide's four cells and tune take.
    private static func checkGuidePhrases(_ c: LogicChecker) -> [Int] {
        let guides = GardenSong.allCases.filter { $0 != .home }
        let eighth = NumberTones.eighth
        var bytes: [Int] = []
        var tunes: [[Float]] = []
        var accents = 0
        for song in guides {
            for leaves in 1...3 {
                c.equal(GuidePhrase.afterSolve(song: song, leaves: leaves, solvedTotal: 9, countAlongSeconds: 3.74), .cell(song, index: leaves),
                        "The \(song.rawValue)'s cell after \(leaves) leaves")
            }
            c.check(GuidePhrase.afterSolve(song: song, leaves: 4, solvedTotal: 9, countAlongSeconds: 3.74) == nil, "No cell after the fourth leaf: the card follows")
            for total in 1...40 {
                c.equal(GuidePhrase.afterSolve(song: song, leaves: nil, solvedTotal: total, countAlongSeconds: nil), .cell(song, index: (total - 1) % 4 + 1),
                        "The \(song.rawValue)'s cell in free play after \(total) solved tasks")
            }
            c.check(GuidePhrase.afterSolve(song: song, leaves: nil, solvedTotal: 5, countAlongSeconds: Juice.cellAfterCountCap + 0.01) == nil,
                    "No cell after a count-along longer than \(Juice.cellAfterCountCap) s")
            c.check(GuidePhrase.afterSolve(song: song, leaves: 2, solvedTotal: 5, countAlongSeconds: 4.76) == nil, "No cell after a count-along of 4.76 s")
            c.equal(GuidePhrase.afterSolve(song: song, leaves: nil, solvedTotal: 5, countAlongSeconds: Juice.cellAfterCountCap), .cell(song, index: 1),
                    "A cell after a count-along of exactly \(Juice.cellAfterCountCap) s")
            c.equal(GuidePhrase.afterSolve(song: song, leaves: 2, solvedTotal: 5, countAlongSeconds: nil), .cell(song, index: 2), "A cell when no count-along ran")
            for tap in 0..<8 {
                c.equal(GuidePhrase.forTap(song: song, tap: tap), .cell(song, index: tap % 4 + 1), "The \(song.rawValue)'s cell for tap \(tap)")
            }
            var guideBytes = 0
            for phrase in (1...4).map({ GuidePhrase.cell(song, index: $0) }) + [.tune(song)] {
                let isTune = phrase == .tune(song)
                let name = isTune ? "The \(song.rawValue)'s tune" : "\(phrase)"
                c.equal(phrase.writtenLength, isTune ? 4 * Juice.cell : Juice.cell, "\(name) in written time")
                // One cell is half a bar of eight sixteenths, which the budget of a moment rounds to 1.36 s.
                c.check(abs(phrase.writtenLength - (isTune ? 32 : 8) * NumberTones.sixteenth) < 0.003, "\(name) lasts \(isTune ? 32 : 8) sixteenths")
                let onsets = phrase.onsets
                c.check(onsets.first == 0, "\(name) starts with a note")
                c.check(onsets.count >= 2, "\(name) has at least two onsets to bob on")
                c.check(zip(onsets, onsets.dropFirst()).allSatisfy { $1 - $0 >= eighth - 0.001 }, "\(name) has two bob onsets inside one eighth: \(onsets)")
                c.equal(Set(onsets.map { Int(($0 / eighth).rounded()) }).count, onsets.count, "\(name) has at most one bob onset per eighth")
                let samples = phrase.rendered()
                guideBytes += samples.count * MemoryLayout<Float>.size
                let seconds = Double(samples.count) / GardenScale.sampleRate
                if isTune {
                    // The tune's last onset is its final chord, one sixteenth after the last note's written end.
                    c.check(onsets.dropLast().allSatisfy { $0 < phrase.writtenLength }, "\(name) has a note onset after its written length")
                    let lastEnd = Songbook.motif(song).map { $0.bar * 16 + $0.sixteenth + $0.length }.max() ?? 0
                    c.check(abs((onsets.last ?? 0) - Double(lastEnd + 1) * NumberTones.sixteenth) < 0.001,
                            "\(name) is closed by its chord one sixteenth after its last note, not at \(onsets.last ?? 0) s")
                    c.check(seconds > (onsets.last ?? 0) + 1.5 && seconds <= 8, "\(name) with its chord lasts \(seconds) s")
                    // The chord's four notes ring together. Were they too strong, the whole phrase would be turned down
                    // for them: the tune itself must stay as near its ceilings as a cell does.
                    let melody = samples.prefix(Int((onsets.last ?? 0) * GardenScale.sampleRate))
                    let loudest = melody.reduce(Float(0)) { max($0, abs($1)) }
                    let level = (melody.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(1, melody.count))).squareRoot()
                    c.check(loudest >= 0.75 * GuidePhrase.ceiling || level >= 0.75 * Double(GuidePhrase.rmsCeiling),
                            "\(name) peaks at \(loudest) before its chord: the chord has forced the tune down")
                    tunes.append(samples)
                } else {
                    c.check(onsets.allSatisfy { $0 < phrase.writtenLength } && onsets.count <= 4, "\(name) has a bob onset outside its half bar: \(onsets)")
                    c.check(seconds >= phrase.writtenLength - 0.35 && seconds <= Juice.cell + Juice.cellRing + 0.000001,
                            "\(name) lasts \(seconds) s, more than \(Juice.cell) + \(Juice.cellRing) s")
                }
                var peak: Float = 0, squares = 0.0, finite = true
                for value in samples {
                    if !value.isFinite { finite = false }
                    peak = max(peak, abs(value))
                    squares += Double(value) * Double(value)
                }
                let rms = (squares / Double(max(1, samples.count))).squareRoot()
                c.check(finite && peak > 0, "\(name) holds finite samples and is not silent")
                c.check(peak <= 0.0300 && peak <= GuidePhrase.ceiling, "\(name) peaks at \(peak), above 0.0300")
                c.check(rms <= 0.0126 && rms <= Double(GuidePhrase.rmsCeiling), "\(name) has an RMS of \(rms), above 0.0126 (-38 dBFS)")
                // Never fainter than half of what it may be, measured by either ceiling: so the two levers can
                // turn the phrases down without a failure here, and a phrase that lost its notes is still found.
                c.check(Double(peak) >= 0.5 * Double(GuidePhrase.ceiling) || rms >= 0.5 * Double(GuidePhrase.rmsCeiling),
                        "\(name) peaks at \(peak) with an RMS of \(rms): far below its ceilings")
                c.check(abs(samples.first ?? 1) < 0.0005 && abs(samples.last ?? 1) < 0.0005, "\(name) must start and end in silence")
                // A note between the beats is played at 0.85 of a note on a beat. It shows where a cell of a
                // struck voice opens on a beat and has a note off the beat that enters at least five sixteenths
                // after the note before it, when little of that note is left.
                if case .cell(_, let index) = phrase, song.voice != .reed {
                    let notes = Songbook.motif(song).filter { ($0.bar * 16 + $0.sixteenth) / 8 == index - 1 }
                    for (earlier, note) in zip(notes, notes.dropFirst()) where note.sixteenth % 4 != 0 && notes[0].sixteenth % 4 == 0 {
                        let start = ((note.bar * 16 + note.sixteenth) - (index - 1) * 8) * 3_750
                        guard note.bar * 16 + note.sixteenth - (earlier.bar * 16 + earlier.sixteenth) >= 5, start + 1_875 <= samples.count else { continue }
                        let onBeat = samples[0..<1_875].reduce(Float(0)) { max($0, abs($1)) }
                        let offBeat = samples[start..<(start + 1_875)].reduce(Float(0)) { max($0, abs($1)) }
                        accents += 1
                        c.check(abs(offBeat / onBeat - 0.85) < 0.05, "\(name): its note off the beat sounds at \(offBeat / onBeat) of its note on the beat, not at 0.85")
                    }
                }
            }
            bytes.append(guideBytes)
            c.check(GuidePhrase.cell(song, index: 2).rendered() == GuidePhrase.cell(song, index: 2).rendered(), "The \(song.rawValue)'s cells must be reproducible")
            c.check(GuidePhrase.cell(song, index: 0).rendered().isEmpty && GuidePhrase.cell(song, index: 5).onsets.isEmpty, "The \(song.rawValue) has four cells only")
            // No count and no index is so large or so small that a phrase traps on it.
            for index in [Int.min, Int.min + 1, -1, Int.max / 8 + 1, Int.max] {
                c.check(GuidePhrase.cell(song, index: index).onsets.isEmpty && GuidePhrase.cell(song, index: index).rendered().isEmpty,
                        "The \(song.rawValue) has no cell \(index)")
            }
            for count in [Int.min, Int.min + 1, -7, -1, 0, Int.max - 1, Int.max] {
                var inRotation = false
                if case .cell(_, let index)? = GuidePhrase.afterSolve(song: song, leaves: nil, solvedTotal: count, countAlongSeconds: nil) {
                    inRotation = (1...4).contains(index)
                }
                if case .cell(_, let index) = GuidePhrase.forTap(song: song, tap: count), !(1...4).contains(index) { inRotation = false }
                c.check(inRotation, "The \(song.rawValue)'s rotation must answer one of its four cells for the count \(count)")
            }
            c.check(GuidePhrase.afterSolve(song: song, leaves: 0, solvedTotal: 3, countAlongSeconds: nil) == nil
                    && GuidePhrase.afterSolve(song: song, leaves: -1, solvedTotal: 3, countAlongSeconds: nil) == nil
                    && GuidePhrase.afterSolve(song: song, leaves: 5, solvedTotal: 3, countAlongSeconds: nil) == nil,
                    "The \(song.rawValue) answers only the first three leaves of a map task")
        }
        for first in tunes.indices {
            for second in tunes.indices where second > first {
                c.check(tunes[first] != tunes[second], "The tunes of two guides must differ")
            }
        }
        c.check(accents >= 1, "No cell shows how a note between the beats is played: the check of the accents has nothing to measure")
        // No guide lives at home: its song has no cell and no tune.
        c.check(GuidePhrase.afterSolve(song: .home, leaves: nil, solvedTotal: 3, countAlongSeconds: nil) == nil, "The home song answers no solve")
        c.check(GuidePhrase.tune(.home).rendered().isEmpty && GuidePhrase.tune(.home).onsets.isEmpty
                && GuidePhrase.forTap(song: .home, tap: 0).rendered().isEmpty, "The home song has no phrases")
        return bytes
    }

    // MARK: The garden's music: the switch and the ducking curve

    /// The bed may play only when all eleven conditions allow it: one row of 2,048.
    private static func checkMusicSwitch(_ c: LogicChecker) {
        var wanted = 0
        for row in 0..<2_048 {
            let bit = { (place: Int) in row & (1 << place) != 0 }
            let inputs = MusicSwitch.Inputs(soundOn: bit(0), musicOn: bit(1), voiceOverOff: bit(2), otherAudioSilent: bit(3), appActive: bit(4),
                                            routeOpen: bit(5), awake: bit(6), memoryOK: bit(7), notFrozen: bit(8), enabled: bit(9), placeEntered: bit(10))
            c.equal(MusicSwitch.bedWanted(inputs), row == 2_047, "The bed with the conditions \(row)")
            if MusicSwitch.bedWanted(inputs) { wanted += 1 }
        }
        c.equal(wanted, 1, "Rows of the truth table in which the bed may play")
    }

    /// The bed comes back from under the voice along a curve that never falls: from the ducked gain to 1.
    private static func checkDucking(_ c: LogicChecker) {
        c.equal(Ducking.release(0), Ducking.duckedGain, "The release starts at the ducked gain")
        c.equal(Ducking.release(1), 1, "The release ends at the full level")
        c.equal(Ducking.release(-0.5), Ducking.duckedGain, "Before its start the release is at the ducked gain")
        c.equal(Ducking.release(2), 1, "After its end the release is at the full level")
        c.equal(Ducking.release(.nan), 1, "A progress that is no number leaves the bed at its full level")
        var last = Ducking.release(0)
        var rising = true
        for step in 1...100 {
            let value = Ducking.release(Double(step) / 100)
            if value < last || !(Ducking.duckedGain...1).contains(value) { rising = false }
            last = value
        }
        c.check(rising, "The release curve must rise from the ducked gain to 1 without falling")
        c.check(abs(Ducking.release(0.5) - (Ducking.duckedGain + 1) / 2) < 0.000001, "Half-way the release is half-way up")
        c.check(Ducking.firstStep > Ducking.duckedGain && Ducking.firstStep < 1, "The first step of the duck lies between the full and the ducked level")
        c.check(Ducking.releaseSeconds > 0, "The release takes time")
    }

    // MARK: The speech gate

    /// The speech gate, sequence by sequence: when count notes are refused, when the bed is ducked, and when
    /// everything is idle again, which is a quarter of a second after the poll that found the voice silent and
    /// not before.
    static func checkSpeechGate(_ c: LogicChecker) {
        func state(_ gate: SpeechGate, _ time: Double) -> String {
            "\(gate.voiceAudible(at: time) ? "audible" : "silent"), \(gate.bedDucked(at: time) ? "ducked" : "open"), \(gate.isIdle(at: time) ? "idle" : "busy")"
        }
        func near(_ value: Double?, _ expected: Double) -> Bool {
            value.map { abs($0 - expected) < 0.000001 } ?? false
        }
        c.check(SpeechGate.lookahead == 0.6 && SpeechGate.tonesLead == 0.05 && SpeechGate.hold == 0.25 && SpeechGate.settle == 0.3, "The gate's four times")

        // 1. One request: the voice is audible and the bed ducked at once; idle only a hold after the poll.
        var gate = SpeechGate()
        c.equal(state(gate, 9.9), "silent, open, idle", "A gate that has seen nothing")
        c.check(gate.nextDeadline(after: 9.9) == nil, "A gate that has seen nothing has no deadline")
        gate.handle(.request(delay: 0), at: 10)
        c.equal(state(gate, 10), "audible, ducked, busy", "At a request")
        c.equal(state(gate, 11.5), "audible, ducked, busy", "While the sentence runs")
        c.check(gate.nextDeadline(after: 10) == nil, "While speech runs nothing changes without an event")
        gate.handle(.poll(isSpeaking: false), at: 12.25)
        c.equal(state(gate, 12.25), "silent, ducked, busy", "At the poll that finds the voice silent")
        c.equal(state(gate, 12.49), "silent, ducked, busy", "Just before the hold is over")
        c.equal(state(gate, 12.51), "silent, open, idle", "A quarter of a second after the poll")
        c.check(near(gate.nextDeadline(after: 12.25), 12.5), "The hold ends at the next deadline")
        c.check(gate.nextDeadline(after: 12.6) == nil, "After the hold nothing is left to wait for")

        // 2. A request with a delay of 0.45 s: count notes are allowed until 0.40 s, the bed is ducked from the
        //    request on, because the start lies within the lookahead.
        gate = SpeechGate()
        gate.handle(.request(delay: 0.45), at: 0)
        c.equal(state(gate, 0), "silent, ducked, busy", "At a request that speaks after 0.45 s")
        c.equal(state(gate, 0.39), "silent, ducked, busy", "Count notes are still allowed 0.39 s after such a request")
        c.equal(state(gate, 0.41), "audible, ducked, busy", "Count notes are refused from 0.40 s after such a request")
        c.check(near(gate.nextDeadline(after: 0), 0.40), "The deadline at which count notes are refused")
        c.check(gate.nextDeadline(after: 0.41) == nil, "No deadline once the voice counts as audible")
        // A poll that comes before the synthesizer can have begun must not release the gate.
        gate.handle(.poll(isSpeaking: false), at: 0.5)
        c.equal(state(gate, 0.5), "audible, ducked, busy", "A poll sooner than the settle time after the start releases nothing")
        gate.handle(.poll(isSpeaking: false), at: 0.76)
        c.equal(state(gate, 0.76), "silent, ducked, busy", "A poll after the settle time releases")
        c.equal(state(gate, 1.02), "silent, open, idle", "Idle a hold after that poll")
        // The settle time to its edge: a poll a millisecond short of it releases nothing, a poll at it releases.
        gate = SpeechGate()
        gate.handle(.request(delay: 1), at: 0)
        let settled = 1 + SpeechGate.settle
        gate.handle(.poll(isSpeaking: false), at: settled - 0.001)
        c.check(near(gate.startsAt, 1) && gate.idleSince == nil, "A poll a millisecond before the settle time is over releases nothing")
        gate.handle(.poll(isSpeaking: false), at: settled)
        c.check(gate.startsAt == nil && near(gate.idleSince, settled), "A poll at the end of the settle time releases")

        // 3. A request with a delay of 1.95 s, the longest a homecoming asks for: the bed stays open until
        //    1.35 s and count notes are allowed until 1.90 s, but the gate is busy from the request on.
        gate = SpeechGate()
        gate.handle(.request(delay: 1.95), at: 0)
        c.equal(state(gate, 0), "silent, open, busy", "At a request that speaks after 1.95 s")
        c.equal(state(gate, 1.34), "silent, open, busy", "The bed is open 1.34 s after such a request")
        c.equal(state(gate, 1.36), "silent, ducked, busy", "The bed is ducked from 1.35 s after such a request")
        c.equal(state(gate, 1.89), "silent, ducked, busy", "Count notes are allowed 1.89 s after such a request")
        c.equal(state(gate, 1.91), "audible, ducked, busy", "Count notes are refused from 1.90 s after such a request")
        c.check(near(gate.nextDeadline(after: 0), 1.35), "The deadline at which the bed is ducked")
        c.check(near(gate.nextDeadline(after: 1.35), 1.90), "The deadline at which count notes are refused, after the duck")
        // A later request for a sooner start moves the start; one for a later start does not.
        gate.handle(.request(delay: 2), at: 0.1)
        c.check(near(gate.startsAt, 1.95), "A request for a later start keeps the earlier one")
        gate.handle(.request(delay: 0.2), at: 0.1)
        c.check(near(gate.startsAt, 0.3), "A request for a sooner start moves the start")

        // 4. Stop and a new request in the same instant (a new prompt replaces a running sentence): the bed is
        //    never open in between.
        gate = SpeechGate()
        gate.handle(.request(delay: 0), at: 0)
        gate.handle(.stop, at: 3)
        c.equal(state(gate, 3), "silent, ducked, busy", "At a stop")
        gate.handle(.request(delay: 0), at: 3)
        c.equal(state(gate, 3), "audible, ducked, busy", "At a request in the instant of a stop")
        c.equal(state(gate, 3.3), "audible, ducked, busy", "After the hold of that stop the new sentence keeps the bed ducked")
        gate.handle(.poll(isSpeaking: false), at: 5)
        c.equal(state(gate, 5.26), "silent, open, idle", "Idle a hold after the new sentence's poll")

        // 5. A second request while the first sentence is spoken (a sentence queued behind the current one):
        //    the start stays, and a poll that finds the second sentence running releases nothing.
        gate = SpeechGate()
        gate.handle(.request(delay: 0), at: 0)
        gate.handle(.request(delay: 0), at: 1)
        c.check(near(gate.startsAt, 0), "A request while speaking keeps the running start")
        gate.handle(.poll(isSpeaking: true), at: 2.25)
        c.equal(state(gate, 2.25), "audible, ducked, busy", "A poll that finds the queued sentence running")
        gate.handle(.poll(isSpeaking: false), at: 5.25)
        c.equal(state(gate, 5.49), "silent, ducked, busy", "In the hold after the queued sentence")
        c.equal(state(gate, 5.51), "silent, open, idle", "Idle after the queued sentence and its hold")

        // 6. A narration: between two items the synthesizer pauses for 0.2 s, and the poll a quarter of a second
        //    after an item's end finds the next one running. The bed stays ducked across the gaps.
        gate = SpeechGate()
        gate.handle(.request(delay: 0), at: 0)
        for end in [2.0, 4.0, 6.0] {
            c.equal(state(gate, end + 0.1), "audible, ducked, busy", "In the gap after the item that ended at \(end) s")
            gate.handle(.poll(isSpeaking: end < 6), at: end + 0.25)
            c.equal(state(gate, end + 0.25), end < 6 ? "audible, ducked, busy" : "silent, ducked, busy", "At the poll after the item that ended at \(end) s")
        }
        c.equal(state(gate, 6.49), "silent, ducked, busy", "In the hold after the narration")
        c.equal(state(gate, 6.51), "silent, open, idle", "Idle after the narration and its hold")

        // 7. A start that is still pending when speech is stopped: idle after the hold. And a stop while nothing
        //    spoke changes nothing, so it cannot dip the bed.
        gate = SpeechGate()
        gate.handle(.request(delay: 1.95), at: 0)
        gate.handle(.stop, at: 0.5)
        c.equal(state(gate, 0.5), "silent, ducked, busy", "At the stop of a pending start")
        c.equal(state(gate, 0.74), "silent, ducked, busy", "In the hold after the stop of a pending start")
        c.equal(state(gate, 0.76), "silent, open, idle", "Idle a hold after the stop of a pending start")
        c.equal(state(gate, 1.95), "silent, open, idle", "The stopped start never comes")
        var untouched = SpeechGate()
        untouched.handle(.stop, at: 1)
        c.check(untouched == SpeechGate(), "A stop while nothing spoke changes nothing")
        c.equal(state(untouched, 1), "silent, open, idle", "A stop while nothing spoke does not dip the bed")
        untouched.handle(.poll(isSpeaking: false), at: 2)
        untouched.handle(.poll(isSpeaking: true), at: 3)
        c.check(untouched == SpeechGate(), "A poll while nothing spoke changes nothing")

        // 8. A read-aloud button with sound off: the gate takes the same events and answers the same; that
        //    nothing else sounds is the switches' doing, not the gate's.
        var soundOn = SpeechGate(), soundOff = SpeechGate()
        soundOn.handle(.request(delay: 0.2), at: 20)
        soundOff.handle(.request(delay: 0.2), at: 20)
        c.equal(state(soundOff, 22), "audible, ducked, busy", "While a menu is read with sound off")
        soundOn.handle(.poll(isSpeaking: true), at: 23)
        soundOff.handle(.poll(isSpeaking: true), at: 23)
        c.check(soundOn == soundOff && state(soundOff, 23) == "audible, ducked, busy", "The gate does not know the sound switch")
        soundOn.handle(.poll(isSpeaking: false), at: 27)
        soundOff.handle(.poll(isSpeaking: false), at: 27)
        c.check(soundOn == soundOff, "The gate answers the same with sound off")
        c.equal(state(soundOff, 27.26), "silent, open, idle", "After a menu was read with sound off")
        let allOn = MusicSwitch.Inputs(soundOn: true, musicOn: true, voiceOverOff: true, otherAudioSilent: true, appActive: true, routeOpen: true,
                                       awake: true, memoryOK: true, notFrozen: true, enabled: true, placeEntered: true)
        var muted = allOn
        muted.soundOn = false
        c.check(MusicSwitch.bedWanted(allOn) && !MusicSwitch.bedWanted(muted), "With sound off the bed is not wanted, whatever the gate says")

        // 9. A callback that never arrives: the poll that is repeated 8 s after the request finds the
        //    synthesizer silent and releases the gate.
        gate = SpeechGate()
        gate.handle(.request(delay: 0), at: 100)
        c.equal(state(gate, 107.9), "audible, ducked, busy", "Without a poll the gate stays busy")
        gate.handle(.poll(isSpeaking: false), at: 108)
        c.equal(state(gate, 108), "silent, ducked, busy", "At the poll 8 s after a request")
        c.equal(state(gate, 108.24), "silent, ducked, busy", "Not idle before the hold is over")
        c.equal(state(gate, 108.26), "silent, open, idle", "Idle a hold after the poll 8 s after a request")
        c.check(near(gate.idleSince, 108) && gate.startsAt == nil, "The gate remembers when speech ended")

        // Times that are no number. A request whose delay is none counts as speech that begins now, so the next
        // poll releases it; an event at a time that is none is not taken in. The gate never names a deadline
        // that no timer could wait for.
        for delay in [Double.infinity, -Double.infinity, Double.nan] {
            gate = SpeechGate()
            gate.handle(.request(delay: delay), at: 50)
            c.check(near(gate.startsAt, 50), "A request with the delay \(delay) counts as speech that begins now")
            c.equal(state(gate, 50), "audible, ducked, busy", "At a request with the delay \(delay)")
            c.check(gate.nextDeadline(after: 50).map { $0.isFinite } ?? true, "No deadline that is no number after a request with the delay \(delay)")
            gate.handle(.poll(isSpeaking: false), at: 50.31)
            c.equal(state(gate, 50.57), "silent, open, idle", "A request with the delay \(delay) is released by the next poll")
        }
        gate = SpeechGate()
        gate.handle(.request(delay: 0.45), at: 60)
        let pending = gate
        for time in [Double.nan, Double.infinity, -Double.infinity] {
            gate.handle(.stop, at: time)
            gate.handle(.request(delay: 0), at: time)
            gate.handle(.poll(isSpeaking: false), at: time)
        }
        c.check(gate == pending, "An event at a time that is no number changes nothing")
        var fresh = SpeechGate()
        fresh.handle(.request(delay: 0), at: .nan)
        c.check(fresh == SpeechGate() && fresh.isIdle(at: 0), "A request at a time that is no number leaves the gate idle")

        // Seeded sequences of events against the rules as they are written, and what whoever drives the gate
        // relies on: never idle while an utterance is pending or running; ducked without one only for the hold,
        // with a deadline that ends it; every deadline a finite, later instant at which an answer changes, and
        // none of the three answers changes without a deadline or an event.
        var random = SeededGenerator(seed: 0x5EEC)
        func pick(_ values: [Double]) -> Double { values[Int(random.next() % UInt64(values.count))] }
        let gaps = [0, 0, 0.001, 0.05, 0.06, 0.2, 0.25, 0.26, 0.3, 0.31, 0.5, 0.6, 1.0, 2.0, 8.0, 30.0]
        let delays = [0, 0, 0, 0.2, 0.25, 0.45, 0.6, 0.65, 1.0, 1.95, 3.0]
        for sequence in 1...150 {
            gate = SpeechGate()
            var startsAt: Double?, idleSince: Double?
            var now = 1_000.0 * Double(sequence)
            var asWritten = true, neverIdleWhilePending = true, deadlinesHold = true, holdEnds = true
            for _ in 0..<24 {
                now += pick(gaps)
                let event: SpeechGate.Event
                switch random.next() % 10 {
                case 0...3: event = .request(delay: pick(delays))
                case 4...5: event = .stop
                case 6...7: event = .poll(isSpeaking: false)
                default: event = .poll(isSpeaking: true)
                }
                gate.handle(event, at: now)
                switch event {
                case .request(let delay):
                    if startsAt.map({ $0 > now + delay }) ?? true { startsAt = now + delay }
                case .stop:
                    if startsAt != nil { startsAt = nil; idleSince = now }
                case .poll(let isSpeaking):
                    if !isSpeaking, let start = startsAt, now >= start + 0.3 { startsAt = nil; idleSince = now }
                }
                if gate.startsAt != startsAt || gate.idleSince != idleSince { asWritten = false }
                var times = [now, now + 0.049, now + 0.05, now + 0.249, now + 0.25, now + 0.6, now + 1.35, now + 1.9, now + pick(gaps)]
                if let start = startsAt, start - 0.6 >= now { times.append(start - 0.6) }
                for time in times {
                    let inHold = idleSince.map { time < $0 + 0.25 } ?? false
                    let audible = startsAt.map { time >= $0 - 0.05 } ?? false
                    let ducked = (startsAt.map { time >= $0 - 0.6 } ?? false) || inHold
                    let answers = [gate.voiceAudible(at: time), gate.bedDucked(at: time), gate.isIdle(at: time)]
                    if answers != [audible, ducked, startsAt == nil && !inHold] { asWritten = false }
                    if startsAt != nil && answers[2] { neverIdleWhilePending = false }
                    let deadline = gate.nextDeadline(after: time)
                    if let deadline {
                        let later = [gate.voiceAudible(at: deadline), gate.bedDucked(at: deadline), gate.isIdle(at: deadline)]
                        let halfway = time + (deadline - time) / 2
                        let between = [gate.voiceAudible(at: halfway), gate.bedDucked(at: halfway), gate.isIdle(at: halfway)]
                        if !deadline.isFinite || deadline <= time || later == answers || (halfway < deadline && between != answers) { deadlinesHold = false }
                    } else {
                        for wait in [0.01, 0.25, 0.26, 0.6, 2, 1_000_000] where
                            [gate.voiceAudible(at: time + wait), gate.bedDucked(at: time + wait), gate.isIdle(at: time + wait)] != answers {
                            deadlinesHold = false
                        }
                    }
                    if startsAt == nil && answers[1] {
                        // Ducked with no utterance: only the hold, and its deadline ends in an idle gate.
                        if let deadline, deadline <= time + 0.25 + 0.000001, gate.isIdle(at: deadline), !gate.bedDucked(at: deadline) {} else { holdEnds = false }
                    }
                }
            }
            c.check(asWritten, "Seeded sequence \(sequence): the gate must answer as its rules are written")
            c.check(neverIdleWhilePending, "Seeded sequence \(sequence): the gate is idle while an utterance is pending or running")
            c.check(deadlinesHold, "Seeded sequence \(sequence): a deadline is no finite later instant, or an answer changes without one")
            c.check(holdEnds, "Seeded sequence \(sequence): the bed stays ducked with no utterance and no deadline that ends it")
        }

        // The gate believes the synthesizer. Whether the synthesizer can be believed is judged in front of it.
        checkVoiceHealth(c)
    }

    /// The voice's health, sequence by sequence: a synthesizer that gives up, hangs or stays silent is judged
    /// failing, at once, when a budget is over or at the stop that finds its sentence never begun, and then no
    /// longer holds the gate; a voice that begins and ends its sentences is never judged failing, however its
    /// reports fall around a stop; and nothing is remembered but the utterances that wait.
    private static func checkVoiceHealth(_ c: LogicChecker) {
        typealias Event = VoiceHealth.Event
        typealias Turn = VoiceHealth.Turn
        func near(_ value: Double?, _ expected: Double) -> Bool {
            value.map { abs($0 - expected) < 0.000001 } ?? false
        }
        func said(_ id: Int, _ phrase: String, delay: Double = 0) -> Event {
            .handedOver(id: id, characters: phrase.count, delay: delay)
        }
        /// Reports the events to `health` in their order at one time and answers how often the judgement turned failing.
        func failures(_ health: inout VoiceHealth, _ events: [Event], at time: Double) -> Int {
            events.filter { health.handle($0, at: time) == .failed }.count
        }
        c.check(VoiceHealth.allowance == 5.0 && VoiceHealth.perCharacter == 0.30 && VoiceHealth.patience == 2.0 && VoiceHealth.lateness == 5.0
                && VoiceHealth.memory == 16, "The health's five numbers")
        c.check(near(VoiceHealth.budget(characters: 12, delay: 0), 8.6) && near(VoiceHealth.budget(characters: 23, delay: 0.45), 12.35)
                && near(VoiceHealth.budget(characters: 0, delay: 0), 5.0),
                "A budget is the delay, five seconds, and 0.30 s for each character")
        c.check(near(VoiceHealth.budget(characters: 400, delay: 3), 128) && near(VoiceHealth.budget(characters: 175, delay: 1.95), 59.45),
                "A budget has no upper end: a long delay and a long sentence count in full")
        // A voice at rate 0.48 speaks twelve to fifteen characters a second: at the slower of the two a budget is
        // more than three times as long as a sentence of words, whatever its length. (Numbers are spoken as
        // words, so a sentence with digits takes longer than its characters say and has less than that.)
        c.check([1, 12, 40, 120, 180].allSatisfy { VoiceHealth.budget(characters: $0, delay: 0) > 3 * Double($0) / 12 },
                "A budget is more than three times the time a sentence of words takes")

        // 1. A health that has seen nothing: the voice is well, nothing waits, and there is nothing to look for.
        var health = VoiceHealth()
        c.check(!health.isFailing && health.nextLook == nil && health.outstanding == 0 && health.headDelay == nil && !health.waits(1),
                "A health that has seen nothing")
        c.equal(health.handle(.look, at: 5), .steady, "A look while nothing waits")
        c.equal(health.handle(.stopAsked, at: 6), .steady, "A stop while nothing waits")
        c.check(health == VoiceHealth(), "A look and a stop while nothing waits change nothing")

        // 2. A synthesizer that cannot speak the language, in the order in which an iPadOS 17.0 simulator without
        //    a Norwegian voice reported it when the app was launched. The home menu is narrated at 0.000 s: a
        //    stop, then "Velg en lek." and the five choices in one turn. The synthesizer reports a start at
        //    0.106 s, which turns nothing, and at 0.133 s a cancel that no stop asked for. It never reports
        //    anything again; the menu is asked for a second time at 16.013 s.
        let menu = ["Velg en lek.", "Bygg tallet", "Finn tallvennen", "Del opp", "Tallverkstedet", "Talløyene"]
        health = VoiceHealth()
        var turns = [health.handle(.stopAsked, at: 0)]
        for (index, phrase) in menu.enumerated() {
            turns.append(health.handle(said(index + 1, phrase, delay: index == 0 ? 0 : 0.2), at: 0))
        }
        c.check(turns.allSatisfy { $0 == .steady } && !health.isFailing && health.outstanding == 6, "The simulator's first narration is taken in")
        c.check(near(health.nextLook, 8.6), "The budget of \"Velg en lek.\" ends 8.6 s after its hand-over")
        let narrated = health
        c.equal(health.handle(.started(id: 1), at: 0.106), .steady, "The simulator's start of its first utterance turns nothing")
        c.check(health != narrated && !health.isFailing && health.outstanding == 6 && health.nextLook == narrated.nextLook && health.headDelay == narrated.headDelay,
                "A start proves nothing and moves no budget: it is remembered, and every answer is as it was")
        c.equal(health.handle(.cancelled(id: 1), at: 0.133), .failed, "The simulator cancels its first utterance although no stop asked for it")
        c.check(health.isFailing && health.outstanding == 0 && health.nextLook == nil && health.headDelay == nil && (1...6).allSatisfy { !health.waits($0) },
                "From that cancel the voice is failing, nothing waits and there is nothing to look for")
        // The voice stops the synthesizer in that turn and may report the stop: it changes nothing.
        var told = health
        c.equal(told.handle(.stopAsked, at: 0.133), .steady, "The stop that follows the turn to failing")
        c.check(told == health, "The stop that follows the turn to failing changes nothing")
        turns = [0.4, 8.6, 13.6, 16].map { health.handle(.look, at: $0) }
        turns.append(health.handle(.stopAsked, at: 16.013))
        for (index, phrase) in menu.enumerated() {
            turns.append(health.handle(said(index + 7, phrase, delay: index == 0 ? 0 : 0.2), at: 16.013))
        }
        turns += [16.2, 24.613, 29.613, 60, 600].map { health.handle(.look, at: $0) }
        c.check(turns.allSatisfy { $0 == .steady }, "Nothing turns a failing voice failing again: not a look, a stop or a second narration")
        c.check(health.isFailing && health.nextLook == nil && health.outstanding == 6 && near(health.headDelay, 0),
                "The second narration is taken in while the voice is failing, and no look is asked for")
        //    A stop while the voice is failing judges nothing, although the second narration has waited for ten
        //    minutes without a word: it forgets what waits, and the voice is failing as before.
        c.check(health.handle(.stopAsked, at: 620) == .steady && health.isFailing && health.outstanding == 0 && health.nextLook == nil,
                "A stop while the voice is failing judges nothing and forgets what waits")

        //    The same synthesizer in the order of a unit test that runs inside the app. The chooser is narrated at
        //    0.000 s; the test stops the voice at 0.138 s; the start and the cancel of the first utterance come at
        //    0.157 s, after that stop; a sentence of 23 characters is said at 0.391 s, and nothing is ever
        //    reported of it. Here the cancel was asked for, so the sentence itself must show that the voice hangs:
        //    left alone, by its budget, 11.9 s after its hand-over.
        let chooser = ["Hvor store tall vil du leke med?", "Til 20", "Til 40", "Til 100"]
        health = VoiceHealth()
        turns = [health.handle(.stopAsked, at: 0)]
        for (index, phrase) in chooser.enumerated() {
            turns.append(health.handle(said(index + 1, phrase, delay: index == 0 ? 0 : 0.2), at: 0))
        }
        turns.append(health.handle(.stopAsked, at: 0.138))
        turns.append(health.handle(.started(id: 1), at: 0.157))
        turns.append(health.handle(.cancelled(id: 1), at: 0.157))
        turns.append(health.handle(.stopAsked, at: 0.391))
        turns.append(health.handle(said(5, "En, to, tre, fire, fem."), at: 0.392))
        c.check(turns.allSatisfy { $0 == .steady } && !health.isFailing, "A start and a cancel that come after a stop was asked for do not count against the voice")
        c.check(near(health.nextLook, 12.292) && health.outstanding == 1, "The sentence of 23 characters has 11.9 s from its hand-over")
        let hung = health.nextLook ?? 0
        //    Stopped instead, the sentence shows it sooner, by the start that never came: a stop up to two seconds
        //    after it was said judges nothing, any later stop finds the voice failing at once.
        var stoppedSoon = health, stoppedLate = health
        c.check(stoppedSoon.handle(.stopAsked, at: 0.392 + VoiceHealth.patience) == .steady && stoppedSoon == VoiceHealth(),
                "A sentence of the simulator that is stopped two seconds after it was said is not judged")
        c.equal(stoppedLate.handle(.stopAsked, at: 2.9), .failed, "A sentence of the simulator that is stopped 2.5 s after it was said has not begun: the voice is failing")
        c.equal(health.handle(.look, at: 8.392), .steady, "The look 8 s after the sentence was handed over")
        c.equal(health.handle(.look, at: hung), .failed, "The look at the end of the budget of a sentence that never ended")
        turns = [health.handle(.look, at: 16.392), health.handle(.stopAsked, at: 20.406), health.handle(.stopAsked, at: 21.163),
                 health.handle(said(6, "En, to."), at: 21.164), health.handle(.look, at: 29.164), health.handle(.look, at: 60)]
        c.check(turns.allSatisfy { $0 == .steady } && health.isFailing && health.nextLook == nil,
                "After that budget the simulator's voice stays failing, whatever is said")

        // 3. A voice that works. One sentence: it is handed over, it starts and it finishes.
        health = VoiceHealth()
        turns = [health.handle(.stopAsked, at: 100), health.handle(said(1, "Kan du lage 14?"), at: 100)]
        c.check(near(health.nextLook, 109.5) && health.outstanding == 1 && near(health.headDelay, 0), "A sentence of 15 characters has 9.5 s")
        turns += [health.handle(.started(id: 1), at: 100.05), health.handle(.look, at: 101), health.handle(.finished(id: 1), at: 101.3)]
        c.check(turns.allSatisfy { $0 == .steady } && !health.isFailing, "A sentence that is spoken and ends leaves the voice well")
        c.check(health == VoiceHealth(), "Nothing is remembered of a sentence that has finished")

        //    A narration of an intro and seven choices, handed over in one turn and spoken at thirteen characters
        //    a second with 0.2 s before each choice. Each utterance reports its start when its delay is over, and
        //    each budget is counted from the finish of the utterance before.
        let narration = menu + ["Til 20", "Til 100"]
        health = VoiceHealth()
        turns = [health.handle(.stopAsked, at: 200)]
        for (index, phrase) in narration.enumerated() {
            turns.append(health.handle(said(index + 1, phrase, delay: index == 0 ? 0 : 0.2), at: 200))
        }
        c.check(turns.allSatisfy { $0 == .steady } && health.outstanding == 8 && near(health.nextLook, 208.6),
                "A narration of eight utterances waits as a whole, and its intro has the first budget")
        var clock = 200.0
        for (index, phrase) in narration.enumerated() {
            let begins = clock + (index == 0 ? 0 : 0.2)
            clock = begins + Double(phrase.count) / 13
            let quiet = health.handle(.started(id: index + 1), at: begins) == .steady && health.handle(.look, at: clock - 0.01) == .steady
                && health.handle(.finished(id: index + 1), at: clock) == .steady
            c.check(quiet && !health.isFailing && health.outstanding == 7 - index, "Utterance \(index + 1) of the narration finishes and the voice stays well")
            if index < 7 {
                c.check(near(health.nextLook, clock + 0.2 + 5 + 0.3 * Double(narration[index + 1].count)) && near(health.headDelay, 0.2),
                        "The budget of utterance \(index + 2) of the narration is counted from the finish of utterance \(index + 1)")
            } else {
                c.check(health == VoiceHealth(), "Nothing is remembered of a narration that has finished")
            }
        }

        //    A sentence that replaces a running one: a stop and a hand-over in one turn. The stop forgets the old
        //    sentence, so the new one's budget is counted from its own hand-over, and what the synthesizer reports
        //    of the old one afterwards changes nothing: a start that comes late, a cancel, or on some systems a
        //    finish.
        health = VoiceHealth()
        turns = [health.handle(.stopAsked, at: 300), health.handle(said(1, "Kan du lage 14?"), at: 300), health.handle(.started(id: 1), at: 300.05),
                 health.handle(.stopAsked, at: 302)]
        c.check(health == VoiceHealth(), "After a stop nothing waits and nothing is remembered")
        turns.append(health.handle(said(2, "Bygg 14 med stolpene."), at: 302))
        c.check(near(health.nextLook, 302 + 11.3) && health.outstanding == 1, "A sentence that replaces another has its budget from its own hand-over")
        let replaced = health
        turns += [health.handle(.started(id: 1), at: 302.03), health.handle(.cancelled(id: 1), at: 302.03), health.handle(.finished(id: 1), at: 302.03)]
        c.check(turns.allSatisfy { $0 == .steady } && health == replaced, "What is reported of a stopped sentence after the new one was handed over changes nothing")
        turns += [health.handle(.started(id: 2), at: 302.05), health.handle(.finished(id: 2), at: 304)]
        c.check(turns.allSatisfy { $0 == .steady } && health == VoiceHealth(), "A sentence in place of another never turns the voice failing")

        //    A sentence queued behind a running one: handing it over does not move the running sentence's budget,
        //    and its own is counted from the finish of the first.
        health = VoiceHealth()
        turns = [health.handle(said(1, "Riktig! 8 og 6 er 14."), at: 400), health.handle(said(2, "Du har klart alle oppgavene på Stolpeøya!"), at: 401)]
        c.check(near(health.nextLook, 400 + 11.3) && health.outstanding == 2, "A sentence queued behind another leaves the first one's budget where it was")
        turns.append(health.handle(.finished(id: 1), at: 402.5))
        c.check(near(health.nextLook, 402.5 + 17.3) && health.outstanding == 1, "The queued sentence's budget is counted from the finish of the first")
        turns.append(health.handle(.finished(id: 2), at: 405.9))
        c.check(turns.allSatisfy { $0 == .steady } && health == VoiceHealth(), "Two sentences in a row leave the voice well")

        // 4. The budget to its edge, with a delay: a look a millisecond before its end changes nothing, a look at
        //    its end or a millisecond after it turns the voice failing.
        var edge = VoiceHealth()
        _ = edge.handle(said(1, "En, to, tre, fire, fem.", delay: 0.45), at: 10)
        c.check(near(edge.nextLook, 22.35), "A budget with a delay: 0.45 s, 5 s and 23 characters end 12.35 s after the hand-over")
        let end = edge.nextLook ?? 0
        var early = edge, onTime = edge, late = edge
        c.equal(early.handle(.look, at: end - 0.001), .steady, "A look a millisecond before the budget's end")
        c.check(early == edge, "A look before the budget's end changes nothing")
        c.equal(onTime.handle(.look, at: end), .failed, "A look exactly at the budget's end")
        c.equal(late.handle(.look, at: end + 0.001), .failed, "A look a millisecond after the budget's end")
        c.check(onTime.isFailing && onTime.nextLook == nil && onTime.outstanding == 0 && !onTime.waits(1) && onTime == late,
                "When a budget is over, the voice is failing and nothing waits any longer")
        //    The same edge at a time as large as the times of today, to the last step that a time can take there.
        edge = VoiceHealth()
        _ = edge.handle(said(1, "Kan du lage 14?"), at: 820_000_000.123)
        let today = edge.nextLook ?? 0
        early = edge
        onTime = edge
        c.check(today == 820_000_000.123 + VoiceHealth.budget(characters: 15, delay: 0) && early.handle(.look, at: today.nextDown) == .steady && early == edge
                && onTime.handle(.look, at: today) == .failed,
                "At a time of today's size a budget ends to the step: a look one step before its end changes nothing, a look at it turns the voice failing")
        //    When the utterance before it finished later than the hand-over, the budget is counted from that finish.
        edge = VoiceHealth()
        _ = edge.handle(said(1, "Velg en lek."), at: 0)
        _ = edge.handle(said(2, "Kan du lage 14?", delay: 0.2), at: 0)
        _ = edge.handle(.finished(id: 1), at: 3)
        c.check(near(edge.nextLook, 12.7), "A budget after a finish: 0.2 s, 5 s and 15 characters from the finish at 3 s")
        early = edge
        c.check(early.handle(.look, at: 9.7) == .steady && early.handle(.look, at: 12.699) == .steady && early == edge,
                "A budget is not counted from the hand-over when the utterance before it finished later")
        c.equal(edge.handle(.look, at: edge.nextLook ?? 0), .failed, "A look at the end of a budget that is counted from the finish before it")
        //    An item of a narration that never reports: the voice is failing when that item's budget is over, and
        //    what the synthesizer reports of the items behind it, once the voice has stopped it, changes nothing.
        health = VoiceHealth()
        for (index, phrase) in narration.enumerated() {
            _ = health.handle(said(index + 1, phrase, delay: index == 0 ? 0 : 0.2), at: 500)
        }
        _ = health.handle(.finished(id: 1), at: 501)
        _ = health.handle(.finished(id: 2), at: 502)
        _ = health.handle(.finished(id: 3), at: 503.5)
        let silent = health.nextLook ?? 0
        c.check(near(silent, 503.5 + 0.2 + 5 + 0.3 * 7), "The fourth utterance of a narration has its budget from the finish of the third")
        c.equal(health.handle(.look, at: silent - 0.001), .steady, "A look before the end of a silent item's budget")
        c.equal(health.handle(.look, at: silent), .failed, "A narration whose fourth utterance never ends")
        c.check(health.outstanding == 0 && (4...8).allSatisfy { !health.waits($0) }, "What was left of the narration waits no longer")
        let given = health
        turns = (4...8).map { health.handle(.cancelled(id: $0), at: silent + 0.02) } + (4...8).map { health.handle(.finished(id: $0), at: silent + 0.03) }
        c.check(turns.allSatisfy { $0 == .steady } && health == given, "What is reported after the turn to failing of the utterances it stopped changes nothing")

        // 5. Stops. A narration is stopped and a sentence is said in the same turn; the eight cancels are reported
        //    afterwards, in any order, some of them seconds late: the voice is never failing, and the new
        //    sentence's budget stays where it was.
        health = VoiceHealth()
        for (index, phrase) in narration.enumerated() {
            _ = health.handle(said(index + 1, phrase, delay: index == 0 ? 0 : 0.2), at: 600)
        }
        turns = [health.handle(.started(id: 1), at: 600.05), health.handle(.stopAsked, at: 601), health.handle(said(9, "Kan du lage 14?"), at: 601)]
        for (order, id) in [3, 1, 8, 2, 7, 5, 4, 6].enumerated() {
            turns.append(health.handle(.cancelled(id: id), at: 601.02 + Double(order)))
        }
        c.check(turns.allSatisfy { $0 == .steady } && !health.isFailing && health.outstanding == 1, "Cancels that a stop asked for never turn the voice failing")
        c.check(near(health.nextLook, 601 + 9.5), "Cancels that a stop asked for do not move the new sentence's budget")
        //    A cancel is asked for only by a stop that was reported before it. The same cancel before the stop is
        //    the synthesizer giving up, whatever the two times are.
        var asked = VoiceHealth(), unasked = VoiceHealth()
        _ = asked.handle(said(1, "Kan du lage 14?"), at: 0)
        _ = unasked.handle(said(1, "Kan du lage 14?"), at: 0)
        c.check(asked.handle(.stopAsked, at: 1) == .steady && asked.handle(.cancelled(id: 1), at: 1) == .steady && !asked.isFailing,
                "A cancel that is reported after the stop of the same time was asked for")
        c.check(unasked.handle(.cancelled(id: 1), at: 1) == .failed && unasked.handle(.stopAsked, at: 1) == .steady && unasked.isFailing,
                "A cancel that is reported before the stop of the same time was not asked for")
        //    A cancel that nobody asked for, of an utterance that is not the head, is a fault as well.
        health = VoiceHealth()
        _ = health.handle(said(1, "Velg en lek."), at: 0)
        _ = health.handle(said(2, "Bygg tallet", delay: 0.2), at: 0)
        c.equal(health.handle(.cancelled(id: 2), at: 0.5), .failed, "An unasked cancel of an utterance behind the head")
        c.check(health.isFailing && health.outstanding == 0, "After an unasked cancel nothing waits any longer")
        //    Reports for identifiers that do not wait change nothing at all: one that finished, one that a later
        //    finish settled, one that was stopped, one that was never handed over. They are no look at the clock
        //    either: the cancels here are dated after the end of the head's budget.
        health = VoiceHealth()
        for id in 1...4 { _ = health.handle(said(id, "Del opp"), at: 700) }
        _ = health.handle(.finished(id: 1), at: 701)
        _ = health.handle(.finished(id: 3), at: 702)
        c.check(!health.waits(2) && health.waits(4) && health.outstanding == 1, "A finish settles every utterance that was handed over before it")
        c.check(near(health.nextLook, 702 + 7.1), "A finish that comes out of turn starts the budget of the head that is left")
        _ = health.handle(.stopAsked, at: 703)
        _ = health.handle(said(5, "Tallverkstedet"), at: 704)
        let settled = health
        turns = [1, 2, 3, 4, 99, -1].map { health.handle(.finished(id: $0), at: 714) } + [1, 2, 3, 4, 99, -1].map { health.handle(.cancelled(id: $0), at: 714.1) }
            + [1, 2, 3, 4, 99, -1].map { health.handle(.started(id: $0), at: 714.2) }
        c.check(turns.allSatisfy { $0 == .steady } && health == settled, "A report for an identifier that does not wait changes nothing")
        c.check(near(health.nextLook, 704 + 9.2) && health.outstanding == 1,
                "A report that changes nothing is no look either: the budget stays where it was, although it is over")
        //    The same reports while the voice is failing: none of them makes it well. In particular not the
        //    finish of a stopped utterance: where a synthesizer answers a stop with a finish, a voice that fails
        //    would otherwise count as well again in the turn after the voice stopped it.
        c.equal(health.handle(.look, at: 713.2 + 1), .failed, "A sentence that is over its budget")
        turns = [1, 2, 3, 4, 5, 99].map { health.handle(.finished(id: $0), at: 715) } + [5, 99].map { health.handle(.started(id: $0), at: 715) }
        c.check(turns.allSatisfy { $0 == .steady } && health.isFailing && health.outstanding == 0,
                "A finish or a start of an utterance that was stopped, or of one that is unknown, does not make a failing voice well")
        c.check(health.handle(said(6, "Del opp"), at: 730) == .steady && health.handle(.stopAsked, at: 731) == .steady
                && health.handle(.finished(id: 6), at: 731.01) == .steady && health.isFailing,
                "A sentence that is stopped while the voice is failing proves nothing by the finish that answers the stop")
        c.check(health.handle(said(7, "Del opp"), at: 740) == .steady && health.handle(.started(id: 7), at: 740.05) == .steady && health.isFailing && health.waits(7),
                "A start does not make a failing voice well")
        c.check(health.handle(.finished(id: 7), at: 741) == .recovered && health == VoiceHealth(),
                "A sentence that is spoken to its end while the voice is failing makes the voice well")

        // 6. What "the utterance before it" is. After a stop: nothing. The budget is counted from the hand-over,
        //    not from the stop and not from anything that is reported of what was stopped.
        health = VoiceHealth()
        _ = health.handle(said(1, "Velg en lek."), at: 900)
        _ = health.handle(.started(id: 1), at: 900.05)
        c.check(health.handle(.stopAsked, at: 905) == .steady && health.nextLook == nil, "A stop ends every budget")
        _ = health.handle(said(2, "Kan du lage 14?"), at: 905.5)
        _ = health.handle(.cancelled(id: 1), at: 906)
        c.check(near(health.nextLook, 905.5 + 9.5), "After a stop the budget is counted from the hand-over")
        c.equal(health.handle(.look, at: 915.1), .failed, "After a stop, the new sentence's own budget decides")
        //    The budget's start is the time of the event that made the utterance the head. When the clock was set
        //    back between the hand-over of a second utterance and the finish of the first, that event is the
        //    finish, although the hand-over bears the later time.
        var setBack = VoiceHealth()
        _ = setBack.handle(said(1, "En, to, tre, fire, fem."), at: 100.05)
        _ = setBack.handle(.handedOver(id: 2, characters: 20, delay: 0), at: 102.84)
        _ = setBack.handle(.finished(id: 1), at: 41.84)
        c.check(near(setBack.nextLook, 41.84 + 11), "A budget is counted from the finish before it, also when that finish bears an earlier time than both hand-overs")
        //    After the voice turned failing: the utterances that are handed over then wait as always, but no budget
        //    runs. The finish of any of them makes the voice well; it settles those before it, which never
        //    reported, and the head that is left has its whole budget from that finish.
        turns = [health.handle(said(3, "Bygg tallet"), at: 920), health.handle(.look, at: 940), health.handle(said(4, "Finn tallvennen"), at: 941),
                 health.handle(said(5, "Del opp", delay: 0.2), at: 941), health.handle(said(6, "Tallverkstedet", delay: 0.2), at: 941), health.handle(.look, at: 990)]
        c.check(turns.allSatisfy { $0 == .steady } && health.isFailing && health.nextLook == nil && health.outstanding == 4,
                "While the voice is failing, utterances are taken in and no budget runs")
        c.equal(health.handle(.cancelled(id: 4), at: 991), .steady, "An unasked cancel while the voice is failing already")
        c.check(health.isFailing && !health.waits(4) && health.waits(3) && health.outstanding == 3, "An unasked cancel while failing settles its utterance alone")
        c.equal(health.handle(.finished(id: 5), at: 1_000), .recovered, "The finish of an utterance that was handed over while the voice was failing")
        c.check(!health.isFailing && !health.waits(3) && !health.waits(5) && health.outstanding == 1 && health.waits(6),
                "The finish that makes the voice well settles what was handed over before it and nothing behind it")
        c.check(near(health.nextLook, 1_000 + 0.2 + 5 + 0.3 * 14) && near(health.headDelay, 0.2), "After the turn to well the head has its whole budget from that finish")
        c.equal(health.handle(.finished(id: 6), at: 1_001.5), .steady, "A second finish while the voice is well")
        c.check(health == VoiceHealth(), "A voice that is well again and has nothing to say is as new")
        //    The voice can fail again after it was well again: each turn is answered once.
        _ = health.handle(said(7, "Velg en lek."), at: 1_010)
        c.equal(health.handle(.look, at: 1_018.7), .failed, "A voice that was well again and hangs again")
        c.equal(health.handle(.look, at: 1_018.8), .steady, "The look after the one that turned the voice failing")

        // 7. The start of an utterance, and the stop that finds the head silent. A sentence is handed over and
        //    nothing is ever reported of it. A stop up to two seconds later judges nothing (a voice may still be
        //    loading), and a stop at two seconds to the step neither; one step later the voice is failing, and
        //    nothing waits any longer.
        var mute = VoiceHealth()
        _ = mute.handle(said(1, "Kan du lage 14?"), at: 100)
        let patienceEnds = 100 + VoiceHealth.patience
        var soon = mute, atTheEnd = mute, afterIt = mute, notSoon = mute
        c.equal(soon.handle(.stopAsked, at: 101.99), .steady, "A stop 1.99 s after a sentence that has reported no start")
        c.equal(notSoon.handle(.stopAsked, at: 102.01), .failed, "A stop 2.01 s after a sentence that has reported no start")
        c.equal(atTheEnd.handle(.stopAsked, at: patienceEnds), .steady, "A stop exactly at the end of the patience")
        c.check(soon == VoiceHealth() && atTheEnd == VoiceHealth(), "A stop within the patience forgets a silent sentence and leaves the voice well")
        c.equal(afterIt.handle(.stopAsked, at: patienceEnds.nextUp), .failed, "A stop one step after the end of the patience finds the head silent")
        c.check(afterIt.isFailing && afterIt.outstanding == 0 && afterIt.nextLook == nil && afterIt.headDelay == nil && !afterIt.waits(1),
                "A voice whose head a stop found silent is failing, and nothing waits any longer")
        //    The voice stops the synthesizer in that turn. If it reports that stop too, or the app stops once
        //    more, nothing waits any more: there is no second judgement, and nothing changes.
        var again = afterIt
        c.check(again.handle(.stopAsked, at: patienceEnds.nextUp) == .steady && again.handle(.stopAsked, at: 110) == .steady && again == afterIt,
                "The stop that follows the turn to failing out of a stop changes nothing")
        //    Not so after the turn to failing out of a hand-over, the one turn that leaves something waiting: the
        //    look that the hand-over takes first forgets the old utterances, and the hand-over's own utterance is
        //    taken in after that. The voice stops the synthesizer before it hands that utterance over, and does
        //    not report the stop. Reported, it would forget an utterance that is being spoken, and the finish
        //    that is to make the voice well would be the finish of a stopped utterance.
        var handedLate = mute
        c.check(handedLate.handle(said(2, "Bygg 14 med stolpene."), at: 109.5) == .failed && handedLate.isFailing && handedLate.outstanding == 1 && handedLate.waits(2),
                "The turn to failing out of a hand-over leaves that hand-over's own utterance waiting")
        var stopReported = handedLate
        c.check(stopReported.handle(.stopAsked, at: 109.5) == .steady && stopReported == afterIt && stopReported.handle(.finished(id: 2), at: 111) == .steady
                && stopReported.isFailing,
                "A stop reported after the turn to failing out of a hand-over forgets the utterance that is spoken, and its finish makes nothing well")
        c.check(handedLate.handle(.started(id: 2), at: 109.6) == .steady && handedLate.handle(.finished(id: 2), at: 111) == .recovered && handedLate == VoiceHealth(),
                "Left unreported, the voice's own stop after a turn out of a hand-over leaves the finish to make the voice well")
        //    The same edge at a time as large as the times of today.
        var muteToday = VoiceHealth()
        _ = muteToday.handle(said(1, "Kan du lage 14?"), at: 820_000_000.123)
        let endsToday = 820_000_000.123 + VoiceHealth.patience
        var afterToday = muteToday
        c.check(muteToday.handle(.stopAsked, at: endsToday) == .steady && afterToday.handle(.stopAsked, at: endsToday.nextUp) == .failed,
                "At a time of today's size the patience ends to the step: a stop at its end judges nothing, a stop one step later finds the head silent")
        //    Only a stop asks for the start. A look long after the patience judges nothing, and neither does a
        //    sentence that is queued behind the silent one: both leave it to its budget, which judges as before.
        var left = mute
        c.check(left.handle(.look, at: 104) == .steady && left == mute, "A look after the patience of a silent head changes nothing")
        c.check(left.handle(said(2, "Alle oppgavene er løst!"), at: 104) == .steady && !left.isFailing && left.outstanding == 2 && left.nextLook == mute.nextLook,
                "A sentence that is queued behind a silent head is taken in, and the head is not judged there")
        c.check(near(left.nextLook, 109.5) && left.handle(.look, at: 109.499) == .steady && left.handle(.look, at: 109.5) == .failed && left.outstanding == 0,
                "A silent head that nothing stops is judged at the end of its budget")
        //    A head with a delay is not expected to begin before its delay has run out: the patience begins there.
        for delay in [0.2, 0.45, 1.95] {
            var heldBack = VoiceHealth()
            _ = heldBack.handle(said(1, "Riktig! 8 og 6 er 14.", delay: delay), at: 100)
            let ends = 100 + delay + VoiceHealth.patience
            var past = heldBack
            c.check(heldBack.handle(.stopAsked, at: ends) == .steady && heldBack == VoiceHealth() && past.handle(.stopAsked, at: ends.nextUp) == .failed,
                    "The patience of a head that is held back for \(delay) s ends two seconds after that delay has run out")
        }
        //    A delay that is no number, or below zero, is none.
        for delay in [Double.nan, .infinity, -.infinity, -3] {
            var unheld = VoiceHealth()
            _ = unheld.handle(.handedOver(id: 1, characters: 12, delay: delay), at: 100)
            var past = unheld
            c.check(unheld.handle(.stopAsked, at: patienceEnds) == .steady && past.handle(.stopAsked, at: patienceEnds.nextUp) == .failed,
                    "The delay \(delay) adds nothing to the patience")
        }
        //    A start that the head has reported spares it, whenever the stop comes. The start itself turns nothing
        //    and moves no budget: it is remembered, and every answer is as it was before it.
        var begun = mute
        c.equal(begun.handle(.started(id: 1), at: 100.3), .steady, "The start of the head")
        c.check(begun != mute && !begun.isFailing && begun.nextLook == mute.nextLook && begun.outstanding == 1 && begun.headDelay == mute.headDelay && begun.waits(1),
                "The start of the head is remembered and changes no answer")
        for wait in [2.001, 4, 9.499] {
            var spared = begun
            c.check(spared.handle(.stopAsked, at: 100 + wait) == .steady && spared == VoiceHealth(),
                    "A head that has started is not judged by a stop \(wait) s after its hand-over")
        }
        //    A head that has started and never ends: no stop judges it while its budget runs, and its budget judges
        //    it as before, at a look or at the look that a stop takes first.
        var endless = begun, cutAtLast = begun
        c.check(endless.handle(.look, at: 109.499) == .steady && endless.handle(.look, at: 109.5) == .failed,
                "A head that has started and never ends is judged at the end of its budget")
        c.equal(cutAtLast.handle(.stopAsked, at: 110), .failed, "A stop after the budget's end of a head that has started finds the voice failing by the look it takes first")
        //    A second start adds nothing.
        var begunTwice = begun
        c.check(begunTwice.handle(.started(id: 1), at: 100.4) == .steady && begunTwice == begun, "A second start for the same utterance changes nothing")
        //    A start that comes late counts all the same when it was reported before the stop. Reported after the
        //    stop that judged, it is the start of a sentence that waits no longer, and makes nothing well.
        var slow = mute, tooSlow = mute
        c.check(slow.handle(.started(id: 1), at: 104.5) == .steady && slow.handle(.stopAsked, at: 104.6) == .steady && slow == VoiceHealth(),
                "A start that is reported late, before the stop, spares the head")
        c.check(tooSlow.handle(.stopAsked, at: 104.5) == .failed && tooSlow.handle(.started(id: 1), at: 104.6) == .steady && tooSlow == afterIt,
                "A start that is reported after the stop that found the head silent changes nothing")
        //    Whether the start was reported before the stop is all that counts, not when: a start that is reported
        //    while the head's delay still runs spares it, and so does one that bears a later time than the stop
        //    which is reported after it.
        var beforeItsDelay = VoiceHealth()
        turns = [beforeItsDelay.handle(said(1, "Riktig! 8 og 6 er 14.", delay: 1.95), at: 100), beforeItsDelay.handle(.started(id: 1), at: 100.1),
                 beforeItsDelay.handle(.stopAsked, at: 105)]
        c.check(turns.allSatisfy { $0 == .steady } && beforeItsDelay == VoiceHealth(), "A start that is reported while the head's delay still runs counts")
        var datedLater = mute
        c.check(datedLater.handle(.started(id: 1), at: 106) == .steady && datedLater.handle(.stopAsked, at: 105) == .steady && datedLater == VoiceHealth(),
                "A start that bears a later time than the stop reported after it counts: the order of the reports decides")
        //    A start for an identifier that does not wait changes nothing at all and does not speak for the head:
        //    one that was never handed over, one that was stopped, one that has ended.
        var strange = mute
        turns = [2, 99, -1, 0].map { strange.handle(.started(id: $0), at: 100.3) }
        c.check(turns.allSatisfy { $0 == .steady } && strange == mute, "A start for an identifier that was never handed over changes nothing")
        c.equal(strange.handle(.stopAsked, at: 103), .failed, "A start for an identifier that was never handed over does not speak for a silent head")
        var renewed = VoiceHealth()
        turns = [renewed.handle(said(1, "Velg en lek."), at: 100), renewed.handle(.started(id: 1), at: 100.05), renewed.handle(.stopAsked, at: 101),
                 renewed.handle(said(2, "Kan du lage 14?"), at: 101)]
        let unspoken = renewed
        turns.append(renewed.handle(.started(id: 1), at: 101.02))
        c.check(turns.allSatisfy { $0 == .steady } && renewed == unspoken, "A start that is reported of a stopped sentence changes nothing")
        c.equal(renewed.handle(.stopAsked, at: 103.5), .failed, "The start of a stopped sentence does not speak for the sentence that replaced it")
        //    Nor does it speak for a sentence that is handed over under the same identifier once more: that is a
        //    new utterance, and it has not started.
        var sameNumber = VoiceHealth()
        turns = [sameNumber.handle(said(1, "Velg en lek."), at: 100), sameNumber.handle(.started(id: 1), at: 100.05), sameNumber.handle(.stopAsked, at: 101),
                 sameNumber.handle(said(1, "Velg en lek."), at: 101)]
        c.check(turns.allSatisfy { $0 == .steady } && sameNumber.waits(1) && sameNumber.handle(.stopAsked, at: 103.5) == .failed,
                "An identifier that is handed over again after a stop has not started")
        var followed = VoiceHealth()
        turns = [followed.handle(said(1, "Velg en lek."), at: 100), followed.handle(said(2, "Bygg tallet", delay: 0.2), at: 100), followed.handle(.started(id: 1), at: 100.05),
                 followed.handle(.finished(id: 1), at: 101)]
        let unbegun = followed
        turns.append(followed.handle(.started(id: 1), at: 101.02))
        c.check(turns.allSatisfy { $0 == .steady } && followed == unbegun, "A start that is reported of a sentence that has ended changes nothing")
        //    A head that became the head by the finish of the utterance before it: its delay and the patience run
        //    from that finish, not from its hand-over.
        let secondEnds = 101 + 0.2 + VoiceHealth.patience
        var pastSecond = followed
        c.check(followed.handle(.stopAsked, at: secondEnds) == .steady && followed == VoiceHealth() && pastSecond.handle(.stopAsked, at: secondEnds.nextUp) == .failed,
                "The patience of an utterance that follows another ends two seconds after the finish before it and its own delay")
        //    Only the head is asked. The utterances behind a head that speaks have not begun, and no stop holds
        //    that against the voice; the start of an utterance behind it does not speak for a head that is silent.
        var several = VoiceHealth()
        for (index, phrase) in menu.enumerated() { _ = several.handle(said(index + 1, phrase, delay: index == 0 ? 0 : 0.2), at: 200) }
        var headSpeaks = several, otherSpeaks = several
        c.check(headSpeaks.handle(.started(id: 1), at: 200.05) == .steady && headSpeaks.handle(.stopAsked, at: 203) == .steady && headSpeaks == VoiceHealth(),
                "A narration whose first utterance has started is not judged when it is cut, although the others have not begun")
        c.equal(otherSpeaks.handle(.started(id: 2), at: 200.05), .steady, "The start of an utterance behind the head")
        c.check(otherSpeaks != several && otherSpeaks.nextLook == several.nextLook && otherSpeaks.outstanding == 6 && otherSpeaks.headDelay == several.headDelay,
                "The start of an utterance behind the head is remembered and changes no answer")
        c.equal(otherSpeaks.handle(.stopAsked, at: 203), .failed, "The start of an utterance behind it does not speak for a silent head")
        //    A start that an utterance reported while another was still the head (the two reports changed places)
        //    counts for it once it is the head.
        var swapped = several
        turns = [swapped.handle(.started(id: 1), at: 200.05), swapped.handle(.started(id: 2), at: 200.99), swapped.handle(.finished(id: 1), at: 201)]
        c.check(turns.allSatisfy { $0 == .steady } && swapped.handle(.stopAsked, at: 205) == .steady && swapped == VoiceHealth(),
                "A start that an utterance reported before it was the head counts for it")
        //    While the voice is failing a stop judges nothing, however long the head has been silent. Starts are
        //    remembered all the same; when a finish has made the voice well, the head that is left is asked like
        //    any other, with its delay and the patience from that finish.
        var down = afterIt
        turns = [down.handle(said(2, "Bygg tallet"), at: 300), down.handle(said(3, "Del opp", delay: 0.2), at: 300),
                 down.handle(said(4, "Tallverkstedet", delay: 0.2), at: 300)]
        var cut = down, wellAgain = down, begunEarly = down
        c.check(turns.allSatisfy { $0 == .steady } && cut.handle(.stopAsked, at: 320) == .steady && cut == afterIt,
                "A stop while the voice is failing judges nothing, however long its head was silent, and forgets what waits")
        turns = [wellAgain.handle(.started(id: 2), at: 300.05), wellAgain.handle(.finished(id: 2), at: 301)]
        let thirdEnds = 301 + 0.2 + VoiceHealth.patience
        var pastThird = wellAgain
        c.check(turns == [.steady, .recovered] && wellAgain.handle(.stopAsked, at: thirdEnds) == .steady && pastThird.handle(.stopAsked, at: thirdEnds.nextUp) == .failed,
                "After the turn to well the head that is left has its delay and the patience from that finish")
        turns = [begunEarly.handle(.started(id: 3), at: 300.9)]
        c.check(turns == [.steady] && begunEarly.isFailing && begunEarly != down && begunEarly.outstanding == 3,
                "A start while the voice is failing is remembered and makes nothing well")
        c.check(begunEarly.handle(.finished(id: 2), at: 301) == .recovered && begunEarly.handle(.stopAsked, at: 305) == .steady && begunEarly == VoiceHealth(),
                "A start that was reported while the voice was failing counts when the voice is well again")
        //    A sentence in place of a silent one, as the voice reports it: the stop, then the hand-over. The stop
        //    answers that the voice is failing; the new sentence is taken in by a voice that is failing, and when
        //    it is spoken to its end the voice is well again.
        var replacing = mute
        turns = [replacing.handle(.stopAsked, at: 103), replacing.handle(said(2, "Bygg 14 med stolpene."), at: 103)]
        c.check(turns == [.failed, .steady] && replacing.isFailing && replacing.waits(2) && replacing.outstanding == 1 && replacing.nextLook == nil,
                "The sentence that replaces a silent one is taken in while the voice is failing")
        c.check(replacing.handle(.started(id: 2), at: 103.1) == .steady && replacing.isFailing && replacing.handle(.finished(id: 2), at: 105) == .recovered
                && replacing == VoiceHealth(), "A voice that a stop found silent is well again when a sentence is spoken to its end")
        //    Equal times. After the patience and before the budget's end, a look, a stop and a hand-over of one
        //    time leave the voice failing in whatever order they are reported, and it is the stop that says so.
        let atOnce: [Event] = [.look, .stopAsked, said(2, "Del opp")]
        for order in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]] {
            var copy = mute
            let answers = order.map { copy.handle(atOnce[$0], at: 103) }
            let stoppedAfter = (order.firstIndex(of: 1) ?? 0) > (order.firstIndex(of: 2) ?? 0)
            c.check(answers == order.map { $0 == 1 ? Turn.failed : Turn.steady } && copy.isFailing && !copy.waits(1) && copy.waits(2) == !stoppedAfter,
                    "After the patience, in the order \(order.map { ["a look", "a stop", "a hand-over"][$0] }.joined(separator: ", ")): the stop finds the head silent")
        }
        //    A start is no look at the clock: reported after the end of its utterance's budget, before anybody
        //    looked, it judges nothing and saves nothing.
        var overdue = mute
        c.check(overdue.handle(.started(id: 1), at: 112) == .steady && !overdue.isFailing && overdue.nextLook == mute.nextLook,
                "A start after the budget's end is no look at the clock")
        c.equal(overdue.handle(.look, at: 112), .failed, "A start does not save an utterance whose budget is over")
        //    Times that are no number: neither a start nor a stop is taken in.
        var unplaced = mute
        turns = [Double.nan, .infinity, -.infinity].flatMap { time in [unplaced.handle(.started(id: 1), at: time), unplaced.handle(.stopAsked, at: time)] }
        c.check(turns.allSatisfy { $0 == .steady } && unplaced == mute, "A start and a stop at a time that is no number change nothing")
        c.equal(unplaced.handle(.stopAsked, at: 103), .failed, "A start at a time that is no number does not speak for the head")

        // 8. Memory. A voice that works, and a child who gets a new sentence every four seconds for twenty minutes:
        //    each sentence starts and is stopped before its end, so nothing is judged and nothing but the newest
        //    sentence is remembered. The value is the same as one that has only seen the last of the 300.
        health = VoiceHealth()
        var waiting = 0, quiet = true
        for id in 1...300 {
            let time = 2_000 + 4 * Double(id)
            for event in [Event.stopAsked, said(id, "Kan du lage \(id)?")] where health.handle(event, at: time) != .steady { quiet = false }
            if health.handle(.started(id: id), at: time + 0.05) != .steady { quiet = false }
            waiting = max(waiting, (max(1, id - 40)...id).filter { health.waits($0) }.count)
        }
        var newest = VoiceHealth()
        _ = newest.handle(said(300, "Kan du lage 300?"), at: 3_200)
        _ = newest.handle(.started(id: 300), at: 3_200.05)
        c.check(quiet && !health.isFailing, "A sentence that has started and is replaced before its budget is over is not judged")
        c.check(waiting == 1 && health.outstanding == 1 && (1...300).filter { health.waits($0) } == [300], "Of 300 sentences that replaced each other only the newest waits")
        c.check(health == newest, "What a stop has forgotten has left no trace")
        c.check(health.handle(.cancelled(id: 299), at: 3_201) == .steady && health.handle(.finished(id: 7), at: 3_201) == .steady
                && health.handle(.started(id: 299), at: 3_201) == .steady && health == newest,
                "A late report for a forgotten identifier changes nothing")
        //    A synthesizer that never reports anything, and the same child. No sentence reaches the end of its
        //    budget, so the budgets never judge. The stop of the second sentence does: it finds the first one
        //    silent four seconds after it was said. The voice turns failing once, and of the 299 sentences that it
        //    is given while it is failing only the newest is remembered.
        health = VoiceHealth()
        var foundSilent: [Double] = []
        waiting = 0
        for id in 1...300 {
            let time = 2_000 + 4 * Double(id)
            for event in [Event.stopAsked, said(id, "Kan du lage \(id)?")] where health.handle(event, at: time) != .steady { foundSilent.append(time) }
            waiting = max(waiting, (max(1, id - 40)...id).filter { health.waits($0) }.count)
        }
        newest = afterIt
        _ = newest.handle(said(300, "Kan du lage 300?"), at: 3_200)
        c.check(foundSilent == [2_008], "A synthesizer that reports nothing is found silent when its first sentence is replaced, and once only")
        c.check(health.isFailing && waiting == 1 && health == newest, "Of the sentences that a failing voice is given only the newest is remembered")
        //    What the three rules cannot see, and where it ends. The same synthesizer and a child who is quicker
        //    than the patience, with a new sentence every second and a half: no stop finds a head that should have
        //    begun, so nothing is judged, however long that goes on. The first sentence that is left alone for
        //    more than two seconds is judged at the stop that follows it; if nothing stops it, at its budget's end.
        health = VoiceHealth()
        quiet = true
        for id in 1...300 {
            for event in [Event.stopAsked, said(id, "Kan du lage \(id)?")] where health.handle(event, at: 2_000 + 1.5 * Double(id)) != .steady { quiet = false }
        }
        newest = VoiceHealth()
        _ = newest.handle(said(300, "Kan du lage 300?"), at: 2_450)
        c.check(quiet && health == newest, "A silent sentence that is replaced within the patience is not judged, and leaves no trace")
        var leftAlone = health
        c.equal(leftAlone.handle(.stopAsked, at: 2_452.5), .failed, "The first silent sentence that is left alone for more than the patience is judged at its stop")
        let alone = health.nextLook ?? 0
        c.check(near(alone, 2_459.8) && health.handle(.look, at: alone - 0.001) == .steady && health.handle(.look, at: alone) == .failed && health.outstanding == 0,
                "The first silent sentence that nothing stops is judged at its budget's end")
        //    And a synthesizer that reports a start for every sentence and never speaks one: every stop finds a
        //    head that has started, so only a sentence that is left alone for its whole budget shows it.
        health = VoiceHealth()
        quiet = true
        for id in 1...300 {
            let time = 2_000 + 4 * Double(id)
            for event in [Event.stopAsked, said(id, "Kan du lage \(id)?"), .started(id: id)] where health.handle(event, at: time) != .steady { quiet = false }
        }
        c.check(quiet && !health.isFailing && health.outstanding == 1, "A synthesizer that reports a start for sentences it never speaks is believed at every stop")
        c.equal(health.handle(.look, at: health.nextLook ?? 0), .failed, "A sentence that has started and is left alone is judged at its budget's end")
        //    Without a stop the queue itself is bounded: when sixteen utterances wait, one more is not taken in,
        //    and a report for it changes nothing.
        health = VoiceHealth()
        for id in 1...40 { _ = health.handle(said(id, "Del opp"), at: 4_000) }
        c.check(health.outstanding == 16 && (1...16).allSatisfy { health.waits($0) } && (17...40).allSatisfy { !health.waits($0) },
                "When sixteen utterances wait, one more is not taken in")
        let crowded = health
        c.check(health.handle(.finished(id: 17), at: 4_001) == .steady && health.handle(.cancelled(id: 40), at: 4_001) == .steady
                && health.handle(.started(id: 30), at: 4_001) == .steady && health == crowded,
                "A report for an utterance that was not taken in changes nothing")
        var room = crowded
        c.check(room.handle(said(90, "Del opp"), at: 4_007.2) == .failed && room.waits(90) && room.outstanding == 1,
                "A hand-over that finds the head of a full queue over its budget is taken in: the look comes first and makes room")
        //    The same while the voice is failing, when no look empties the queue.
        c.equal(health.handle(.look, at: 4_007.2), .failed, "The head of a full queue is over its budget")
        for id in 41...80 { _ = health.handle(said(id, "Del opp"), at: 4_008) }
        c.check(health.outstanding == 16 && (1...80).filter { health.waits($0) } == Array(41...56), "Sixteen utterances wait at the most, also while the voice is failing")
        //    An identifier that waits is not taken in a second time.
        health = VoiceHealth()
        _ = health.handle(said(1, "Velg en lek."), at: 0)
        var twice = health
        c.check(twice.handle(said(1, "Hvor store tall vil du leke med?"), at: 1) == .steady && twice == health, "An identifier that waits is not taken in a second time")
        //    Nor does the second hand-over take anything back: the utterance that waits keeps the start it has
        //    reported, so a stop long after its patience judges nothing.
        twice = health
        turns = [twice.handle(.started(id: 1), at: 0.05)]
        let begunOnce = twice
        turns.append(twice.handle(said(1, "Hvor store tall vil du leke med?"), at: 1))
        c.check(turns.allSatisfy { $0 == .steady } && twice == begunOnce && twice.handle(.stopAsked, at: 3) == .steady && twice == VoiceHealth(),
                "A second hand-over of an identifier that waits leaves its start alone")
        //    Whether it waits is asked after the look: when that look finds its first utterance over its budget, it
        //    waits no longer, and the hand-over is taken in.
        twice = health
        c.check(twice.handle(said(1, "Hvor store tall vil du leke med?", delay: 0.2), at: 8.6) == .failed && twice.waits(1) && twice.outstanding == 1
                && near(twice.headDelay, 0.2),
                "An identifier whose first utterance is over its budget is taken in again")
        //    Every utterance keeps its own delay and its own budget, however many wait before it.
        health = VoiceHealth()
        for id in 1...14 { _ = health.handle(said(id, "Del opp", delay: id == 1 ? 0 : 0.2 * Double(id)), at: 4_100) }
        _ = health.handle(.finished(id: 12), at: 4_130)
        c.check(health.outstanding == 2 && near(health.headDelay, 2.6) && near(health.nextLook, 4_130 + 2.6 + 7.1),
                "The thirteenth utterance of a queue has its own delay in its budget")

        // 9. A clock that jumps. The app is suspended in the middle of a sentence and comes back a minute later:
        //    the look that was due long ago judges nothing, and the budget is counted again from it. The sentence
        //    then goes on and ends, or it does not.
        var away = VoiceHealth()
        _ = away.handle(said(1, "Bygg 14 med stolpene."), at: 5_000)
        c.check(near(away.nextLook, 5_011.3), "A sentence of 21 characters has 11.3 s")
        c.equal(away.handle(.look, at: 5_061), .steady, "A look a minute after the app was left in the middle of a sentence")
        c.check(!away.isFailing && away.outstanding == 1 && near(away.nextLook, 5_061 + 11.3), "After a look that came too late the budget is counted again from that look")
        var resumed = away
        c.check(resumed.handle(.finished(id: 1), at: 5_062.2) == .steady && resumed == VoiceHealth(), "A sentence that goes on after the app came back ends as always")
        c.equal(away.handle(.look, at: 5_072.2), .steady, "A look before the end of the budget that was counted again")
        c.equal(away.handle(.look, at: 5_072.4), .failed, "A sentence that does not go on after the app came back is judged a budget later")
        //    The count begins again once for a head, not every time: a second look that comes too late for the same
        //    sentence judges it, whether it is a look, a hand-over or a stop. Otherwise looks that are always late
        //    (a timer that fires long after its time, a driver that only looks now and then) would never judge a
        //    synthesizer that reports nothing.
        away = VoiceHealth()
        _ = away.handle(said(1, "Bygg 14 med stolpene."), at: 5_000)
        _ = away.handle(.look, at: 5_061)
        var lateAgain = away, lateHandOver = away, lateStop = away
        c.equal(lateAgain.handle(.look, at: 5_161), .failed, "A second look that comes too late for the same sentence")
        var judgedInTime = VoiceHealth()
        _ = judgedInTime.handle(said(1, "Bygg 14 med stolpene."), at: 5_000)
        _ = judgedInTime.handle(.look, at: 5_012)
        c.check(lateAgain.isFailing && lateAgain.outstanding == 0 && lateAgain.nextLook == nil && lateAgain == judgedInTime,
                "After the second look that came too late the voice is failing like one that was judged in time, and nothing waits")
        c.check(lateHandOver.handle(said(2, "Del opp"), at: 5_161) == .failed && lateHandOver.waits(2) && lateHandOver.outstanding == 1,
                "A hand-over that is the second look to come too late finds the voice failing")
        c.equal(lateStop.handle(.stopAsked, at: 5_161), .failed, "A stop that is the second look to come too late finds the voice failing")
        //    A sentence that is looked at every eight seconds only, and never reports: the look at 16 s comes too
        //    late for a budget that ended at 8.6 s, the look at 32 s too late for the one that ended at 24.6 s.
        var seldom = VoiceHealth()
        _ = seldom.handle(said(1, "Velg en lek."), at: 0)
        turns = [8, 16, 24].map { seldom.handle(.look, at: $0) }
        c.check(turns.allSatisfy { $0 == .steady } && near(seldom.nextLook, 24.6),
                "Looked at every eight seconds, a silent sentence of twelve characters has its count begun again once")
        c.equal(seldom.handle(.look, at: 32), .failed, "Looked at every eight seconds, a silent sentence of twelve characters is judged at the fourth look")
        //    Once for each head: the utterance that follows a finish may be spared once in its own right, and so
        //    may a sentence that replaces another.
        away = VoiceHealth()
        _ = away.handle(said(1, "Velg en lek."), at: 6_500)
        _ = away.handle(said(2, "Bygg tallet", delay: 0.2), at: 6_500)
        turns = [away.handle(.look, at: 6_560), away.handle(.finished(id: 1), at: 6_561), away.handle(.look, at: 6_600)]
        c.check(turns.allSatisfy { $0 == .steady } && near(away.nextLook, 6_600 + 8.5),
                "The utterance behind one whose count began again has a count of its own to begin again")
        c.equal(away.handle(.look, at: 6_700), .failed, "The second look that comes too late for the utterance behind it")
        away = VoiceHealth()
        _ = away.handle(said(1, "Velg en lek."), at: 6_800)
        turns = [away.handle(.look, at: 6_860), away.handle(.stopAsked, at: 6_861)]
        c.check(turns.allSatisfy { $0 == .steady } && away == VoiceHealth(), "A stop leaves no trace of a count that had begun again")
        turns = [away.handle(said(2, "Velg en lek."), at: 6_861), away.handle(.look, at: 6_900)]
        c.check(turns.allSatisfy { $0 == .steady } && near(away.nextLook, 6_900 + 8.6),
                "A sentence that replaces one whose count began again has a count of its own to begin again")
        //    Once for a head, also when a sentence is queued behind it after its count began again: the head is
        //    the same utterance, so the next look that comes too late judges it.
        away = VoiceHealth()
        turns = [away.handle(said(1, "Velg en lek."), at: 6_000), away.handle(.look, at: 6_060), away.handle(said(2, "Bygg tallet", delay: 0.2), at: 6_061)]
        c.check(turns.allSatisfy { $0 == .steady } && away.outstanding == 2 && near(away.nextLook, 6_060 + 8.6) && away.handle(.look, at: 6_160) == .failed,
                "A sentence queued behind a head whose count began again gives that head no second count")
        //    The patience is counted again with the budget. A stop that is itself the look that comes too late
        //    judges nothing, although the sentence has reported no start for a minute: nobody watched the clock.
        //    After a look that came too late, the head has its delay and the patience once more from that look.
        away = VoiceHealth()
        _ = away.handle(said(1, "Bygg 14 med stolpene.", delay: 0.45), at: 5_000)
        var stoppedOnReturn = away
        c.check(stoppedOnReturn.handle(.stopAsked, at: 5_061) == .steady && stoppedOnReturn == VoiceHealth(),
                "A stop that is the first look to come too late judges a silent head neither by its budget nor by its start")
        _ = away.handle(.look, at: 5_061)
        let againEnds = 5_061 + 0.45 + VoiceHealth.patience
        var stoppedAfterReturn = away
        c.check(away.handle(.stopAsked, at: againEnds) == .steady && stoppedAfterReturn.handle(.stopAsked, at: againEnds.nextUp) == .failed,
                "After a look that came too late the patience of a silent head is counted again from that look, with its delay")
        //    A start is remembered across such a look: the head that had begun before the app was left is not
        //    asked again to begin.
        away = VoiceHealth()
        turns = [away.handle(said(1, "Bygg 14 med stolpene."), at: 5_000), away.handle(.started(id: 1), at: 5_000.05), away.handle(.look, at: 5_061),
                 away.handle(.stopAsked, at: 5_070)]
        c.check(turns.allSatisfy { $0 == .steady } && away == VoiceHealth(), "A head that had started before a look came too late is not found silent afterwards")
        //    And a start gives the head no second count to begin again: the next look that comes too late judges.
        away = VoiceHealth()
        turns = [away.handle(said(1, "Bygg 14 med stolpene."), at: 5_000), away.handle(.look, at: 5_061), away.handle(.started(id: 1), at: 5_062)]
        c.check(turns.allSatisfy { $0 == .steady } && away.handle(.look, at: 5_161) == .failed,
                "A start between two looks that come too late does not spare the head a second time")
        //    The edge of "too late": up to `lateness` after the budget's end a look judges, later it does not.
        away = VoiceHealth()
        _ = away.handle(said(1, "Bygg 14 med stolpene."), at: 5_000)
        let due = away.nextLook ?? 0
        var justInTime = away, tooLate = away
        c.equal(justInTime.handle(.look, at: due + VoiceHealth.lateness), .failed, "A look five seconds after the budget's end still judges")
        c.equal(tooLate.handle(.look, at: due + VoiceHealth.lateness + 0.001), .steady, "A look later than five seconds after the budget's end judges nothing")
        c.check(near(tooLate.nextLook, due + VoiceHealth.lateness + 0.001 + 11.3), "The look that came too late starts the count again")
        //    A stop and a hand-over look at the clock as a look does, so they treat a clock that jumped alike.
        justInTime = away
        tooLate = away
        c.check(justInTime.handle(said(2, "Del opp"), at: due + 1) == .failed && justInTime.outstanding == 1 && justInTime.waits(2),
                "A hand-over after the budget's end finds the voice failing, and its own utterance waits")
        c.check(tooLate.handle(said(2, "Del opp"), at: due + 60) == .steady && tooLate.outstanding == 2 && near(tooLate.nextLook, due + 60 + 11.3),
                "A hand-over that comes too late to judge starts the count again")
        justInTime = away
        tooLate = away
        c.check(justInTime.handle(.stopAsked, at: due + 1) == .failed && tooLate.handle(.stopAsked, at: due + 60) == .steady && !tooLate.isFailing,
                "A stop after the budget's end finds the voice failing, unless it comes too late to judge")
        //    A report is taken in before the clock is looked at: a finish that comes after the budget's end, before
        //    anybody looked, leaves the voice well.
        var lateReport = away
        c.check(lateReport.handle(.finished(id: 1), at: due + 2) == .steady && lateReport == VoiceHealth(), "A finish that comes late still counts")
        //    A look in the past: the clock was set back. Nothing changes, so the head waits that much longer; a
        //    sentence that is handed over then is counted from its own, earlier, time.
        var back = VoiceHealth()
        _ = back.handle(said(1, "Velg en lek."), at: 6_000)
        let ahead = back
        c.check(back.handle(.look, at: 5_000) == .steady && back.handle(.look, at: 0) == .steady && back.handle(.look, at: -6_000) == .steady && back == ahead,
                "A look in the past changes nothing")
        c.equal(back.handle(.stopAsked, at: 5_000), .steady, "A stop that bears a time before the hand-over of a silent head judges nothing")
        _ = back.handle(said(2, "Velg en lek."), at: 5_000)
        c.check(near(back.nextLook, 5_008.6), "After the clock was set back, a new sentence's budget is counted from the new time")
        c.check(back.handle(.finished(id: 2), at: 4_990) == .steady && back == VoiceHealth(), "A finish that is dated before its hand-over is taken in like any finish")
        //    Times before the reference date are times like any other.
        var before = VoiceHealth()
        _ = before.handle(said(1, "Velg en lek."), at: -100)
        let ancient = before.nextLook ?? 0
        c.check(near(ancient, -91.4) && before.handle(.look, at: ancient - 0.001) == .steady && before.handle(.look, at: ancient) == .failed,
                "An utterance that is handed over at a time below zero has its budget like any other")
        //    Equal times. At the end of a budget a look, a stop and a hand-over find the voice failing whichever
        //    of them is reported first, and only the first of them says so. The hand-over's own utterance waits
        //    when no stop is reported after it: that much depends on the order, and is meant to.
        var base = VoiceHealth()
        _ = base.handle(said(1, "Velg en lek."), at: 7_000)
        let over = base.nextLook ?? 0
        c.check(near(over, 7_008.6), "The budget whose end the next checks share ends 8.6 s after the hand-over")
        let three: [Event] = [.look, .stopAsked, said(2, "Del opp")]
        for order in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]] {
            var copy = base
            let answers = order.map { copy.handle(three[$0], at: over) }
            let stoppedAfter = (order.firstIndex(of: 1) ?? 0) > (order.firstIndex(of: 2) ?? 0)
            c.check(answers == [.failed, .steady, .steady] && copy.isFailing && !copy.waits(1) && copy.waits(2) == !stoppedAfter,
                    "At the end of a budget, in the order \(order.map { ["a look", "a stop", "a hand-over"][$0] }.joined(separator: ", ")): the first finds the voice failing")
        }
        var first = base, second = base
        c.check(failures(&first, [.look, .stopAsked], at: over) == 1 && failures(&second, [.stopAsked, .look], at: over) == 1 && first == second,
                "A look and a stop of the same time leave the same behind in either order")
        first = base
        second = base
        c.check(failures(&first, [.look, three[2]], at: over) == 1 && failures(&second, [three[2], .look], at: over) == 1 && first == second,
                "A look and a hand-over of the same time leave the same behind in either order")
        //    And a report that is reported before a look of the same time counts first: at the very end of its
        //    budget a finish saves the utterance. After the look it is the finish of an utterance that the turn
        //    to failing has stopped, and changes nothing.
        first = base
        second = base
        c.check(first.handle(.finished(id: 1), at: over) == .steady && first.handle(.look, at: over) == .steady && !first.isFailing,
                "A finish that is reported before the look at the end of its budget")
        c.check(second.handle(.look, at: over) == .failed && second.handle(.finished(id: 1), at: over) == .steady && second.isFailing,
                "A finish that is reported after the look at the end of its budget")
        //    A hand-over and a look at the time of the hand-over: the budget has only begun.
        first = VoiceHealth()
        c.check(failures(&first, [said(1, "Del opp"), .look, .look], at: 7_100) == 0 && near(first.nextLook, 7_107.1), "A look at the time of the hand-over judges nothing")

        // 10. The next look. There is none while nothing can change: before anything was said, after everything
        //     has ended, after a stop, and while the voice is failing. Else it is the end of the head's budget,
        //     later than the event that set it; a look before it changes nothing, and a look at it turns the voice
        //     failing. A start does not move it.
        health = VoiceHealth()
        c.check(health.nextLook == nil, "No look is asked for before anything was said")
        _ = health.handle(said(1, "Del opp", delay: 1.95), at: 8_000)
        c.check(near(health.nextLook, 8_000 + 1.95 + 5 + 2.1) && near(health.headDelay, 1.95), "The next look is the end of the head's budget, with its delay")
        _ = health.handle(.started(id: 1), at: 8_001.96)
        c.check(near(health.nextLook, 8_000 + 1.95 + 5 + 2.1) && near(health.headDelay, 1.95), "A start does not move the next look")
        _ = health.handle(.finished(id: 1), at: 8_003)
        c.check(health.nextLook == nil, "No look is asked for after everything has ended")
        _ = health.handle(said(2, "Del opp"), at: 8_010)
        _ = health.handle(.stopAsked, at: 8_011)
        c.check(health.nextLook == nil, "No look is asked for after a stop")
        _ = health.handle(said(3, "Del opp"), at: 8_020)
        _ = health.handle(.cancelled(id: 3), at: 8_020.1)
        _ = health.handle(said(4, "Del opp"), at: 8_030)
        c.check(health.isFailing && health.outstanding == 1 && health.nextLook == nil, "No look is asked for while the voice is failing, although an utterance waits")

        // 11. Times and numbers that are none. An event at a time that is no number is not taken in; a delay that
        //     is no number or below zero, and a count of characters below zero, add nothing to a budget.
        health = VoiceHealth()
        _ = health.handle(said(1, "Velg en lek."), at: 9_000)
        _ = health.handle(said(2, "Velg en lek."), at: 9_001)
        let sound = health
        turns = []
        for time in [Double.nan, .infinity, -.infinity] {
            for event in [said(3, "Del opp"), .started(id: 1), .started(id: 2), .finished(id: 2), .cancelled(id: 2), .cancelled(id: 1), .stopAsked, .look] {
                turns.append(health.handle(event, at: time))
            }
        }
        c.check(turns.allSatisfy { $0 == .steady } && health == sound, "An event at a time that is no number changes nothing")
        for delay in [Double.nan, .infinity, -.infinity, -3] {
            var odd = VoiceHealth()
            _ = odd.handle(.handedOver(id: 1, characters: 12, delay: delay), at: 9_100)
            c.check(near(odd.nextLook, 9_108.6) && near(odd.headDelay, 0) && near(VoiceHealth.budget(characters: 12, delay: delay), 8.6),
                    "The delay \(delay) adds nothing to a budget")
        }
        var odd = VoiceHealth()
        _ = odd.handle(.handedOver(id: 1, characters: -40, delay: 0.2), at: 9_100)
        c.check(near(odd.nextLook, 9_105.2) && near(VoiceHealth.budget(characters: Int.min, delay: 0), 5), "A count of characters below zero adds nothing to a budget")
        _ = odd.handle(.handedOver(id: 2, characters: Int.max, delay: 0), at: 9_100)
        _ = odd.handle(.finished(id: 1), at: 9_101)
        c.check(odd.nextLook.map { $0.isFinite } ?? false, "The next look is a time that a timer can wait for, however long the utterance")
        odd = VoiceHealth()
        _ = odd.handle(.handedOver(id: 1, characters: 400, delay: 3), at: 9_200)
        c.check(near(odd.nextLook, 9_328) && near(odd.headDelay, 3), "A delay of three seconds and 400 characters count in full")

        // 12. In front of the gate, driven as the voice drives both: a hand-over that makes its utterance the head
        //     is a request to the gate, with that utterance's delay, unless the voice is failing; a stop is a stop;
        //     the turn to failing is a stop; the turn to well is a request for the head that is left; a start tells
        //     the gate nothing; and the gate's poll is told that the voice speaks while the synthesizer claims so
        //     or an utterance waits. An utterance that is handed over behind another is no request: its delay runs
        //     from the end of the one before it, not from now, and the gate is held for it already.
        struct Driven {
            var health = VoiceHealth(), gate = SpeechGate()
            var failedAt: [Double] = []
            mutating func tell(_ event: VoiceHealth.Event, at now: Double) {
                switch health.handle(event, at: now) {
                case .steady: break
                case .failed:
                    gate.handle(.stop, at: now)
                    failedAt.append(now)
                case .recovered:
                    if let delay = health.headDelay { gate.handle(.request(delay: delay), at: now) }
                }
                switch event {
                case .stopAsked: gate.handle(.stop, at: now)
                case .handedOver:
                    if !health.isFailing, health.outstanding == 1, let delay = health.headDelay { gate.handle(.request(delay: delay), at: now) }
                case .started, .finished, .cancelled, .look: break
                }
            }
            mutating func poll(claimsToSpeak: Bool, at now: Double) {
                tell(.look, at: now)
                gate.handle(.poll(isSpeaking: claimsToSpeak || health.outstanding > 0), at: now)
            }
        }
        //     The simulator's first log: the gate is idle a hold after the cancel, well within a second of the
        //     request, although the synthesizer claims to speak for ever; and it is not taken again.
        var voice = Driven()
        voice.tell(.stopAsked, at: 0)
        for (index, phrase) in menu.enumerated() { voice.tell(said(index + 1, phrase, delay: index == 0 ? 0 : 0.2), at: 0) }
        c.check(voice.gate.voiceAudible(at: 0.1) && voice.gate.bedDucked(at: 0.1) && !voice.gate.isIdle(at: 0.1), "The simulator's first narration takes the gate")
        voice.tell(.started(id: 1), at: 0.106)
        voice.tell(.cancelled(id: 1), at: 0.133)
        c.check(voice.gate.isIdle(at: 0.133 + SpeechGate.hold) && voice.gate.isIdle(at: 1.0) && voice.failedAt == [0.133],
                "On the simulator the gate is idle within a second of the request")
        for time in [8.133, 16.0] { voice.poll(claimsToSpeak: true, at: time) }
        voice.tell(.stopAsked, at: 16.013)
        for (index, phrase) in menu.enumerated() { voice.tell(said(index + 7, phrase, delay: index == 0 ? 0 : 0.2), at: 16.013) }
        voice.poll(claimsToSpeak: true, at: 24.013)
        c.check(voice.gate.isIdle(at: 16.013) && !voice.gate.voiceAudible(at: 16.5) && voice.gate.isIdle(at: 30) && voice.failedAt == [0.133],
                "A failing voice does not take the gate again, although the synthesizer claims to speak")
        //     The simulator's second log: the gate is held for the one budget and is idle a hold after its end.
        voice = Driven()
        voice.tell(.stopAsked, at: 0.391)
        voice.tell(said(5, "En, to, tre, fire, fem."), at: 0.392)
        voice.poll(claimsToSpeak: true, at: 8.392)
        let budgetEnd = voice.health.nextLook ?? 0
        c.check(near(budgetEnd, 12.292) && !voice.gate.isIdle(at: budgetEnd - 0.001), "A voice that hangs without a report holds the gate until its budget is over")
        voice.poll(claimsToSpeak: true, at: budgetEnd)
        c.check(voice.gate.isIdle(at: budgetEnd + SpeechGate.hold) && voice.failedAt == [budgetEnd], "A hold after the budget's end the gate is idle")
        //     A voice that works, with a narration of five choices: the gate is busy until the last choice has
        //     ended, also in the pauses in which the synthesizer claims nothing, and the voice is never failing.
        voice = Driven()
        voice.tell(.stopAsked, at: 100)
        for (index, phrase) in menu.enumerated() { voice.tell(said(index + 1, phrase, delay: index == 0 ? 0 : 0.2), at: 100) }
        clock = 100
        var held = true
        for (index, phrase) in menu.enumerated() {
            let begins = clock + (index == 0 ? 0 : 0.2)
            clock = begins + Double(phrase.count) / 13
            voice.tell(.started(id: index + 1), at: begins)
            if voice.gate.isIdle(at: clock) || !voice.gate.bedDucked(at: clock) { held = false }
            voice.tell(.finished(id: index + 1), at: clock)
            guard index < 5 else { break }
            voice.poll(claimsToSpeak: false, at: clock + 0.1)            // in the pause before the next choice
            if voice.gate.isIdle(at: clock + 0.15) || !voice.gate.voiceAudible(at: clock + 0.15) { held = false }
        }
        c.check(held && voice.failedAt.isEmpty && !voice.health.isFailing, "A narration holds the gate until its last choice has ended, and the voice is never failing")
        voice.poll(claimsToSpeak: false, at: clock + 0.25)
        c.check(!voice.gate.isIdle(at: clock + 0.49) && voice.gate.isIdle(at: clock + 0.51), "The gate is idle half a second after the narration's last word")
        //     A narration that is held back so that notes can sound first: the homecoming's sentence 1.95 s after
        //     the screen appeared, the five choices behind it. The gate goes by the delay of the first utterance
        //     alone: the bed stays open until 1.35 s and count notes are allowed until 1.90 s, as for one sentence
        //     with that delay. The 0.2 s of the first choice run from the end of the sentence before it.
        voice = Driven()
        voice.tell(.stopAsked, at: 300)
        voice.tell(said(1, "Ti blomster ble én busk. Velg en lek.", delay: 1.95), at: 300)
        for (index, phrase) in menu.dropFirst().enumerated() { voice.tell(said(index + 2, phrase, delay: 0.2), at: 300) }
        c.check(!voice.gate.isIdle(at: 300) && !voice.gate.bedDucked(at: 301.34) && voice.gate.bedDucked(at: 301.36),
                "A narration that is held back for 1.95 s leaves the bed open until 1.35 s, and the gate is busy from the request")
        c.check(!voice.gate.voiceAudible(at: 301.89) && voice.gate.voiceAudible(at: 301.91), "A narration that is held back for 1.95 s allows count notes until 1.90 s")
        //     A sentence that is queued behind one which is itself held back for a strum does not move the start.
        voice = Driven()
        voice.tell(.stopAsked, at: 400)
        voice.tell(said(1, "Riktig! 8 og 6 er 14.", delay: 0.45), at: 400)
        voice.tell(said(2, "Du har klart alle oppgavene på Stolpeøya!"), at: 400.1)
        c.check(!voice.gate.voiceAudible(at: 400.39) && voice.gate.voiceAudible(at: 400.41) && voice.health.outstanding == 2,
                "A sentence queued behind one that is held back for 0.45 s leaves count notes allowed until 0.40 s")
        //     When the first sentence has finished, the queued one is the head, and the gate stays held for it.
        voice.tell(.finished(id: 1), at: 402.5)
        voice.poll(claimsToSpeak: false, at: 402.75)
        c.check(!voice.gate.isIdle(at: 403.1) && voice.gate.voiceAudible(at: 403.1) && voice.failedAt.isEmpty,
                "The gate is held across the end of a sentence for the one queued behind it")
        //     A voice that works again: the sentence that proves it is not ducked, what still waits behind it is.
        voice = Driven()
        voice.tell(said(1, "Velg en lek."), at: 200)
        voice.tell(.cancelled(id: 1), at: 200.1)
        voice.tell(.stopAsked, at: 210)
        for (index, phrase) in menu.enumerated() { voice.tell(said(index + 2, phrase, delay: index == 0 ? 0 : 0.2), at: 210) }
        c.check(voice.gate.isIdle(at: 210.5) && voice.health.outstanding == 6, "The first sentence after a failure is spoken without the gate")
        voice.tell(.finished(id: 2), at: 211)
        c.check(!voice.health.isFailing && voice.gate.bedDucked(at: 211) && !voice.gate.voiceAudible(at: 211.1) && voice.gate.voiceAudible(at: 211.15),
                "From the finish that proves the voice well, the gate is taken for what still waits, with the next delay")
        //     A synthesizer that reports nothing at all, and a new sentence every four seconds. The first sentence
        //     holds the gate until it is replaced; that stop finds it silent, the gate is idle a hold later, and no
        //     later sentence takes it.
        voice = Driven()
        var heldUntilReplaced = false, takenAgain = false
        for id in 1...10 {
            let time = 500 + 4 * Double(id)
            // What the gate answers a moment before each new sentence.
            if id == 2 { heldUntilReplaced = voice.failedAt.isEmpty && !voice.gate.isIdle(at: time - 0.01) && voice.gate.voiceAudible(at: time - 0.01) }
            if id > 2, !voice.gate.isIdle(at: time - 0.01) || voice.gate.voiceAudible(at: time - 0.01) || voice.gate.bedDucked(at: time - 0.01) { takenAgain = true }
            voice.tell(.stopAsked, at: time)
            voice.tell(said(id, "Kan du lage \(id)?"), at: time)
        }
        c.check(heldUntilReplaced && voice.failedAt == [508] && voice.gate.isIdle(at: 508 + SpeechGate.hold),
                "A synthesizer that reports nothing holds the gate until its first sentence is replaced, and a hold longer")
        c.check(!takenAgain && [540.5, 544, 600].allSatisfy { voice.gate.isIdle(at: $0) && !voice.gate.voiceAudible(at: $0) && !voice.gate.bedDucked(at: $0) }
                && voice.health.isFailing && voice.health.outstanding == 1,
                "Once a stop has found the voice silent, its sentences no longer take the gate")
        //     A voice that works and is slow to load: its first sentence would have begun three seconds after it
        //     was said, and the child tapped on after two and a half. The stop finds the head silent, so the voice
        //     counts as failing although it is well: the sentence that replaces the first is spoken without the
        //     gate, its finish makes the voice well, and the sentence after that takes the gate again.
        voice = Driven()
        voice.tell(.stopAsked, at: 600)
        voice.tell(said(1, "Velg en lek."), at: 600)
        voice.tell(.stopAsked, at: 602.5)
        voice.tell(said(2, "Kan du lage 14?"), at: 602.5)
        voice.tell(.started(id: 2), at: 602.51)
        c.check(voice.failedAt == [602.5] && voice.health.isFailing && voice.gate.isIdle(at: 602.5 + SpeechGate.hold) && !voice.gate.voiceAudible(at: 603.5),
                "A working voice whose first sentence is replaced before it began counts as failing, and its next sentence is spoken without the gate")
        voice.tell(.finished(id: 2), at: 604.1)
        voice.tell(.stopAsked, at: 606)
        voice.tell(said(3, "Bygg 14 med stolpene."), at: 606)
        voice.tell(.started(id: 3), at: 606.01)
        c.check(!voice.health.isFailing && voice.failedAt == [602.5] && voice.gate.voiceAudible(at: 606.1) && voice.gate.bedDucked(at: 606.1),
                "The sentence that is spoken to its end makes the voice well, and the next one takes the gate again")

        // 13. Seeded sequences against the rules once more, written as plainly as they can be: one list of
        //     everything that was ever handed over, from which nothing is removed, and each entry waits, was
        //     stopped or has ended, and has started or has not. Beside the comparison, what whoever drives the
        //     health relies on: an answer other than steady exactly when the judgement turned; a next look exactly
        //     while the voice is well and something waits, later than the event that set it, before which a look
        //     changes nothing and at which it turns the voice failing; two looks that come too late, at the most,
        //     until the voice is failing; a start that turns nothing, changes no answer and does nothing but spare
        //     its utterance at a later stop; and never more than sixteen utterances that wait.
        struct Plain {
            enum Fate { case waiting, stopped, ended }
            var entries: [(id: Int, delay: Double, budget: Double, started: Bool, fate: Fate)] = []
            var failing = false
            var countedFrom = 0.0
            var countedAgain = false
            var waiting: [Int] { entries.indices.filter { entries[$0].fate == .waiting } }
            var waitingIDs: [Int] { waiting.map { entries[$0].id } }
            var stoppedIDs: [Int] { entries.filter { $0.fate == .stopped }.map(\.id) }
            var startedIDs: [Int] { waiting.filter { entries[$0].started }.map { entries[$0].id } }
            var headDelay: Double? { waiting.first.map { entries[$0].delay } }
            var headHasStarted: Bool { waiting.first.map { entries[$0].started } ?? false }
            var nextLook: Double? {
                guard !failing, let head = waiting.first else { return nil }
                return countedFrom + entries[head].budget
            }
            /// Two seconds after the head's delay has run out; nil when nothing waits and while the voice is failing.
            var patienceEnds: Double? {
                guard !failing, let head = waiting.first else { return nil }
                return countedFrom + entries[head].delay + 2.0
            }

            mutating func stopEverything() {
                for index in waiting { entries[index].fate = .stopped }
                countedAgain = false
            }

            mutating func lookAtTheClock(_ now: Double) -> VoiceHealth.Turn {
                guard let end = nextLook, now >= end else { return .steady }
                if now > end + 5.0, !countedAgain {
                    countedFrom = now
                    countedAgain = true
                    return .steady
                }
                failing = true
                stopEverything()
                return .failed
            }

            mutating func take(_ event: VoiceHealth.Event, at now: Double) -> VoiceHealth.Turn {
                switch event {
                case .handedOver(let id, let characters, let delay):
                    let turn = lookAtTheClock(now)
                    if !waitingIDs.contains(id), waiting.count < 16 {
                        if waiting.isEmpty { countedFrom = now; countedAgain = false }
                        let pause = delay.isFinite && delay > 0 ? delay : 0
                        entries.append((id: id, delay: pause, budget: pause + 5.0 + 0.30 * Double(max(0, characters)), started: false, fate: .waiting))
                    }
                    return turn
                case .stopAsked:
                    var turn = lookAtTheClock(now)
                    if let end = patienceEnds, now > end, !headHasStarted {
                        failing = true
                        turn = .failed
                    }
                    stopEverything()
                    return turn
                case .look:
                    return lookAtTheClock(now)
                case .started(let id):
                    if let found = waiting.first(where: { entries[$0].id == id }) { entries[found].started = true }
                    return .steady
                case .finished(let id):
                    guard let found = waiting.first(where: { entries[$0].id == id }) else { return .steady }
                    for index in waiting where index <= found { entries[index].fate = .ended }
                    countedFrom = now
                    countedAgain = false
                    let wasFailing = failing
                    failing = false
                    return wasFailing ? .recovered : .steady
                case .cancelled(let id):
                    guard let found = waiting.first(where: { entries[$0].id == id }) else { return .steady }
                    entries[found].fate = .ended
                    if failing { return .steady }
                    failing = true
                    stopEverything()
                    return .failed
                }
            }
        }
        var random = SeededGenerator(seed: 0x70CE)
        func roll(_ bound: Int) -> Int { Int(random.next() % UInt64(bound)) }
        let gaps = [0, 0.001, 0.02, 0.133, 0.2, 0.5, 1, 2, 3, 4, 4.999, 5, 5.001, 8.6, 12, 30, 61]
        let lengths = [0, 1, 6, 7, 12, 15, 23, 41, 80, -3]
        let delays = [0, 0, 0, 0.2, 0.2, 0.45, 1.95, 0.2, -1, .nan, .infinity]
        var met = (gaveUp: 0, overBudget: 0, recovered: 0, tooLate: 0, tooLateAgain: 0, ignored: 0, twice: 0, crowded: 0, outOfTurn: 0, ofStopped: 0)
        var starts = (ofTheHead: 0, behindIt: 0, ofNone: 0, second: 0, whileFailing: 0)
        var stops = (foundSilent: 0, sparedByStart: 0, withinPatience: 0, atItsEnd: 0, oneStepLater: 0, sparedByLateLook: 0, whileFailing: 0)
        for sequence in 1...300 {
            var health = VoiceHealth(), plain = Plain()
            var now = 10_000.0 * Double(sequence)
            var lastID = 0
            var asWritten = true, turnsAnswered = true, looksHold = true, startsHold = true, bounded = true
            func someID() -> Int {
                let waiting = plain.waitingIDs, stopped = plain.stoppedIDs
                switch roll(8) {
                case 0, 1, 2: return waiting.first ?? lastID
                case 3, 4: return waiting.isEmpty ? lastID : waiting[roll(waiting.count)]
                case 5: return stopped.isEmpty ? lastID : stopped[stopped.count - 1 - roll(min(3, stopped.count))]
                case 6: return lastID + 1 + roll(3)
                default: return 1 + roll(max(1, lastID))
                }
            }
            func handOver() -> Event {
                lastID += 1
                return .handedOver(id: lastID, characters: lengths[roll(lengths.count)], delay: delays[roll(delays.count)])
            }
            for _ in 0..<40 {
                var events: [Event]
                if plain.countedAgain, let next = health.nextLook, roll(3) > 0 {
                    // The head's count has begun again once. More often than the rolls below would have it, the
                    // next thing that looks at the clock comes too late as well.
                    now = next + VoiceHealth.lateness + [0.001, 7, 61][roll(3)]
                    switch roll(3) {
                    case 0: events = [.stopAsked]
                    case 1: events = [handOver()]
                    default: events = [.look]
                    }
                } else if let end = plain.patienceEnds, let next = health.nextLook, roll(5) == 0 {
                    // The voice is well and something waits. More often than the rolls below would have it, the
                    // next thing is a stop: at the very end of the head's patience, one step to either side of
                    // it, a second after it, or too late to judge.
                    now = [end, end, end.nextUp, end.nextUp, end.nextDown, end + 1, next + VoiceHealth.lateness + 0.001][roll(7)]
                    events = roll(2) == 0 ? [.stopAsked] : [.stopAsked, handOver()]
                } else {
                    switch roll(12) {
                    case 0: break
                    case 1: now = health.nextLook ?? now
                    case 2: now = health.nextLook.map { $0 - 0.001 } ?? now
                    case 3: now = health.nextLook.map { $0 + VoiceHealth.lateness } ?? now
                    case 4: now = health.nextLook.map { $0 + VoiceHealth.lateness + 0.001 } ?? now
                    case 5: now -= [0.5, 20][roll(2)]
                    default: now += gaps[roll(gaps.count)]
                    }
                    switch roll(32) {
                    case 0...1: events = [handOver()]
                    case 2...3: events = [handOver(), .started(id: lastID)]
                    case 4: events = [.stopAsked] + (0..<(2 + roll(7))).map { _ in handOver() }
                    case 5: events = [.stopAsked, handOver()]
                    case 6...8: events = [.stopAsked, handOver(), .started(id: lastID)]
                    case 9: events = [.stopAsked]
                    case 10...15: events = [.finished(id: someID())]
                    case 16...17: events = [.cancelled(id: someID())]
                    case 18: events = [.handedOver(id: someID(), characters: lengths[roll(lengths.count)], delay: 0)]
                    case 19: events = (0..<(10 + roll(10))).map { _ in handOver() }
                    case 20...25: events = [.started(id: someID())]
                    default: events = [.look]
                    }
                }
                for event in events {
                    let before = health
                    let headWas = plain.waitingIDs.first, patienceEnded = plain.patienceEnds, headHadStarted = plain.headHasStarted
                    var reported: Int?
                    var firstStart = false
                    switch event {
                    case .finished(let id):
                        reported = id
                        if before.waits(id), headWas != id { met.outOfTurn += 1 }
                    case .cancelled(let id): reported = id
                    case .started(let id):
                        let waits = plain.waitingIDs.contains(id)
                        firstStart = waits && !plain.startedIDs.contains(id)
                        if !waits { starts.ofNone += 1 } else if headWas == id { starts.ofTheHead += 1 } else { starts.behindIt += 1 }
                        if waits, !firstStart { starts.second += 1 }
                        if waits, plain.failing { starts.whileFailing += 1 }
                    case .handedOver, .stopAsked, .look: break
                    }
                    if let reported, plain.stoppedIDs.contains(reported) { met.ofStopped += 1 }
                    let turn = health.handle(event, at: now)
                    if turn != plain.take(event, at: now) || health.isFailing != plain.failing || health.nextLook != plain.nextLook
                        || health.outstanding != plain.waiting.count || health.headDelay != plain.headDelay { asWritten = false }
                    var nowhere = before
                    if nowhere.handle(event, at: .nan) != .steady || nowhere != before { asWritten = false }
                    let turned: Turn = health.isFailing == before.isFailing ? .steady : (health.isFailing ? .failed : .recovered)
                    if turn != turned { turnsAnswered = false }
                    var takenIn = true, judges = false, movesTheLook = true
                    switch event {
                    case .finished: takenIn = health != before
                    case .cancelled:
                        takenIn = health != before
                        if turn == .failed { met.gaveUp += 1 }
                    case .handedOver(let id, _, _):
                        if before.waits(id) { met.twice += 1 } else if !health.waits(id) { met.crowded += 1 }
                        judges = true
                    case .look: judges = true
                    case .started:
                        // A start turns nothing and changes no answer. It is remembered when its utterance waits and
                        // had not started; else it changes nothing at all. And it does nothing but spare: whenever
                        // the stop comes, the value that heard the start answers like the one that did not and is
                        // left like it, or it answers steady where the other finds its head silent.
                        movesTheLook = false
                        if turn != .steady || health.isFailing != before.isFailing || health.nextLook != before.nextLook || health.outstanding != before.outstanding
                            || health.headDelay != before.headDelay || (health != before) != firstStart { startsHold = false }
                        for wait in [0, 1.999, 2, 2.001, 7, 61] {
                            var heard = health, unheard = before
                            let withIt = heard.handle(.stopAsked, at: now + wait), withoutIt = unheard.handle(.stopAsked, at: now + wait)
                            if withIt == withoutIt ? heard != unheard : (withIt != .steady || withoutIt != .failed) { startsHold = false }
                        }
                    case .stopAsked:
                        // The rule once more, without the list's own stop: the voice turns failing at a stop exactly
                        // when the look that the stop takes first turns it, or that look changes nothing and the
                        // head has reported no start although its patience is over.
                        var looked = before
                        let byBudget = looked.handle(.look, at: now) == .failed
                        let silent = patienceEnded != nil && !headHadStarted
                        let afterPatience = patienceEnded.map { now > $0 } ?? false
                        if (turn == .failed) != (byBudget || (silent && afterPatience && looked == before)) { asWritten = false }
                        if turn == .failed, !byBudget { stops.foundSilent += 1 }
                        if turn == .failed, !byBudget, now == patienceEnded?.nextUp { stops.oneStepLater += 1 }
                        if before.isFailing, before.outstanding > 0 { stops.whileFailing += 1 }
                        if turn == .steady, afterPatience { if looked != before { stops.sparedByLateLook += silent ? 1 : 0 } else { stops.sparedByStart += 1 } }
                        if turn == .steady, silent, !afterPatience { if now == patienceEnded { stops.atItsEnd += 1 } else { stops.withinPatience += 1 } }
                    }
                    if !takenIn { met.ignored += 1 }
                    if turn == .failed, judges { met.overBudget += 1 }
                    if turn == .recovered { met.recovered += 1 }
                    if judges, let was = before.nextLook, now > was + VoiceHealth.lateness {
                        met.tooLate += 1
                        if turn == .failed { met.tooLateAgain += 1 }
                    }
                    if (health.nextLook == nil) != (health.isFailing || health.outstanding == 0) { looksHold = false }
                    if let next = health.nextLook {
                        if takenIn, movesTheLook, next <= now { looksHold = false }
                        for time in [next - 0.001, next - 4.9, min(now, next) - 30] {
                            var probe = health
                            if probe.handle(.look, at: time) != .steady || probe != health { looksHold = false }
                        }
                        var probe = health
                        if probe.handle(.look, at: next) != .failed || !probe.isFailing || probe.nextLook != nil || probe.outstanding != 0 { looksHold = false }
                        // Looks that come too late: the first begins the count again, with a next look after it;
                        // the second, however late, finds the voice failing.
                        probe = health
                        var lateLooks = 0, time = next
                        while lateLooks < 3, !probe.isFailing, let end = probe.nextLook {
                            time = max(time, end) + VoiceHealth.lateness + [0.001, 61, 100_000][lateLooks]
                            let answer = probe.handle(.look, at: time)
                            lateLooks += 1
                            if answer == .steady, !(probe.nextLook.map { $0 > time } ?? false) { looksHold = false }
                        }
                        if !probe.isFailing || lateLooks != (plain.countedAgain ? 1 : 2) { looksHold = false }
                    } else {
                        for wait in [-30, 0, 0.001, 5, 61, 100_000] {
                            var probe = health
                            if probe.handle(.look, at: now + wait) != .steady || probe != health { looksHold = false }
                        }
                    }
                    if health.outstanding > VoiceHealth.memory { bounded = false }
                }
                // Which utterances wait, identifier by identifier, once the events of this time are taken in.
                if (0...lastID + 4).filter({ health.waits($0) }) != plain.waitingIDs.sorted() { asWritten = false }
            }
            c.check(asWritten, "Seeded sequence \(sequence): the health must answer as its rules are written")
            c.check(turnsAnswered, "Seeded sequence \(sequence): an answer other than steady without a turn of the judgement, or a turn without its answer")
            c.check(looksHold, "Seeded sequence \(sequence): the next look is missing, not later than its event, or a look does not do what it says")
            c.check(startsHold, "Seeded sequence \(sequence): a start turned the judgement, changed an answer, or did more than spare its utterance at a stop")
            c.check(bounded, "Seeded sequence \(sequence): more than sixteen utterances wait")
        }
        c.check(min(met.gaveUp, met.overBudget, met.recovered, met.tooLate, met.tooLateAgain, met.ignored, met.twice, met.crowded, met.outOfTurn, met.ofStopped) >= 50,
                "The seeded sequences meet one of the cases too seldom to compare anything: \(met)")
        c.check(min(starts.ofTheHead, starts.behindIt, starts.ofNone, starts.second, starts.whileFailing) >= 50,
                "The seeded sequences report one kind of start too seldom to compare anything: \(starts)")
        c.check(min(stops.foundSilent, stops.sparedByStart) >= 150
                && min(stops.withinPatience, stops.atItsEnd, stops.oneStepLater, stops.sparedByLateLook, stops.whileFailing) >= 50,
                "The seeded sequences meet one kind of stop too seldom to compare anything: \(stops)")
    }

    // MARK: Garden moments

    // The springs, the zones and pieces of the particle effects, the pickers, the frozen state and the budget
    // of every moment.

    /// The numbers behind the motion must hold what the screens build on: every spring is slow enough to
    /// follow and at rest inside its tier, no particle ever leaves the grass or the sky that it was given,
    /// the puff's motion never repeats from one solve to the next, and whatever follows a spoken sentence (a
    /// count-along, a cell, a strum) ends inside the time that the budget gives it.
    static func checkGardenMoments(_ c: LogicChecker) {
        // Springs: slow enough to follow, a small overshoot, and at rest inside the tier that uses them.
        let springs: [(name: String, spring: FeelSpring, tier: Double, overshoot: Double, hertz: Double, settled: Double)] = [
            ("drop", .drop, Juice.step, 0.095, 2.50, 0.302),
            ("place", .place, Juice.step, 0.011, 2.04, 0.174),
            ("pop", .pop, Juice.step, 0.095, 2.50, 0.302),
            ("countPulse", .countPulse, Juice.step, 0.126, 2.78, 0.278),
            ("cardDrop", .cardDrop, Juice.ten, 0.054, 1.63, 0.430),
            ("wobble", .wobble, 1.0, 0.309, 1.87, 0.873),
        ]
        for entry in springs {
            let settled = entry.spring.settleTime(within: 0.02)
            c.check(entry.spring.ringHertz < 3, "The spring \(entry.name) rings at \(entry.spring.ringHertz) Hz, not below 3 Hz")
            c.check(entry.name == "wobble" || entry.spring.overshoot <= 0.13,
                    "The spring \(entry.name) overshoots by \(entry.spring.overshoot), more than 13 %")
            c.check(settled <= entry.tier, "The spring \(entry.name) settles after \(settled) s, outside its tier of \(entry.tier) s")
            c.check(abs(entry.spring.overshoot - entry.overshoot) < 0.0006, "Overshoot of \(entry.name): \(entry.spring.overshoot)")
            c.check(abs(entry.spring.ringHertz - entry.hertz) < 0.006, "Ringing of \(entry.name): \(entry.spring.ringHertz) Hz")
            c.check(abs(settled - entry.settled) < 0.0015, "Settling of \(entry.name): \(settled) s")
        }
        // The settle time follows the response itself, not its decay envelope, and a spring that cannot ring
        // has neither an overshoot nor a frequency.
        c.check(FeelSpring.countPulse.settleTime(within: 0.02) < 0.3, "countPulse must settle by its response, not by its envelope")
        c.check(FeelSpring.drop.settleTime(within: 0.02) > FeelSpring.drop.settleTime(within: 0.2), "A wider tolerance settles sooner")
        for damping in [1.0, 1.5] {
            let stiff = FeelSpring(response: 0.3, damping: damping)
            c.check(stiff.overshoot == 0 && stiff.ringHertz == 0, "A spring with damping \(damping) does not ring")
            c.check(stiff.settleTime(within: 0.02) > 0 && stiff.settleTime(within: 0.02) < 1, "A spring with damping \(damping) settles")
        }
        c.equal(FeelSpring(response: 0.3, damping: 0).settleTime(within: 0.02), 3.0, "A spring without damping never settles")

        // Zones: the grass wings keep clear of the sound capsule and of the screen's edges.
        for (width, height) in [(1366.0, 1024.0), (834.0, 1194.0), (320.0, 700.0)] {
            for inset in [0.0, 20.0] {
                let wings = PuffField.grassZones(width: width, height: height, bottomInset: inset)
                c.equal(wings.count, 2, "Grass wings at \(width) x \(height)")
                guard wings.count == 2 else { continue }
                c.equal(wings[0], StageZone(minX: 12, maxX: width / 2 - 110, minY: height - inset - 86, maxY: height - 6),
                        "Left wing at \(width) x \(height), inset \(inset)")
                c.equal(wings[1], StageZone(minX: width / 2 + 110, maxX: width - 12, minY: height - inset - 86, maxY: height - 6),
                        "Right wing at \(width) x \(height), inset \(inset)")
            }
        }
        c.equal(PuffField.grassZones(width: 284, height: 700, bottomInset: 0).count, 2, "Wings of 20 pt are kept")
        c.equal(PuffField.grassZones(width: 283, height: 700, bottomInset: 0).count, 0, "Wings under 20 pt are dropped")
        c.equal(PuffField.grassZones(width: 834, height: 1194, bottomInset: 0, footer: 60),
                [StageZone(minX: 12, maxX: 307, minY: 1140, maxY: 1188), StageZone(minX: 527, maxX: 822, minY: 1140, maxY: 1188)],
                "The wings follow the footer's height")
        c.equal(PuffField.pieces(.puff, seed: 1, zones: [], at: 0.5).count, 0, "No zone, no puff")
        c.equal(PuffField.wave(seed: 1, zones: [], at: 0.5).count, 0, "No zone, no wave")

        // The sky above the completion card: at most 150 pt and 18 % of the height, 8 pt clear of the card,
        // and no zone at all when less than 40 pt of sky lies above the card or the card's top is unknown.
        c.equal(PuffField.skyZone(width: 1366, height: 1024, cardTop: 240), StageZone(minX: 12, maxX: 1354, minY: 12, maxY: 150), "Sky capped at 150 pt")
        c.equal(PuffField.skyZone(width: 320, height: 700, cardTop: 240), StageZone(minX: 12, maxX: 308, minY: 12, maxY: 126), "Sky capped at 18 % of the height")
        c.equal(PuffField.skyZone(width: 834, height: 1194, cardTop: 100), StageZone(minX: 12, maxX: 822, minY: 12, maxY: 92), "Sky ends 8 pt above the card")
        c.equal(PuffField.skyZone(width: 834, height: 1194, cardTop: 60), StageZone(minX: 12, maxX: 822, minY: 12, maxY: 52), "40 pt of sky is enough")
        c.check(PuffField.skyZone(width: 834, height: 1194, cardTop: 59.5) == nil, "Less than 40 pt of sky above the card is no zone")
        c.check(PuffField.skyZone(width: 834, height: 1194, cardTop: 0) == nil, "A card at the top leaves no sky")
        c.check(PuffField.skyZone(width: 834, height: 200, cardTop: 190) == nil, "A window too low for 40 pt of sky has no zone")
        c.check(PuffField.skyZone(width: 834, height: 1194, cardTop: nil) == nil, "No sky zone while the card's top is unknown")

        // The pieces: every kind of effect, 200 seeds, three screen sizes, sampled thirty times a second.
        // The drawn sizes are the overlay's (GardenStage.swift draws a petal as a capsule of 5 x 11 pt and a leaf
        // as a leaf shape of 7 x 14 pt); no declaration hands them out, so the check carries them.
        let petal = (width: 5.0, length: 11.0), leaf = (width: 7.0, length: 14.0)
        // The same holds for the lengths of the puff and the wave, which PuffField and the overlay's clock keep
        // as private figures.
        let puffSeconds = 1.1, waveSeconds = 3.0
        c.check(petal.length / petal.width >= 1.6 && leaf.length / leaf.width >= 1.6, "No piece is rounder than 1.6 : 1")
        c.check(Juice.puffPieces <= 24 && Juice.breezePieces <= 24 && Juice.wavePieces <= 24, "At most 24 pieces at a time")
        for (width, height, inset, cardTop) in [(1366.0, 1024.0, 20.0, 240.0), (834.0, 1194.0, 20.0, 330.0), (320.0, 700.0, 0.0, 68.0)] {
            let grass = PuffField.grassZones(width: width, height: height, bottomInset: inset)
            let sky = PuffField.skyZone(width: width, height: height, cardTop: cardTop)
            c.check(sky != nil, "A sky zone at \(width) x \(height)")
            for seed in UInt64(1)...200 {
                for kind in PuffKind.allCases {
                    checkBurst(c, "\(kind) \(seed) at \(width) x \(height)", zones: grass, length: puffSeconds, most: Juice.puffPieces,
                               longest: leaf.length) { PuffField.pieces(kind, seed: seed, zones: grass, at: $0) }
                }
                checkBurst(c, "wave \(seed) at \(width) x \(height)", zones: grass, length: waveSeconds, most: Juice.wavePieces,
                           longest: leaf.length) { PuffField.wave(seed: seed, zones: grass, at: $0) }
                guard let sky else { continue }
                for seconds in [Juice.cardFinished, Juice.islandFinished] {
                    checkBurst(c, "breeze of \(seconds) s \(seed) at \(width) x \(height)", zones: [sky], length: seconds,
                               most: Juice.breezePieces, longest: leaf.length) {
                        PuffField.breeze(seed: seed, zone: sky, seconds: seconds, at: $0)
                    }
                }
            }
        }
        // The narrowest footer that still has wings (20 pt each, which leaves a piece's centre 4 pt of room), and
        // a sky of exactly 40 pt above its card: the edges of both rules, sampled like the three screens.
        let narrowGrass = PuffField.grassZones(width: 284, height: 700, bottomInset: 0)
        let narrowSky = PuffField.skyZone(width: 284, height: 700, cardTop: 60)
        c.check(narrowGrass.count == 2 && narrowSky != nil, "The narrowest footer has two wings and a sky of 40 pt")
        for seed in UInt64(1)...40 {
            for kind in PuffKind.allCases {
                checkBurst(c, "\(kind) \(seed) in wings of 20 pt", zones: narrowGrass, length: puffSeconds, most: Juice.puffPieces,
                           longest: leaf.length) { PuffField.pieces(kind, seed: seed, zones: narrowGrass, at: $0) }
            }
            checkBurst(c, "wave \(seed) in wings of 20 pt", zones: narrowGrass, length: waveSeconds, most: Juice.wavePieces,
                       longest: leaf.length) { PuffField.wave(seed: seed, zones: narrowGrass, at: $0) }
            guard let narrowSky else { continue }
            checkBurst(c, "breeze \(seed) in a sky of 40 pt", zones: [narrowSky], length: Juice.cardFinished, most: Juice.breezePieces,
                       longest: leaf.length) { PuffField.breeze(seed: seed, zone: narrowSky, seconds: Juice.cardFinished, at: $0) }
        }
        checkMotions(c)
        // Two bursts with different seeds differ, and the four motions of a puff differ from each other.
        let wings = PuffField.grassZones(width: 834, height: 1194, bottomInset: 20)
        c.check(PuffField.pieces(.puff, seed: 1, zones: wings, at: 0.5) != PuffField.pieces(.puff, seed: 2, zones: wings, at: 0.5),
                "Two seeds give two puffs")
        c.equal(Set(PuffKind.allCases.map { PuffField.pieces($0, seed: 1, zones: wings, at: 0.5).map(\.y) }).count, 4,
                "The four motions of a puff differ")
        // The seed moves the pieces and does not only colour them: in every effect two seeds put them at other places.
        c.check(PuffKind.allCases.allSatisfy {
            PuffField.pieces($0, seed: 1, zones: wings, at: 0.5).map(\.x) != PuffField.pieces($0, seed: 5, zones: wings, at: 0.5).map(\.x)
        }, "Two seeds put the pieces of a puff at other places, in each of its four motions")
        c.check(PuffField.wave(seed: 1, zones: wings, at: 1.5).map(\.x) != PuffField.wave(seed: 5, zones: wings, at: 1.5).map(\.x),
                "Two seeds put the pieces of a wave at other places")
        let band = StageZone(minX: 12, maxX: 822, minY: 12, maxY: 150)
        c.check(PuffField.breeze(seed: 1, zone: band, seconds: 4, at: 2).map(\.y) != PuffField.breeze(seed: 5, zone: band, seconds: 4, at: 2).map(\.y),
                "Two seeds put the pieces of a breeze at other places")

        // The pickers: the puff's motion never repeats from one solve to the next, and a rotation is a remainder.
        let order = [0, 1, 2, 3, 1, 0, 3, 2, 0, 2, 1, 3]
        var kinds = Set<PuffKind>()
        var repeats = 0
        for total in 1...10_000 {
            let kind = CelebrationPicker.kind(forSolved: total)
            kinds.insert(kind)
            if kind == CelebrationPicker.kind(forSolved: total + 1) { repeats += 1 }
            if kind.rawValue != order[total % 12] { repeats += 1 }
        }
        c.equal(repeats, 0, "The puff's motion follows its table and never repeats for consecutive totals")
        c.equal(kinds.count, PuffKind.allCases.count, "The puff uses all four motions")
        c.equal(CelebrationPicker.kind(forSolved: 0), .puff, "The puff of a total of 0")
        c.equal(CelebrationPicker.kind(forSolved: -1), .ripple, "A total below zero keeps its place in the table")
        for count in 0..<12 {
            c.equal(CelebrationPicker.rotation(count, of: 3), count % 3, "Rotation of \(count) in 3")
            c.equal(CelebrationPicker.rotation(count, of: 4), count % 4, "Rotation of \(count) in 4")
        }
        c.equal(CelebrationPicker.rotation(-1, of: 3), 2, "A rotation below zero stays inside its cycle")
        c.equal(CelebrationPicker.rotation(5, of: 0), 0, "A cycle without members has only the place 0")

        // Frozen: the launch argument or the unit-test host, each alone and both together.
        let host = ["XCTestConfigurationFilePath": "/tmp/tests.xctestconfiguration"]
        c.check(!GardenStillness.isRequested(arguments: ["Tallhagen"], environment: [:]), "Not frozen without a reason")
        c.check(GardenStillness.isRequested(arguments: ["Tallhagen", "-stillGarden"], environment: [:]), "Frozen by the launch argument")
        c.check(GardenStillness.isRequested(arguments: ["Tallhagen"], environment: host), "Frozen in the unit-test host")
        c.check(GardenStillness.isRequested(arguments: ["Tallhagen", "-stillGarden"], environment: host), "Frozen by both")
        c.check(!GardenStillness.isRequested(arguments: ["Tallhagen", "-stageProbe", "-musicOn", "0"], environment: ["HOME": "/"]),
                "Other arguments and variables do not freeze")

        // The budget: the tiers grow, every effect fits its tier, and what follows a sentence ends in time.
        c.check(Juice.touch < Juice.step && Juice.step < Juice.ten && Juice.ten < Juice.solved
                    && Juice.solved < Juice.cardFinished && Juice.cardFinished < Juice.islandFinished,
                "The tiers of the budget grow from the touch to the finished island")
        c.check(puffSeconds <= Juice.solved && waveSeconds <= Juice.islandFinished, "The puff fits the solved tier and the wave the island's")
        c.equal([Juice.puffPieces, Juice.breezePieces, Juice.wavePieces], [16, 18, 24], "The pieces of the three effects")
        // The voice asks its synthesizer a quarter of a second after the last word, and the gate holds as long
        // again: about half a second. A cell follows its count-along by a sixteenth.
        let idleAfterLastWord = 0.25 + SpeechGate.hold
        c.check(abs(idleAfterLastWord - 0.5) < 1e-9, "The voice is idle half a second after its last word")
        c.check(idleAfterLastWord + Juice.cellAfterCountCap + NumberTones.sixteenth + Juice.cell <= Juice.afterSentenceCap,
                "A count-along with its cell ends within the cap after the sentence")
        c.check(idleAfterLastWord + Juice.countAlongCap <= Juice.afterSentenceCap, "The longest count-along ends within the cap after the sentence")
        c.check(Juice.cellAfterCountCap < Juice.countAlongCap, "A cell is skipped before the count-along reaches its cap")
        c.check(abs(Juice.arrivalLead + Juice.arrivalCap - 1.95) < 1e-9, "An arrival's sentence waits at most 1.95 s")
        c.check(abs(GuidePhrase.cell(.snail, index: 1).writtenLength - Juice.cell) < 0.005, "A cell is as long as the budget says")
        c.check(Juice.cellRing <= Juice.solved, "A cell's ring is shorter than the celebration before it")

        // The budget against the plans: no count-along is longer than its cap, and every note of a strum has
        // begun when the sentence that waits for it takes over.
        var longest = 0.0
        for total in 1...100 {
            for columns in [5, 10] where columns == 10 || total <= 40 {
                for first in 1...total {
                    let segments = first == total ? [total] : [first, total - first]
                    longest = max(longest, TonePlan.countAlong([CountTrack(id: "check", segments: segments)], columns: columns).duration)
                }
            }
        }
        // Counting on from a given number (Finn tallvennen), two frames counted one after the other (Del opp),
        // built bars (tens rods, then the unit bar) and the bud's cards: the other plans a solved task hands over.
        for total in 2...100 {
            for columns in [5, 10] where columns == 10 || total <= 40 {
                for given in 1..<total {
                    let countingOn = CountTrack(id: "check", segments: [given, total - given], startLit: given)
                    let twoFrames = [CountTrack(id: "left", segments: [given]),
                                     CountTrack(id: "right", segments: [total - given], startsOnSecondVoice: true)]
                    longest = max(longest, TonePlan.countAlong([countingOn], columns: columns).duration,
                                  TonePlan.countAlong(twoFrames, columns: columns).duration)
                }
            }
        }
        for total in 1...100 {
            let bars = [Int](repeating: 10, count: total / 10) + (total % 10 > 0 ? [total % 10] : [])
            longest = max(longest, TonePlan.bars(bars, track: "check").duration, TonePlan.budOpened(cards: [total]).duration)
            for first in 1..<max(total, 2) where total <= 20 {
                longest = max(longest, TonePlan.budOpened(cards: [first, total - first]).duration)
            }
        }
        for count in 0...999 {
            longest = max(longest, TonePlan.total(hundreds: count / 100, tens: count / 10 % 10, ones: count % 10).duration)
        }
        for number in 11...9_999 {
            longest = max(longest, TonePlan.blocks(ones: number % 10, tens: number / 10 % 10, hundreds: number / 100 % 10,
                                                   thousands: number / 1_000).duration)
        }
        c.check(longest <= Juice.countAlongCap, "The longest count-along lasts \(longest) s, more than the cap")
        var late = 0
        for base in 0..<100 {
            for count in 1...(100 - base) {
                for plan in [TonePlan.strum(base: base, adding: count), TonePlan.strum(base: base + count, removing: count)] {
                    // The sentence waits a quarter of a second after the strum's last note, at most the cap; tones are
                    // refused a moment before the voice, so the last note must have begun before that.
                    let delay = min(Juice.speechGapCap, plan.span + 0.25)
                    if plan.span > delay - SpeechGate.tonesLead { late += 1 }
                }
            }
        }
        c.equal(late, 0, "Strums whose last note is not under way when the sentence takes over")
    }

    /// The motions as they are described: a puff rises 26 to 38 pt, drifts at most 14 pt, turns at most 200 degrees
    /// and only fades; a sway slides 30 pt along the grass and comes back; a hop makes arcs of 20 pt; a ripple runs
    /// from the screen's edges to the sound capsule; a breeze piece moves from left to right and wobbles 10 pt each
    /// way while the breeze as a whole crosses its band. Sampled sixty times a second for forty seeds; nine checks.
    private static func checkMotions(_ c: LogicChecker) {
        let width = 834.0, height = 1194.0
        let grass = PuffField.grassZones(width: width, height: height, bottomInset: 20)
        guard let sky = PuffField.skyZone(width: width, height: height, cardTop: 330), !grass.isEmpty else {
            c.check(false, "The motions need the zones of an 11-inch screen")
            return
        }
        var puffRise = true, puffDrift = true, puffTurn = true, puffFade = true, swayThere = true, swayBack = true
        var hopArc = true, rippleOrder = true, breezeWay = true
        for seed in UInt64(1)...40 {
            for kind in PuffKind.allCases {
                var first: [PuffPiece?] = Array(repeating: nil, count: Juice.puffPieces)
                var last = first
                var top = [Double](repeating: .infinity, count: Juice.puffPieces)
                var low = [Double](repeating: -.infinity, count: Juice.puffPieces)
                var left = top, right = low, turned = [Double](repeating: 0, count: Juice.puffPieces)
                var began = [Double](repeating: .infinity, count: Juice.puffPieces)
                for frame in 0...72 {
                    let time = Double(frame) / 60
                    for (index, piece) in PuffField.pieces(kind, seed: seed, zones: grass, at: time).enumerated()
                    where piece.alpha > 0 && index < Juice.puffPieces {
                        if first[index] == nil {
                            first[index] = piece
                            began[index] = time
                        }
                        if kind == .puff, let before = last[index], piece.alpha > before.alpha + 1e-9 { puffFade = false }
                        last[index] = piece
                        top[index] = min(top[index], piece.y)
                        low[index] = max(low[index], piece.y)
                        left[index] = min(left[index], piece.x)
                        right[index] = max(right[index], piece.x)
                        turned[index] = max(turned[index], abs(piece.turn - (first[index]?.turn ?? piece.turn)))
                    }
                }
                for index in 0..<Juice.puffPieces {
                    guard let start = first[index], let end = last[index] else { continue }
                    let rise = low[index] - top[index], wander = right[index] - left[index]
                    switch kind {
                    case .puff:
                        // The first sample finds a piece a moment after it set off, so a little of its rise is missed.
                        if rise < 26 * 0.9 || rise > 38 + 1e-6 { puffRise = false }
                        if wander > 14 + 1e-6 { puffDrift = false }
                        if turned[index] > 200 + 1e-6 { puffTurn = false }
                    case .sway:
                        if wander < 25 || wander > 30 + 1e-6 { swayThere = false }
                        if abs(end.x - start.x) > 6 { swayBack = false }
                    case .hop:
                        if rise < 15 || rise > 20 + 1e-6 { hopArc = false }
                    case .ripple:
                        // Of two pieces in one wing, the one much nearer the screen's edge never sets off later.
                        for other in 0..<Juice.puffPieces where other != index {
                            guard let otherStart = first[other], (start.x < width / 2) == (otherStart.x < width / 2) else { continue }
                            let nearerEdge = abs(start.x - width / 2) > abs(otherStart.x - width / 2) + 40
                            if nearerEdge && began[index] > began[other] + 1e-9 { rippleOrder = false }
                        }
                    }
                }
            }
            for seconds in [Juice.cardFinished, Juice.islandFinished] {
                var last: [PuffPiece?] = Array(repeating: nil, count: Juice.breezePieces)
                var top = [Double](repeating: .infinity, count: Juice.breezePieces)
                var low = [Double](repeating: -.infinity, count: Juice.breezePieces)
                var leftmost = Double.infinity, rightmost = -Double.infinity
                for frame in 0...Int(seconds * 60) {
                    for (index, piece) in PuffField.breeze(seed: seed, zone: sky, seconds: seconds, at: Double(frame) / 60).enumerated()
                    where piece.alpha > 0 && index < Juice.breezePieces {
                        if let before = last[index], piece.x < before.x - 1e-9 { breezeWay = false }
                        last[index] = piece
                        top[index] = min(top[index], piece.y)
                        low[index] = max(low[index], piece.y)
                        leftmost = min(leftmost, piece.x)
                        rightmost = max(rightmost, piece.x)
                    }
                }
                for index in 0..<Juice.breezePieces where low[index] - top[index] > 20 + 1e-6 { breezeWay = false }
                if rightmost - leftmost < 0.85 * (sky.maxX - sky.minX) { breezeWay = false }
            }
        }
        c.check(puffRise, "A puff's piece rises 26 to 38 pt")
        c.check(puffDrift, "A puff's piece drifts at most 14 pt sideways")
        c.check(puffTurn, "A puff's piece turns at most 200 degrees")
        c.check(puffFade, "A puff's piece only fades")
        c.check(swayThere, "A sway slides 30 pt along the grass")
        c.check(swayBack, "A sway comes back to where it lay")
        c.check(hopArc, "A hop makes low arcs of 20 pt")
        c.check(rippleOrder, "A ripple runs from the screen's edges to the sound capsule")
        c.check(breezeWay, "A breeze crosses its band from left to right with a wobble of 10 pt")
    }

    /// Samples one effect thirty times a second, from its start to a little past its end, and holds it to the rules
    /// of the stage. Five checks per effect, whatever is found, so the total stays the same from run to run.
    private static func checkBurst(_ c: LogicChecker, _ name: String, zones: [StageZone], length: Double, most: Int,
                                   longest: Double, pieces: (Double) -> [PuffPiece]) {
        var tooMany = false, outside = false, lingering = false, misshapen = false, unsteady = false
        var seen = [Bool](repeating: false, count: most)
        let frames = Int((length + 0.2) * 30)
        for frame in 0...frames + 1 {
            // The last sample is the very instant the effect ends.
            let time = frame <= frames ? Double(frame) / 30 : length
            let burst = pieces(time)
            if burst.count > most { tooMany = true }
            // The same input gives the same output (every fourth sample is drawn twice).
            if frame % 4 == 0, burst != pieces(time) { unsteady = true }
            for index in burst.indices {
                let piece = burst[index]
                guard piece.alpha > 0 else { continue }
                if index < most { seen[index] = true }
                if time <= 0 || time >= length || piece.alpha > 1 { lingering = true }
                var inside = false
                for zone in zones where piece.x >= zone.minX + 8 && piece.x <= zone.maxX - 8
                    && piece.y >= zone.minY + 8 && piece.y <= zone.maxY - 8 {
                    inside = true
                }
                if !inside { outside = true }
                // A piece keeps its shape (one scale) and, at most 8 pt from its centre to its tip, stays inside
                // the zone that holds its centre; a leaf is green and a petal has a petal colour.
                if !(piece.scale > 0) || piece.scale * longest / 2 > 8 || !piece.turn.isFinite
                    || piece.isLeaf != (piece.colour == 4) || !(0...4).contains(piece.colour) {
                    misshapen = true
                }
            }
        }
        c.check(!tooMany, "\(name): more than \(most) pieces")
        c.check(!outside, "\(name): a visible piece is less than 8 pt inside its zones")
        c.check(!lingering, "\(name): a piece is visible outside the effect's \(length) s")
        c.check(!misshapen, "\(name): a piece has no sound scale, turn or colour")
        c.check(!unsteady && !seen.contains(false), "\(name): the effect must be repeatable and show every piece")
    }

    // MARK: The garden and the living map

    /// The bookkeeping behind the home garden and the living map: the count as trees, bushes and flowers, where
    /// the plants stand, every homecoming up to 1,200 solved tasks, every replay of the map played in order, the
    /// place of each island's guide and the new sentences.
    static func checkGardenLedger(_ c: LogicChecker) {
        checkGardenCount(c)
        checkGardenPlotLayout(c)
        checkHomecomingScripts(c)
        checkHomecomingExamples(c)
        checkMapReplayScripts(c)
        checkMapStops(c)
        checkGardenCopy(c)
    }

    // MARK: The garden and the living map: the count

    private static func checkGardenCount(_ c: LogicChecker) {
        c.equal(GardenCount.maximum, 999, "The garden shows at most 999 plants' worth")
        for solved in -5...1_200 {
            let count = GardenCount(solved: solved)
            let shown = min(max(solved, 0), 999)
            c.equal(count.hundreds * 100 + count.tens * 10 + count.ones, shown, "Garden digits of \(solved) recompose")
            c.check((0...9).contains(count.hundreds) && (0...9).contains(count.tens) && (0...9).contains(count.ones),
                    "Garden digits of \(solved) are digits")
            c.equal(count.plants, count.hundreds + count.tens + count.ones, "Plants drawn for \(solved)")
        }
        c.equal(GardenCount(solved: 347), GardenCount(solved: 347), "Equal counts are equal")
        c.check(GardenCount(solved: 347) != GardenCount(solved: 348), "Different counts differ")
        c.equal(GardenCount(solved: 0).plants, 0, "An empty garden has no plant")
        c.equal(GardenCount(solved: 999).plants, 27, "A full garden has twenty-seven plants")
        c.equal(GardenCount(solved: Int.max), GardenCount(solved: 999), "A huge count shows the full garden")
        c.equal(GardenCount(solved: Int.min), GardenCount(solved: 0), "A negative count shows the empty garden")
    }

    // MARK: The garden and the living map: the picture's layout

    /// The table of the garden picture, kept here as the check's own figures: `GardenPlotLayout` hands out only the
    /// base points, while the plant sizes belong to the drawing.
    private struct GardenBedFigures {
        let bed: GardenPlotLayout.Bed
        let left: Double, pitch: Double, back: Double, front: Double
        let plantWidth: Double, plantHeight: Double
        let plateX: Double

        var minX: Double { left }
        var maxX: Double { left + 5 * pitch }
        var minY: Double { back - plantHeight }
        var maxY: Double { front }

        static let all = [
            GardenBedFigures(bed: .trees, left: 5, pitch: 19, back: 112, front: 140, plantWidth: 18, plantHeight: 38, plateX: 52.5),
            GardenBedFigures(bed: .bushes, left: 106, pitch: 19, back: 116, front: 140, plantWidth: 18, plantHeight: 15, plateX: 153.5),
            GardenBedFigures(bed: .flowers, left: 207, pitch: 15.2, back: 118, front: 140, plantWidth: 14, plantHeight: 15, plateX: 245),
        ]
    }

    private static func checkGardenPlotLayout(_ c: LogicChecker) {
        c.equal(GardenPlotLayout.width, 288, "Plot width")
        c.equal(GardenPlotLayout.height, 164, "Plot height")
        c.equal(GardenPlotLayout.Bed.allCases, [.trees, .bushes, .flowers], "The beds stand in the order of the digits")
        let beds = GardenBedFigures.all
        let tolerance = 1e-9
        for figures in beds {
            for index in 0..<10 {
                let base = GardenPlotLayout.base(figures.bed, index: index)
                let column = Double(index % 5)
                c.check(abs(base.x - (figures.left + figures.pitch * (column + 0.5))) < tolerance,
                        "\(figures.bed) plant \(index) stands in column \(index % 5)")
                c.equal(base.y, index < 5 ? figures.back : figures.front,
                        "\(figures.bed) plant \(index) stands in the \(index < 5 ? "back" : "front") row")
                let minX = base.x - figures.plantWidth / 2, maxX = base.x + figures.plantWidth / 2
                let minY = base.y - figures.plantHeight, maxY = base.y
                c.check(minX >= 0 && maxX <= GardenPlotLayout.width && minY >= 0 && maxY <= GardenPlotLayout.height,
                        "\(figures.bed) plant \(index) lies inside the picture")
                c.check(minX >= figures.minX - tolerance && maxX <= figures.maxX + tolerance
                            && minY >= figures.minY - tolerance && maxY <= figures.maxY + tolerance,
                        "\(figures.bed) plant \(index) lies inside its bed")
                if index % 5 > 0 {
                    let neighbour = GardenPlotLayout.base(figures.bed, index: index - 1)
                    c.check(base.x - neighbour.x >= figures.plantWidth,
                            "\(figures.bed) plants \(index - 1) and \(index) do not overlap")
                }
            }
            c.equal(GardenPlotLayout.base(figures.bed, index: -3).x, GardenPlotLayout.base(figures.bed, index: 0).x,
                    "An index below the bed is held at its first place")
            c.equal(GardenPlotLayout.base(figures.bed, index: 12).x, GardenPlotLayout.base(figures.bed, index: 9).x,
                    "An index above the bed is held at its last place")

            // The digit plate: 22 x 16 pt, centred under its bed, inside the picture and below every plant.
            let plate = GardenPlotLayout.plate(figures.bed)
            c.check(abs(plate.x - figures.plateX) < tolerance, "\(figures.bed) plate stands under the middle of its bed")
            c.equal(plate.y, 153, "\(figures.bed) plate height")
            c.check(plate.x - 11 >= figures.minX && plate.x + 11 <= figures.maxX, "\(figures.bed) plate is no wider than its bed")
            c.check(plate.y - 8 > figures.front && plate.y + 8 <= GardenPlotLayout.height,
                    "\(figures.bed) plate lies under the front row and inside the picture")
        }
        for (left, right) in zip(beds, beds.dropFirst()) {
            c.check(left.maxX < right.minX, "The \(left.bed) bed ends before the \(right.bed) bed begins")
        }
        c.check(beds[0].minX >= 0 && beds[2].maxX <= GardenPlotLayout.width, "The beds lie inside the picture")
    }

    // MARK: The garden and the living map: the homecoming

    /// The units a plan sounds, counted from its events by the rule of the count notes: one per place note, ten
    /// per ten note, a hundred per hundred chord; a marker closes what was already counted and adds nothing.
    private static func gardenUnits(of plan: TonePlan) -> Int {
        var units = 0
        for step in plan.steps {
            for event in step.events {
                switch event.sound {
                case .unit: units += 1
                case .ten(let marker): units += marker ? 0 : 10
                case .hundred(let marker): units += marker ? 0 : 100
                case .thousand(let marker): units += marker ? 0 : 1_000
                case .bell: break
                }
            }
        }
        return units
    }

    private static func gardenValue(_ count: GardenCount) -> Int {
        count.hundreds * 100 + count.tens * 10 + count.ones
    }

    private static func checkHomecomingScripts(_ c: LogicChecker) {
        let lead = Juice.arrivalLead
        let eighth = NumberTones.eighth
        let tolerance = 1e-9
        var longest = 0.0
        var longestDelay = 0.0
        for old in 0...1_200 {
            for gain in 1...130 {
                let new = old + gain
                let from = min(old, 999), to = min(new, 999)
                let label = "Homecoming \(old) to \(new)"
                guard let script = HomecomingScript.make(from: old, to: new) else {
                    c.check(to == from, "\(label): a garden that grows needs a script")
                    continue
                }
                let grown = to - from
                c.check(grown > 0, "\(label): a full garden has nothing to replay")
                c.equal(script.from, from, "\(label): where it starts")
                c.equal(script.to, to, "\(label): where it ends")

                // The steps: none before the lead, an eighth apart or more, and together exactly what grew.
                var units = 0
                var running = from
                var previousStart = -Double.infinity
                var stepsInOrder = true
                var bundlesInPlace = true
                var bundledTen = false, bundledHundred = false
                var awaitsTen = false, awaitsHundred = false
                var paceHolds = true
                for step in script.steps {
                    if step.start < lead - tolerance || step.length <= 0 { stepsInOrder = false }
                    if step.start - previousStart < eighth - tolerance { stepsInOrder = false }
                    previousStart = step.start
                    // A bundle stands exactly where a bed has just filled up, and nowhere else.
                    if awaitsTen != (step.kind == .bundleTen) { bundlesInPlace = false }
                    if !awaitsTen, awaitsHundred != (step.kind == .bundleHundred) { bundlesInPlace = false }
                    switch step.kind {
                    case .sprout(let count):
                        if !(1...5).contains(count) { stepsInOrder = false }
                        // Up to five new tasks come one flower per step; more come by the rows of the bed: a step
                        // begins where the homecoming began or at a multiple of five, and ends at the next one or
                        // at the new count.
                        if grown <= 5 {
                            if count != 1 { paceHolds = false }
                        } else if !(running == from || running % 5 == 0) || !((running + count) % 5 == 0 || running + count == to) {
                            paceHolds = false
                        }
                        units += count
                        running += count
                        awaitsTen = running % 10 == 0
                        awaitsHundred = false
                    case .bundleTen:
                        bundledTen = true
                        awaitsTen = false
                        awaitsHundred = running % 100 == 0
                        if abs(step.length - 2 * eighth) > tolerance { stepsInOrder = false }
                    case .bushes(let count):
                        if !(1...5).contains(count) || running % 10 != 0 { stepsInOrder = false }
                        units += 10 * count
                        running += 10 * count
                        awaitsHundred = running % 100 == 0
                    case .bundleHundred:
                        bundledHundred = true
                        awaitsHundred = false
                    case .settle:
                        if script.steps.count != 1 || grown <= 60 || abs(step.length - 0.8) > tolerance { stepsInOrder = false }
                        units += grown
                        running += grown
                    }
                }
                if awaitsTen || awaitsHundred { bundlesInPlace = false }
                c.check(stepsInOrder && !script.steps.isEmpty, "\(label): steps start after the lead, an eighth apart or more")
                c.equal(units, grown, "\(label): the steps add up to what grew")
                c.check(bundlesInPlace, "\(label): a bundle exactly when a bed has filled up")
                c.check(paceHolds, "\(label): one flower per step up to five new tasks, rows of five beyond")
                let settles = script.steps.first?.kind == .settle
                if grown <= 15 {
                    c.equal(script.steps.filter { $0.kind == .bundleTen }.count, to / 10 - from / 10,
                            "\(label): one bundle for every ten the flowers pass")
                } else {
                    c.equal(script.steps.filter { $0.kind == .bundleTen }.count, !settles && from % 10 != 0 ? 1 : 0,
                            "\(label): only the ten that was begun is bundled from flowers")
                }
                c.equal(settles, grown > 60, "\(label): more than sixty settle in one step")

                // The picture: the old count until the lead is over, never less than before, the new count at the end.
                c.equal(script.count(at: 0), GardenCount(solved: old), "\(label): the old count at the start")
                c.equal(script.count(at: lead - 0.001), GardenCount(solved: old), "\(label): the old count until the lead is over")
                var shown = gardenValue(script.count(at: 0))
                var neverLess = true
                var digitsFit = true
                // What stands in the three beds, kept by the check itself: every step changes the beds at its start,
                // except a bundle of ten, which leaves the ten flowers standing until the middle of its step.
                var beds = [from / 100, from / 10 % 10, from % 10]
                var platesFollow = true
                for step in script.steps {
                    var early = beds
                    switch step.kind {
                    case .sprout(let count):
                        beds[2] += count
                        early = beds
                    case .bundleTen:
                        beds[2] -= 10
                        beds[1] += 1
                    case .bushes(let count):
                        beds[1] += count
                        early = beds
                    case .bundleHundred:
                        beds[1] -= 10
                        beds[0] += 1
                        early = beds
                    case .settle:
                        beds = [to / 100, to / 10 % 10, to % 10]
                        early = beds
                    }
                    let moments = [(step.start, early), (step.start + step.length / 2 - 0.001, early),
                                   (step.start + step.length / 2, beds), (step.start + step.length - 0.001, beds)]
                    for (moment, expected) in moments {
                        let count = script.count(at: moment)
                        let value = gardenValue(count)
                        if value < shown { neverLess = false }
                        shown = value
                        // A bed holds ten plants at the most, and only until they are bundled.
                        if !(0...9).contains(count.hundreds) || !(0...10).contains(count.tens) || !(0...10).contains(count.ones) {
                            digitsFit = false
                        }
                        if [count.hundreds, count.tens, count.ones] != expected { platesFollow = false }
                    }
                }
                c.check(neverLess, "\(label): the picture never shows less than before")
                c.check(digitsFit, "\(label): no bed ever holds more than ten plants")
                c.check(platesFollow, "\(label): at every moment the picture and its digits show the plants that stand in the beds")
                c.equal(script.count(at: script.duration), GardenCount(solved: new), "\(label): the new count at the end")
                c.equal(script.count(at: script.duration + 10), GardenCount(solved: new), "\(label): the new count afterwards")

                // The sounds: none before the lead, the first one at the lead, and as many units as grew.
                var firstOnset = Double.infinity, lastOnset = -Double.infinity
                var soundsInSteps = true
                for step in script.plan.steps {
                    for event in step.events {
                        firstOnset = min(firstOnset, event.offset)
                        lastOnset = max(lastOnset, event.offset)
                        let inside = script.steps.contains { event.offset >= $0.start - tolerance && event.offset < $0.start + $0.length }
                        if !inside || event.gain != 1 { soundsInSteps = false }
                    }
                }
                // Step by step: a row's flowers as a run of their place notes with the last one ringing, a bush as a
                // ten of its own, the ten note as the flowers gather and the hundred chord with the tree. (What a
                // settling step sounds is written out in the examples.)
                var soundsInPlace = script.plan.steps.count == script.steps.count
                var planted = from
                for (step, sounds) in zip(script.steps, script.plan.steps) {
                    var expected: [(offset: Double, sound: ToneSound)] = []
                    switch step.kind {
                    case .sprout(let count):
                        let gap = count > 1 ? min(0.06, 0.25 / Double(count)) : 0
                        for index in 0..<count {
                            let note = ToneSound.unit(tone: NumberTones.tone(ofDot: planted + index), second: false, short: index < count - 1)
                            expected.append((offset: step.start + Double(index) * gap, sound: note))
                        }
                        planted += count
                    case .bundleTen:
                        expected.append((offset: step.start + eighth, sound: .ten(marker: true)))
                    case .bushes(let count):
                        for index in 0..<count {
                            expected.append((offset: step.start + Double(index) * 0.068, sound: .ten(marker: false)))
                        }
                        planted += 10 * count
                    case .bundleHundred:
                        expected.append((offset: step.start, sound: .hundred(marker: true)))
                    case .settle:
                        continue
                    }
                    if abs(sounds.offset - step.start) > tolerance || sounds.events.count != expected.count
                        || !zip(sounds.events, expected).allSatisfy({ abs($0.offset - $1.offset) < tolerance && $0.sound == $1.sound }) {
                        soundsInPlace = false
                    }
                }
                c.check(soundsInPlace, "\(label): every step sounds what it shows, at its own time")
                c.check(script.plan.eventCount <= 40, "\(label): the plan is small enough to be mixed at once, not \(script.plan.eventCount) notes")
                c.check(abs(firstOnset - lead) < tolerance, "\(label): the first sound comes at the end of the lead, not before")
                c.check(soundsInSteps, "\(label): every sound starts inside a step")
                c.equal(gardenUnits(of: script.plan), grown, "\(label): as many units are sounded as grew")
                c.equal(script.plan.visualUnits, grown, "\(label): the plan shows as many units as grew")
                c.equal(script.plan.soundedUnits, script.plan.visualUnits, "\(label): the plan counts what it sounds as what is shown")
                c.check(script.plan.tracks.isEmpty && !script.plan.isStep, "\(label): the plan lights no frame and is no step note")

                // Length, the wait before a sentence, and the sentence.
                c.check(script.duration <= lead + 3.41, "\(label): at most 3.41 s after the lead, not \(script.duration - lead)")
                c.check(abs(script.duration - (script.steps.last.map { $0.start + $0.length } ?? 0)) < tolerance,
                        "\(label): the duration is the end of the last step")
                let delay = script.narrationDelay
                c.check(delay >= lead && delay <= lead + Juice.arrivalCap + tolerance,
                        "\(label): a sentence waits between the lead and the cap, not \(delay)")
                c.check(abs(delay - (lead + min(Juice.arrivalCap, lastOnset - lead + 0.25))) < tolerance,
                        "\(label): a sentence waits a quarter of a second after the last note")
                c.equal(script.spokenLine, bundledHundred ? GameCopy.bundleHundred : (bundledTen ? GameCopy.bundleTen : nil),
                        "\(label): the sentence names the largest bundle")
                longest = max(longest, script.duration - lead)
                longestDelay = max(longestDelay, delay)
            }
            // Nothing is replayed for an unchanged or a lower count.
            c.check(HomecomingScript.make(from: old, to: old) == nil, "No homecoming from \(old) to itself")
            c.check(HomecomingScript.make(from: old, to: old / 2 - 1) == nil, "No homecoming from \(old) down to \(old / 2 - 1)")
            c.check(HomecomingScript.make(from: old, to: old - 1) == nil, "No homecoming from \(old) down by one")
            c.check(HomecomingScript.make(from: old, to: 0) == nil, "No homecoming after a reset from \(old) to 0")
        }
        c.check(abs(longest - 9 * eighth) < tolerance, "The longest homecoming takes nine eighths, not \(longest) s")
        c.check(abs(longestDelay - 1.95) < tolerance, "The longest wait before a sentence is 1.95 s, not \(longestDelay)")
        c.check(abs(Juice.arrivalLead + Juice.arrivalCap - 1.95) < tolerance, "Lead and cap together are 1.95 s")
    }

    private static func homecomingKinds(_ old: Int, _ new: Int) -> [HomecomingStep.Kind] {
        HomecomingScript.make(from: old, to: new)?.steps.map(\.kind) ?? []
    }

    private static func homecomingSounds(_ old: Int, _ new: Int) -> [ToneSound] {
        (HomecomingScript.make(from: old, to: new)?.plan.steps.flatMap(\.events) ?? []).sorted { $0.offset < $1.offset }.map(\.sound)
    }

    /// Scripts written out by hand, one for every pace and every kind of bundle.
    private static func checkHomecomingExamples(_ c: LogicChecker) {
        let lead = Juice.arrivalLead
        let eighth = NumberTones.eighth
        let tolerance = 1e-9
        func note(_ place: Int, short: Bool = false) -> ToneSound {
            .unit(tone: 9 + place, second: false, short: short)
        }

        // One flower per eighth, each with the note of its place in the bed.
        c.equal(homecomingKinds(0, 1), [.sprout(count: 1)], "One new task is one flower")
        c.equal(homecomingSounds(0, 1), [note(1)], "The first flower sounds the first place")
        c.equal(homecomingKinds(27, 31), [.sprout(count: 1), .sprout(count: 1), .sprout(count: 1), .bundleTen, .sprout(count: 1)],
                "Four new tasks across a ten")
        c.equal(homecomingSounds(27, 31), [note(8), note(9), note(10), .ten(marker: true), note(1)],
                "Flowers 8, 9 and 10, the ten note, then the first flower of the next ten")
        if let script = HomecomingScript.make(from: 27, to: 31) {
            c.equal(script.steps.map { ($0.start - lead) / eighth }.map { Int($0.rounded()) }, [0, 1, 2, 3, 5],
                    "A bundle takes two eighths, every other step one")
            c.equal(script.count(at: lead + 2.5 * eighth).ones, 10, "Ten flowers stand before they are bundled")
            c.equal(script.count(at: lead + 2.5 * eighth).tens, 2, "No bush before the bundle")
            c.equal(script.count(at: lead + 3.5 * eighth).ones, 10, "Ten flowers still stand under the outline")
            c.equal(script.count(at: lead + 4.01 * eighth), GardenCount(solved: 30), "The bush stands when the ten note has sounded")
            c.equal(script.count(at: lead + 5.5 * eighth), GardenCount(solved: 31), "Then the next flower")
            c.equal(script.spokenLine, "Ti blomster ble én busk.", "A bundled ten is named")
            c.check(abs(script.duration - (lead + 6 * eighth)) < tolerance, "Six eighths after the lead")
            let onsets = script.plan.steps.flatMap(\.events).map { ($0.offset - lead) / eighth }
            c.check(zip(onsets, [0.0, 1, 2, 4, 5]).allSatisfy { abs($0 - $1) < 1e-6 },
                    "The ten note sounds as the flowers gather, an eighth into the bundle")
            c.check(abs(script.narrationDelay - (lead + Juice.arrivalCap)) < tolerance,
                    "The sentence waits no longer than the cap: the last flower comes up under the voice")
        } else {
            c.check(false, "27 to 31 needs a script")
        }
        c.equal(homecomingKinds(27, 28), [.sprout(count: 1)], "One flower, no bundle")
        c.equal(HomecomingScript.make(from: 27, to: 28)?.spokenLine, nil, "Nothing is said when nothing was bundled")
        c.equal(HomecomingScript.make(from: 27, to: 28)?.narrationDelay, lead + 0.25, "The shortest wait")
        c.check(abs((HomecomingScript.make(from: 28, to: 30)?.narrationDelay ?? 0) - (lead + 3 * eighth + 0.25)) < tolerance,
                "The sentence follows the ten note by a quarter of a second")

        // By rows of five: a row's notes are a run whose last note rings.
        c.equal(homecomingKinds(27, 34), [.sprout(count: 3), .bundleTen, .sprout(count: 4)], "Seven new tasks come by rows")
        c.equal(homecomingSounds(27, 34),
                [note(8, short: true), note(9, short: true), note(10), .ten(marker: true),
                 note(1, short: true), note(2, short: true), note(3, short: true), note(4)],
                "The notes of 27 to 34")
        c.equal(homecomingKinds(3, 18), [.sprout(count: 2), .sprout(count: 5), .bundleTen, .sprout(count: 5), .sprout(count: 3)],
                "Fifteen new tasks: rows end on multiples of five")
        if let script = HomecomingScript.make(from: 0, to: 15), let row = script.plan.steps.first {
            let gaps = zip(row.events.dropFirst(), row.events).map { $0.offset - $1.offset }
            c.check(gaps.count == 4 && gaps.allSatisfy { abs($0 - 0.05) < tolerance }, "Five notes of a row are 0.05 s apart")
        } else {
            c.check(false, "0 to 15 needs a script")
        }
        if let script = HomecomingScript.make(from: 0, to: 7), let row = script.plan.steps.last {
            c.check(row.events.count == 2 && abs(row.events[1].offset - row.events[0].offset - 0.06) < tolerance,
                    "Two notes of a row are 0.06 s apart")
        } else {
            c.check(false, "0 to 7 needs a script")
        }

        // Up to sixty: finish the ten, whole bushes in rows of five, then the flowers that are left.
        c.equal(homecomingKinds(27, 87),
                [.sprout(count: 3), .bundleTen, .bushes(count: 2), .bushes(count: 3), .sprout(count: 5), .sprout(count: 2)],
                "Sixty new tasks from 27")
        c.equal(homecomingSounds(27, 87).filter { $0 == .ten(marker: false) }.count, 5, "Five bushes sound five tens")
        c.equal(homecomingKinds(20, 40), [.bushes(count: 2)], "Whole tens arrive as bushes")
        c.equal(HomecomingScript.make(from: 20, to: 40)?.spokenLine, nil, "Bushes that arrive whole were not bundled in front of the child")
        if let script = HomecomingScript.make(from: 50, to: 100), let bushes = script.plan.steps.first {
            c.equal(script.steps.map(\.kind), [.bushes(count: 5), .bundleHundred], "Five bushes fill the bed and become a tree")
            let gaps = zip(bushes.events.dropFirst(), bushes.events).map { $0.offset - $1.offset }
            c.check(gaps.count == 4 && gaps.allSatisfy { abs($0 - 0.068) < tolerance }, "Ten notes of arriving bushes are 0.068 s apart")
            c.equal(script.spokenLine, "Ti busker ble ett tre.", "A bundled hundred is named")
            c.equal(script.count(at: lead + 0.5 * eighth).tens, 10, "Ten bushes stand before they become a tree")
            c.equal(script.count(at: lead + 1.5 * eighth), GardenCount(solved: 100), "The tree stands with the hundred chord")
        } else {
            c.check(false, "50 to 100 needs a script")
        }
        c.equal(homecomingKinds(95, 103),
                [.sprout(count: 5), .bundleTen, .bundleHundred, .sprout(count: 3)], "Across a hundred by rows")
        c.equal(homecomingSounds(95, 103),
                [note(6, short: true), note(7, short: true), note(8, short: true), note(9, short: true), note(10),
                 .ten(marker: true), .hundred(marker: true), note(1, short: true), note(2, short: true), note(3)],
                "The notes across a hundred")
        c.equal(HomecomingScript.make(from: 95, to: 103)?.spokenLine, "Ti busker ble ett tre.", "The larger bundle is the one that is named")
        c.equal(homecomingKinds(99, 100), [.sprout(count: 1), .bundleTen, .bundleHundred], "The hundredth task")

        // More than sixty: one settling step that sounds the gain from its largest place down.
        c.equal(homecomingKinds(12, 87), [.settle], "Seventy-five new tasks settle")
        c.equal(homecomingSounds(12, 87),
                [ToneSound](repeating: .ten(marker: false), count: 7)
                    + [note(1, short: true), note(2, short: true), note(3, short: true), note(4, short: true), note(5)],
                "Seventy-five is heard as seven tens and five ones")
        c.equal(homecomingSounds(0, 130), [.hundred(marker: false)] + [ToneSound](repeating: .ten(marker: false), count: 3),
                "A hundred and thirty is heard as one hundred and three tens")
        c.equal(HomecomingScript.make(from: 12, to: 87)?.spokenLine, nil, "A settling garden bundled nothing in front of the child")
        if let script = HomecomingScript.make(from: 0, to: 999) {
            let events = script.plan.steps.flatMap(\.events)
            c.equal(events.count, 27, "The fullest gain sounds twenty-seven notes")
            c.check((events.map(\.offset).max() ?? 0) <= lead + 0.6 + tolerance, "A settling step's notes start within 0.6 s")
            c.check(abs(script.duration - (lead + 0.8)) < tolerance, "A settling step takes 0.8 s")
            c.equal(script.count(at: lead - 0.01), GardenCount(solved: 0), "The old picture until the step")
            c.equal(script.count(at: lead), GardenCount(solved: 999), "The new picture from the step on")
        } else {
            c.check(false, "0 to 999 needs a script")
        }

        // The full garden.
        c.equal(homecomingKinds(996, 1_005), [.sprout(count: 1), .sprout(count: 1), .sprout(count: 1)], "Growth stops at 999")
        c.check(HomecomingScript.make(from: 999, to: 1_000) == nil, "A full garden does not grow")
        c.check(HomecomingScript.make(from: 1_100, to: 1_150) == nil, "Above the garden's room nothing is replayed")
        c.check(HomecomingScript.make(from: -3, to: 0) == nil, "A negative count is an empty garden")
        c.equal(homecomingKinds(-3, 2), [.sprout(count: 1), .sprout(count: 1)], "A negative count starts from the empty garden")
        c.equal(HomecomingScript.make(from: 27, to: 34), HomecomingScript.make(from: 27, to: 34), "The same counts give the same script")
    }

    // MARK: The garden and the living map: the map's replay

    private static func checkMapReplayScripts(_ c: LogicChecker) {
        let map = IslandMap.standard
        let nodes = map.nodes
        let lead = Juice.arrivalLead
        let tolerance = 1e-9
        var progress = MapProgress()
        c.check(MapReplayScript.make(from: progress, to: progress, in: map) == nil, "Nothing gained on an untouched map")

        for (index, node) in nodes.enumerated() {
            let island = map.island(containing: node)
            let isLastOfIsland = island?.nodes.last == node
            let follower = index + 1 < nodes.count ? nodes[index + 1] : nil
            for stars in 1...3 {
                var after = progress
                after.record(stars: stars, for: node)
                let label = "Replay of stone \(node.number) with \(stars) stars"
                guard let script = MapReplayScript.make(from: progress, to: after, in: map) else {
                    c.check(false, "\(label): a first result must be replayed")
                    continue
                }
                // The stars: as many flights as stars gained, an eighth apart, none before the lead.
                c.equal(script.flights.count, stars, "\(label): one flight per star")
                c.check(script.flights.allSatisfy { $0.nodeID == node.id }, "\(label): the stars leave their own stone")
                c.check(script.flights.enumerated().allSatisfy { flight in
                    abs(flight.element.launch - (lead + 0.05 + 0.34 * Double(flight.offset))) < tolerance
                        && abs(flight.element.landing - flight.element.launch - 0.40) < tolerance
                }, "\(label): flights start 0.05 s after the lead, 0.34 s apart, and take 0.40 s")
                let starsEnd = lead + 0.05 + 0.34 * Double(stars - 1) + 0.40

                // The padlock, the name and the guide's trick: exactly when the next stone became open.
                c.equal(script.unlockedNodeID, follower?.id, "\(label): the next stone opens")
                c.equal(script.unlockAt != nil, follower != nil, "\(label): a padlock exactly with an opened stone")
                c.equal(script.nameAt != nil, follower != nil, "\(label): a name exactly with an opened stone")
                c.equal(script.trickAt != nil, follower != nil, "\(label): a trick exactly with an opened stone")
                c.equal(script.trickIslandID, follower.flatMap { map.island(containing: $0)?.id },
                        "\(label): the guide of the opened stone's island does the trick")
                if let unlockAt = script.unlockAt, let nameAt = script.nameAt, let trickAt = script.trickAt {
                    c.check(abs(unlockAt - (starsEnd + 0.17)) < tolerance, "\(label): the padlock follows the last star by 0.17 s")
                    c.check(nameAt <= lead + Juice.arrivalCap + tolerance && nameAt <= unlockAt + tolerance && nameAt >= lead,
                            "\(label): the stone is named with the padlock, never later than 1.95 s")
                    c.check(abs(nameAt - min(unlockAt, lead + Juice.arrivalCap)) < tolerance,
                            "\(label): the stone is named as its padlock opens, not at \(nameAt)")
                    c.check(abs(trickAt - (unlockAt + 0.17)) < tolerance, "\(label): the trick follows the padlock by 0.17 s")
                }

                // The bloom: exactly on an island's last stone.
                c.equal(script.bloomIslandID, isLastOfIsland ? island?.id : nil, "\(label): a bloom exactly on an island's last stone")
                c.equal(script.bloomAt != nil, isLastOfIsland, "\(label): a bloom time exactly with a bloom")
                if let bloomAt = script.bloomAt {
                    c.check(abs(bloomAt - (starsEnd + 0.17)) < tolerance, "\(label): the bloom follows the last star by 0.17 s")
                }

                // Nothing before the lead; the whole replay inside its tier.
                let times = script.flights.map(\.launch) + [script.unlockAt, script.nameAt, script.trickAt, script.bloomAt].compactMap { $0 }
                c.check(times.allSatisfy { $0 >= lead }, "\(label): nothing starts before the lead")
                let expected = isLastOfIsland ? starsEnd + 0.17 + 3.0 : (follower != nil ? starsEnd + 0.17 + 0.60 : starsEnd)
                c.check(abs(script.duration - expected) < tolerance, "\(label): lasts \(expected) s, not \(script.duration)")
                c.check(script.duration <= Juice.islandFinished, "\(label): at most 5.0 s")
                c.check(times.allSatisfy { $0 <= script.duration } && script.flights.allSatisfy { $0.landing <= script.duration + tolerance },
                        "\(label): every part starts inside the replay")

                // A replayed stone: only a better result is replayed, without a padlock and without a second bloom.
                for again in 1...3 {
                    var replayed = after
                    replayed.record(stars: again, for: node)
                    let better = MapReplayScript.make(from: after, to: replayed, in: map)
                    if again > stars {
                        c.equal(better?.flights.count, again - stars, "\(label), then \(again): only the new stars fly")
                        c.check(better?.unlockedNodeID == nil && better?.unlockAt == nil && better?.nameAt == nil
                                    && better?.trickIslandID == nil && better?.trickAt == nil,
                                "\(label), then \(again): the next stone was open already")
                        c.check(better?.bloomIslandID == nil && better?.bloomAt == nil,
                                "\(label), then \(again): an island blooms once")
                        let lastLanding = lead + 0.05 + 0.34 * Double(again - stars - 1) + 0.40
                        c.check(abs((better?.duration ?? 0) - lastLanding) < tolerance,
                                "\(label), then \(again): the replay ends when the last new star has landed")
                    } else {
                        c.check(better == nil, "\(label), then \(again): nothing for a result that is no better")
                    }
                }
                // Nothing after a reset, whether everything or one stone was taken away.
                c.check(MapReplayScript.make(from: after, to: MapProgress(), in: map) == nil, "\(label): nothing after a reset")
                c.check(MapReplayScript.make(from: after, to: progress, in: map) == nil, "\(label): nothing when stars were taken away")
            }
            progress.record(stars: index % 3 + 1, for: node)
            c.check(MapReplayScript.make(from: progress, to: progress, in: map) == nil, "Nothing new after stone \(node.number)")
        }
        c.equal(progress.nextNode(in: map), nil, "The walk finished the map")

        // Everything is finished: a better result still sends its stars home, and nothing opens or blooms again.
        for node in nodes where progress.stars(for: node) < 3 {
            var better = progress
            better.record(stars: 3, for: node)
            let script = MapReplayScript.make(from: progress, to: better, in: map)
            c.equal(script?.flights.count, 3 - progress.stars(for: node), "On the finished map stone \(node.number) sends its new stars")
            c.check(script?.unlockedNodeID == nil && script?.nameAt == nil && script?.trickIslandID == nil && script?.bloomIslandID == nil,
                    "On the finished map nothing opens and nothing blooms after stone \(node.number)")
        }

        // The printed lengths: 2.35 s for a stone with three stars, 4.75 s when it finishes its island.
        var one = MapProgress()
        one.record(stars: 3, for: nodes[0])
        c.check(abs((MapReplayScript.make(from: MapProgress(), to: one, in: map)?.duration ?? 0) - 2.35) < tolerance,
                "Three stars and a padlock take 2.35 s")
        var island = MapProgress()
        for node in nodes.prefix(3) { island.record(stars: 2, for: node) }
        var finished = island
        finished.record(stars: 3, for: nodes[3])
        let bloom = MapReplayScript.make(from: island, to: finished, in: map)
        c.check(abs((bloom?.duration ?? 0) - 4.75) < tolerance, "A finished island takes 4.75 s")
        c.equal(bloom?.bloomIslandID, "bars", "The first island blooms")
        c.equal(bloom?.unlockedNodeID, "build-20", "Its last stone opens the next island")
        c.equal(bloom?.trickIslandID, "twenty", "The next island's guide does the trick")

        // Stars gained on two stones (another window played): one stone's stars fly, the furthest along the path.
        var two = one
        two.record(stars: 2, for: nodes[1])
        let both = MapReplayScript.make(from: MapProgress(), to: two, in: map)
        c.equal(both?.flights.map(\.nodeID), ["bars-split-6", "bars-split-6"], "Only the further stone's stars fly")
        c.equal(both?.unlockedNodeID, "bars-build-10", "The stone that is next now is the one that opens")
        // Stars taken from one stone while another gained: the map was reset and played again elsewhere before this
        // map was seen again. Nothing is replayed after a reset.
        var beforeReset = MapProgress()
        beforeReset.record(stars: 1, for: nodes[0])
        beforeReset.record(stars: 2, for: nodes[1])
        c.check(MapReplayScript.make(from: beforeReset, to: one, in: map) == nil, "A reset is not replayed, even when a stone gained stars since")
        // Stars for a stone that the map does not hold change nothing.
        c.check(MapReplayScript.make(from: MapProgress(), to: MapProgress(serialized: "unknown=3"), in: map) == nil,
                "Unknown stones are not replayed")
    }

    // MARK: The garden and the living map: where the guide stands

    private static func checkMapStops(_ c: LogicChecker) {
        let map = IslandMap.standard
        let nodes = map.nodes
        c.equal(MapStops.islandHeight, 340, "Island height")
        c.equal(MapStops.spanFraction, 0.58, "Share of the width the stones span")
        c.equal(MapStops.wave, [16, -28, 14, -24], "The wave of the stones")
        c.equal(MapStops.stoneDiameter, 68, "Stone size")
        c.equal(MapStops.glyphDiameter, 30, "Glyph size")
        c.equal(MapStops.guideSize, 46, "Guide size at a stone")
        c.equal(MapStops.guideLift, 62, "The guide stands 62 pt above its stone")
        c.equal(MapStops.guideShift, 4, "The guide stands 4 pt right of its stone")

        // The guide's stop: the island's first open, incomplete stone, for every progress reached in order.
        var progress = MapProgress()
        for done in 0...nodes.count {
            for island in map.islands {
                var expected: Int?
                for (index, node) in island.nodes.enumerated() where expected == nil {
                    if progress.isUnlocked(node, in: map) && !progress.isCompleted(node) { expected = index }
                }
                let stop = MapStops.guideStop(for: island, progress: progress, in: map)
                c.equal(stop, expected, "Guide stop on \(island.title) after \(done) stones")
                let next = progress.nextNode(in: map)
                c.equal(stop.map { island.nodes[$0] }, island.nodes.contains { $0 == next } ? next : nil,
                        "The guide of \(island.title) stands at the next stone after \(done) stones, or rests")
                c.equal(MapStops.isFinished(island, progress: progress), island.nodes.allSatisfy { progress.isCompleted($0) },
                        "\(island.title) finished after \(done) stones")
            }
            if done < nodes.count {
                let node = nodes[done]
                var after = progress
                after.record(stars: done % 3 + 1, for: node)
                let island = map.island(containing: node)
                c.equal(MapStops.finishedIsland(by: node, before: progress, after: after, in: map)?.id,
                        island?.nodes.last == node ? island?.id : nil,
                        "Stone \(node.number) finishes its island exactly when it is the last one")
                c.check(MapStops.finishedIsland(by: node, before: after, after: after, in: map) == nil,
                        "Stone \(node.number): an island is finished once")
                progress = after
            }
        }
        // Progress with a gap (damaged storage): the rule still holds stone by stone.
        let gapped = MapProgress(serialized: "bars-split-6=2,build-20=1")
        c.equal(MapStops.guideStop(for: map.islands[0], progress: gapped, in: map), 0, "With a gap the guide stands at the first open stone")
        c.equal(MapStops.guideStop(for: map.islands[1], progress: gapped, in: map), 1, "A stone behind a completed one is open")
        c.equal(MapStops.guideStop(for: map.islands[2], progress: gapped, in: map), nil, "An island that is not reached has no stop")
        c.check(!MapStops.isFinished(Island(id: "empty", number: 7, title: "Tom", guide: .snail, nodes: []), progress: gapped),
                "An island without stones is never finished")

        // Where the stones stand: the numbers the map draws with.
        let four = MapStops.stoneCentre(index: 0, count: 4, width: 360)
        c.check(abs(four.x - 75.6) < 1e-9 && abs(four.y - 213.2) < 1e-9, "First stone of four on a 360 pt island")
        let last = MapStops.stoneCentre(index: 3, count: 4, width: 360)
        c.check(abs(last.x - 284.4) < 1e-9 && abs(last.y - 173.2) < 1e-9, "Last stone of four on a 360 pt island")
        let fifth = MapStops.stoneCentre(index: 4, count: 6, width: 600)
        c.check(abs(fifth.x - (126 + 348 * 0.8)) < 1e-9 && abs(fifth.y - 213.2) < 1e-9, "The wave repeats after four stones")
        let single = MapStops.stoneCentre(index: 0, count: 1, width: 360)
        c.check(abs(single.x - 180) < 1e-9, "A single stone stands in the middle")
        let guide = MapStops.guideCentre(stone: 2, count: 4, width: 360)
        let stone = MapStops.stoneCentre(index: 2, count: 4, width: 360)
        c.check(abs(guide.x - stone.x - 4) < 1e-9 && abs(stone.y - guide.y - 62) < 1e-9, "The guide stands above and a little right of its stone")

        // Clearances at regular width, where a guide stands above its stone: an island is 360 pt wide, or wider
        // when its stones need 70 pt each (the figures of the map screen, which the check carries itself).
        let clearance = 3.0
        let guideRadius = MapStops.guideSize / 2
        func distance(_ a: (x: Double, y: Double), _ b: (x: Double, y: Double)) -> Double {
            ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
        }
        var tightestStone = Double.infinity, tightestGlyph = Double.infinity, tightestSign = Double.infinity
        var places: [(island: Island, width: Double)] = []
        for island in map.islands {
            let width = max(360, Double(max(island.nodes.count - 1, 1)) * 70 / MapStops.spanFraction)
            places.append((island: island, width: width))
            // Four stones make an island 2 pt wider than 360 pt; the plain width is checked for them as well.
            if width > 360, island.nodes.count <= 4 { places.append((island: island, width: 360)) }
        }
        c.equal(places.map { Int($0.width.rounded()) }, [362, 360, 362, 360, 360, 360, 603, 360],
                "The widths of the six islands, and 360 pt for the two that are a little wider")
        for (island, width) in places {
            let count = island.nodes.count
            for index in 0..<count {
                let guide = MapStops.guideCentre(stone: index, count: count, width: width)
                for other in 0..<count {
                    let stone = MapStops.stoneCentre(index: other, count: count, width: width)
                    let gap = distance(guide, stone) - guideRadius - MapStops.stoneDiameter / 2
                    tightestStone = min(tightestStone, gap)
                    c.check(gap >= clearance, "\(island.title): the guide at stone \(index + 1) is \(gap) pt from stone \(other + 1)")
                    // Only an open stone carries its glyph: the guide's own stone and the ones before it.
                    if other <= index {
                        let glyph = (x: stone.x + 29, y: stone.y - 27)
                        let glyphGap = distance(guide, glyph) - guideRadius - MapStops.glyphDiameter / 2
                        tightestGlyph = min(tightestGlyph, glyphGap)
                        c.check(glyphGap >= clearance, "\(island.title): the guide at stone \(index + 1) is \(glyphGap) pt from the glyph of stone \(other + 1)")
                    }
                }
                // The sign: 200 x 46 pt round (0.56 w, 0.17 h).
                let sign = (x: 0.56 * width, y: 0.17 * MapStops.islandHeight)
                let dx = max(abs(guide.x - sign.x) - 100, 0), dy = max(abs(guide.y - sign.y) - 23, 0)
                let signGap = (dx * dx + dy * dy).squareRoot() - guideRadius
                tightestSign = min(tightestSign, signGap)
                c.check(signGap >= clearance, "\(island.title): the guide at stone \(index + 1) is \(signGap) pt from the sign")
                c.check(guide.x - guideRadius >= 0 && guide.x + guideRadius <= width && guide.y - guideRadius >= 0,
                        "\(island.title): the guide at stone \(index + 1) stands on its island")
            }
        }
        c.check(tightestStone >= 5 && tightestGlyph >= 5, "The guide is at least 5 pt clear of every stone and glyph (\(tightestStone), \(tightestGlyph))")
        c.check(tightestSign >= 3, "The guide is at least 3 pt clear of the sign (\(tightestSign))")
    }

    // MARK: The garden and the living map: the sentences

    /// True for a child-facing sentence in good order: a capital first, a full stop or exclamation mark last, single
    /// spaces, and none of the English words that a translated sentence would leave behind.
    private static func gardenCopyIsClean(_ text: String) -> Bool {
        guard let first = text.first, let last = text.last else { return false }
        guard first.isUppercase, last == "." || last == "!" else { return false }
        guard !text.contains("  "), text == text.trimmingCharacters(in: .whitespaces) else { return false }
        let english: Set<String> = ["the", "garden", "is", "empty", "tree", "trees", "bush", "bushes", "flower", "flowers",
                                    "and", "ten", "became", "one", "you", "have", "all", "tasks", "on", "island", "a"]
        let words = text.lowercased().split { !$0.isLetter }.map(String.init)
        return !words.contains { english.contains($0) }
    }

    private static func checkGardenCopy(_ c: LogicChecker) {
        c.equal(GameCopy.garden(GardenCount(solved: 0)), "Hagen er tom.", "The empty garden")
        c.equal(GameCopy.garden(GardenCount(solved: 1)), "Hagen: 1 blomst.", "One flower")
        c.equal(GameCopy.garden(GardenCount(solved: 12)), "Hagen: 1 busk og 2 blomster.", "A bush and two flowers")
        c.equal(GameCopy.garden(GardenCount(solved: 347)), "Hagen: 3 trær, 4 busker og 7 blomster.", "Three places")
        c.equal(GameCopy.garden(GardenCount(solved: 100)), "Hagen: ett tre.", "One tree, written out in the neuter")
        c.equal(GameCopy.garden(GardenCount(solved: 110)), "Hagen: ett tre og 1 busk.", "A tree and a bush")
        c.equal(GameCopy.garden(GardenCount(solved: 205)), "Hagen: 2 trær og 5 blomster.", "A place without plants is left out")
        c.equal(GameCopy.garden(GardenCount(solved: 1_200)), "Hagen: 9 trær, 9 busker og 9 blomster.", "The full garden")
        // Beyond the picture's room the garden's label adds the sentence with the solved count itself, so that it
        // still states the true number (GardenPlot.swift joins the two with a space and ends with a full stop).
        let beyond = GameCopy.garden(GardenCount(solved: 1_005)) + " " + GameCopy.tasksSolved(1_005) + "."
        c.equal(beyond, "Hagen: 9 trær, 9 busker og 9 blomster. 1005 oppgaver løst.", "The garden's label above 999")
        c.check(gardenCopyIsClean(beyond), "The garden's label above 999 is in good order")

        // Every count: the right word for each place, singular for one (the single tree written out, because a
        // voice would read "1 tre" as the digits one and three), and no place without plants.
        let words = [(one: "ett tre", several: "trær"), (one: "1 busk", several: "busker"), (one: "1 blomst", several: "blomster")]
        for solved in 0...999 {
            let count = GardenCount(solved: solved)
            let digits = [count.hundreds, count.tens, count.ones]
            let text = GameCopy.garden(count)
            let expected = zip(digits, words).filter { $0.0 > 0 }.map { $0.0 == 1 ? $0.1.one : "\($0.0) \($0.1.several)" }
            var named: [String] = []
            if text.hasPrefix("Hagen: "), text.hasSuffix(".") {
                let list = String(text.dropFirst("Hagen: ".count).dropLast())
                named = list.replacingOccurrences(of: " og ", with: ", ").components(separatedBy: ", ")
            }
            c.equal(named, expected, "Garden sentence for \(solved)")
            c.check(gardenCopyIsClean(text), "Garden sentence for \(solved) is in good order: \(text)")
            c.check(!text.contains(" 0 "), "Garden sentence for \(solved) names no empty place")
            c.equal(text.components(separatedBy: " og ").count - 1, expected.count > 1 ? 1 : 0,
                    "Garden sentence for \(solved) joins its last two places with og")
        }

        c.equal(GameCopy.bundleTen, "Ti blomster ble én busk.", "The sentence of a bundled ten")
        c.equal(GameCopy.bundleHundred, "Ti busker ble ett tre.", "The sentence of a bundled hundred")
        c.check(gardenCopyIsClean(GameCopy.bundleTen) && gardenCopyIsClean(GameCopy.bundleHundred), "The bundle sentences are in good order")
        c.equal(GameCopy.islandComplete(title: "Stolpeøya"), "Du har klart alle oppgavene på Stolpeøya!", "A finished island")
        for island in IslandMap.standard.islands {
            let text = GameCopy.islandComplete(title: island.title)
            c.equal(text, "Du har klart alle oppgavene på \(island.title)!", "The sentence for \(island.title)")
            c.check(gardenCopyIsClean(text), "The sentence for \(island.title) is in good order")
        }
        c.check(!gardenCopyIsClean("The garden is empty.") && !gardenCopyIsClean("Hagen  er tom.") && !gardenCopyIsClean("Hagen er tom"),
                "The copy check itself refuses English, double spaces and a missing full stop")
    }

    // MARK: Everything

    static func runAll(_ c: LogicChecker, rounds: Int, seed: UInt64) {
        checkLevels(c)
        checkRandomizedGeneration(c, rounds: rounds, seed: seed)
        checkExhaustiveTargets(c)
        checkDeterminism(c)
        checkWorkshopRules(c)
        checkCompletionSearch(c)
        checkBuildSession(c)
        checkPairSession(c)
        checkSplitSession(c)
        checkWorkshopSession(c)
        checkCopy(c)
        checkBarRules(c)
        checkRandomizedBars(c, rounds: rounds, seed: seed)
        checkBarSession(c)
        checkIslandMap(c)
        checkMapProgress(c)
        checkChallengeRun(c)
        checkMapCopy(c)
        checkPlaceValueRules(c)
        checkRandomizedPlaceValue(c, rounds: rounds, seed: seed)
        checkPlaceValueSession(c)
        checkPlaceValueCopy(c)
        checkBalanceRules(c)
        checkRandomizedBalance(c, rounds: rounds, seed: seed)
        checkBalanceSession(c)
        checkBalanceCopy(c)
        checkSoundCues(c)
        checkNumberTones(c)
        checkSessionTones(c)
        checkGardenScore(c)
        checkSpeechGate(c)
        checkGardenMoments(c)
        checkGardenLedger(c)
    }
}
