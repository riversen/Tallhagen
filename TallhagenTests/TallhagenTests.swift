import XCTest
import AVFoundation
import Combine
import UIKit
@testable import Tallhagen

// Xcode unit tests. The invariant checks themselves live in Tests/LogicChecks.swift and are
// shared with the swiftc-only runner (`./Tests/run.sh`); here every failed check becomes an
// XCTFail with its message. The randomized round count is lower than the standalone run so
// the suite stays fast on a simulator, and the seed is fixed for reproducibility.

private func makeChecker() -> LogicChecker {
    LogicChecker { message in XCTFail(message) }
}

final class LearningLevelTests: XCTestCase {
    func testLevelIdentifiersTitlesAndMaxima() {
        LogicChecks.checkLevels(makeChecker())
    }

    func testStoredLevelReadsUserDefaultsAndFallsBack() throws {
        let suite = "TallhagenTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(LearningLevel.stored(in: defaults), .practice, "Nothing stored yet")
        for level in LearningLevel.allCases {
            defaults.set(level.rawValue, forKey: StorageKey.learningLevel)
            XCTAssertEqual(LearningLevel.stored(in: defaults), level)
        }
        defaults.set(99, forKey: StorageKey.learningLevel)
        XCTAssertEqual(LearningLevel.stored(in: defaults), .practice, "Unknown values fall back")
        defaults.set("tekst", forKey: StorageKey.learningLevel)
        XCTAssertEqual(LearningLevel.stored(in: defaults), .practice, "Wrong types fall back")
    }

    func testStorageKeysAreStable() {
        XCTAssertEqual(StorageKey.learningLevel, "learningLevel")
        XCTAssertEqual(StorageKey.speakNorwegian, "speakNorwegian")
        XCTAssertEqual(StorageKey.solvedTotal, "solvedTotal")
        XCTAssertEqual(StorageKey.musicOn, "musicOn")
    }
}

final class PuzzleGeneratorTests: XCTestCase {
    func testRandomizedGenerationStaysWithinEveryLevel() {
        LogicChecks.checkRandomizedGeneration(makeChecker(), rounds: 2_000, seed: 2026)
    }

    func testEveryTargetThroughFortyCanBeProduced() {
        LogicChecks.checkExhaustiveTargets(makeChecker())
    }

    func testSeededGenerationIsReproducible() {
        LogicChecks.checkDeterminism(makeChecker())
    }

    func testCompletionSearch() {
        LogicChecks.checkCompletionSearch(makeChecker())
    }

    func testBoundaryTargets() {
        var generator = SeededGenerator(seed: 1)
        let smallest = BuildPuzzle.make(level: .start, target: 5, using: &generator)
        XCTAssertEqual(smallest.target, 5)
        XCTAssertTrue(smallest.pieces.allSatisfy { (1...4).contains($0.value) })

        let largest = BuildPuzzle.make(level: .advanced, target: 40, using: &generator)
        XCTAssertEqual(largest.target, 40)
        XCTAssertTrue(largest.pieces.allSatisfy { (1...39).contains($0.value) })

        let pair = PairPuzzle.make(level: .advanced, target: 40, using: &generator)
        XCTAssertEqual(pair.given + pair.answer, 40)
        XCTAssertTrue(pair.choices.allSatisfy { (1...39).contains($0) })

        let split = SplitPuzzle.make(level: .advanced, total: 40, using: &generator)
        XCTAssertEqual(split.wantedLeft + split.wantedRight, 40)
        XCTAssertEqual(split.leftRange, 1...39)
    }
}

final class WorkshopRulesTests: XCTestCase {
    func testWorkshopRulesAtEveryMaximum() {
        LogicChecks.checkWorkshopRules(makeChecker())
    }

    func testFortyIsReachableAndFortyOneIsNot() {
        XCTAssertTrue(WorkshopRules.isValid(first: 39, second: 1, maximum: 40))
        XCTAssertTrue(WorkshopRules.isValid(first: 20, second: 20, maximum: 40))
        XCTAssertFalse(WorkshopRules.canIncrease(first: 39, second: 1, maximum: 40))
        XCTAssertFalse(WorkshopRules.isValid(first: 39, second: 2, maximum: 40))
    }
}

final class GameSessionTests: XCTestCase {
    func testBuildSession() {
        LogicChecks.checkBuildSession(makeChecker())
    }

    func testPairSession() {
        LogicChecks.checkPairSession(makeChecker())
    }

    func testSplitSession() {
        LogicChecks.checkSplitSession(makeChecker())
    }

    func testWorkshopSession() {
        LogicChecks.checkWorkshopSession(makeChecker())
    }

    func testNorwegianCopy() {
        LogicChecks.checkCopy(makeChecker())
    }

    func testSolvedIsReportedExactlyOncePerPuzzle() {
        var generator = SeededGenerator(seed: 8)
        for level in LearningLevel.allCases {
            let puzzle = PairPuzzle.make(level: level, using: &generator)
            var session = PairSession(puzzle: puzzle)
            var solvedReports = 0
            for choice in puzzle.choices + puzzle.choices {
                if session.answer(choice) == .solved { solvedReports += 1 }
            }
            XCTAssertEqual(solvedReports, 1, "The solved counter must only ever be incremented once")
        }
    }
}

// MARK: - Voice choice

/// The Norwegian voice is chosen from plain candidates, so the rule is testable without
/// downloading voices: Bokmål first, then the highest quality; personal and novelty voices never.
final class VoiceSelectionTests: XCTestCase {
    private func voice(_ identifier: String, _ language: String, quality: Int, usable: Bool = true) -> VoiceCandidate {
        VoiceCandidate(identifier: identifier, language: language, quality: quality, isUsable: usable)
    }

    func testPrefersTheHighestQualityBokmalVoice() {
        let best = NorwegianVoice.bestNorwegianVoice(among: [
            voice("compact", "nb-NO", quality: 1),
            voice("premium", "nb-NO", quality: 3),
            voice("enhanced", "nb-NO", quality: 2),
        ])
        XCTAssertEqual(best?.identifier, "premium")
    }

    func testBokmalBeatsOtherNorwegianTagsEvenAtLowerQuality() {
        let best = NorwegianVoice.bestNorwegianVoice(among: [
            voice("nynorsk-premium", "nn-NO", quality: 3),
            voice("bokmal-compact", "nb-NO", quality: 1),
        ])
        XCTAssertEqual(best?.identifier, "bokmal-compact")
    }

    func testFallsBackToAnyNorwegianAndIgnoresOtherLanguagesAndUnusableVoices() {
        let best = NorwegianVoice.bestNorwegianVoice(among: [
            voice("english", "en-US", quality: 3),
            voice("personal", "nb-NO", quality: 3, usable: false),
            voice("old-tag", "no-NO", quality: 2),
        ])
        XCTAssertEqual(best?.identifier, "old-tag")
        XCTAssertNil(NorwegianVoice.bestNorwegianVoice(among: [voice("english", "en-US", quality: 3)]))
        XCTAssertNil(NorwegianVoice.bestNorwegianVoice(among: []))
    }

    func testLanguageTagsAreMatchedCaseInsensitively() {
        XCTAssertTrue(NorwegianVoice.isNorwegian("NB-no"))
        XCTAssertTrue(NorwegianVoice.isBokmal("nb"))
        XCTAssertFalse(NorwegianVoice.isBokmal("nn-NO"))
        XCTAssertFalse(NorwegianVoice.isNorwegian("nl-NL"))
    }
}

// MARK: - Tallstolpene and Talløyene (version 8)

final class NumberBarTests: XCTestCase {
    func testBarRulesAndRanges() {
        LogicChecks.checkBarRules(makeChecker())
    }

    func testRandomizedBarPuzzlesStayWithinTheirNodes() {
        LogicChecks.checkRandomizedBars(makeChecker(), rounds: 1_000, seed: 2026)
    }

    func testBarSession() {
        LogicChecks.checkBarSession(makeChecker())
    }
}

final class IslandMapTests: XCTestCase {
    func testMapContentAndStarRules() {
        LogicChecks.checkIslandMap(makeChecker())
    }

    func testProgressStarsAndUnlocks() {
        LogicChecks.checkMapProgress(makeChecker())
    }

    func testChallengeRun() {
        LogicChecks.checkChallengeRun(makeChecker())
    }

    func testMapCopy() {
        LogicChecks.checkMapCopy(makeChecker())
    }

    func testIslandStarsKeyIsStableAndRoundTripsThroughUserDefaults() throws {
        XCTAssertEqual(StorageKey.islandStars, "islandStars")
        let suite = "TallhagenTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertNil(defaults.string(forKey: StorageKey.islandStars), "Nothing stored in a fresh suite")
        XCTAssertEqual(MapProgress(serialized: ""), MapProgress(), "An empty value is a fresh map")
        var progress = MapProgress()
        let map = IslandMap.standard
        progress.record(stars: 3, for: map.nodes[0])
        progress.record(stars: 1, for: map.nodes[1])
        defaults.set(progress.serialized, forKey: StorageKey.islandStars)
        let restored = MapProgress(serialized: defaults.string(forKey: StorageKey.islandStars) ?? "")
        XCTAssertEqual(restored, progress, "Stars survive a round trip through UserDefaults")
        XCTAssertTrue(restored.isUnlocked(map.nodes[2], in: map), "Unlocks are derived from the stored stars")
        XCTAssertFalse(restored.isUnlocked(map.nodes[3], in: map))
    }
}

// MARK: - Plassverdi (version 9)

final class PlaceValueTests: XCTestCase {
    func testRulesBlocksAndLevels() {
        LogicChecks.checkPlaceValueRules(makeChecker())
    }

    func testRandomizedPuzzlesStayWithinTheirLevels() {
        LogicChecks.checkRandomizedPlaceValue(makeChecker(), rounds: 500, seed: 2026)
    }

    func testSessionCarriesBorrowsReadsAndTakesAway() {
        LogicChecks.checkPlaceValueSession(makeChecker())
    }

    func testCopy() {
        LogicChecks.checkPlaceValueCopy(makeChecker())
    }
}

// MARK: - Lyd (version 12)

/// The synthesised sound cues: quiet, short, silent at both ends, reproducible, in tune with the
/// scale of the count notes, a chime that is a bell and does not swell again, quiet as a sum where
/// two cues may meet, and gated by the sound setting (Tests/LogicChecks.swift, `checkSoundCues`).
final class SoundCueTests: XCTestCase {
    func testSoundCuesStayQuietShortAndClean() {
        LogicChecks.checkSoundCues(makeChecker())
    }
}

// MARK: - Likevekt (version 10)

final class BalanceTests: XCTestCase {
    func testRulesCardsAndStars() {
        LogicChecks.checkBalanceRules(makeChecker())
    }

    func testRandomizedBoardsStayWithinTheirPhases() {
        LogicChecks.checkRandomizedBalance(makeChecker(), rounds: 500, seed: 2026)
    }

    func testSessionMirrorsCancelsDividesAndSolves() {
        LogicChecks.checkBalanceSession(makeChecker())
    }

    func testCopy() {
        LogicChecks.checkBalanceCopy(makeChecker())
    }
}

// MARK: - Personvernmanifest (version 13)

/// App Store Connect refuses a build whose code uses a required-reason API that the privacy
/// manifest does not declare (ITMS-91053). The app reads UserDefaults (the three settings and the
/// progress) and, since version 12, `ProcessInfo.systemUptime` (the pacing of the sound cues), so
/// the manifest bundled with the app must declare exactly these two, with nothing tracked or
/// collected. `Tools/release.sh` checks the sources against the manifest before it archives.
final class PrivacyManifestTests: XCTestCase {
    func testBundledPrivacyManifestDeclaresTheAPIsTheAppUses() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"),
                                "PrivacyInfo.xcprivacy is missing from the app bundle")
        let data = try Data(contentsOf: url)
        let plist = try XCTUnwrap(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertEqual(plist["NSPrivacyTracking"] as? Bool, false)
        XCTAssertEqual((plist["NSPrivacyCollectedDataTypes"] as? [Any])?.isEmpty, true)
        let entries = try XCTUnwrap(plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        var reasons: [String: [String]] = [:]
        for entry in entries {
            let type = try XCTUnwrap(entry["NSPrivacyAccessedAPIType"] as? String)
            reasons[type] = entry["NSPrivacyAccessedAPITypeReasons"] as? [String] ?? []
        }
        XCTAssertEqual(reasons, [
            "NSPrivacyAccessedAPICategoryUserDefaults": ["CA92.1"],
            "NSPrivacyAccessedAPICategorySystemBootTime": ["35F9.1"],
        ])
    }
}

// MARK: - Den syngende hagen (version 14)

// The hosted tests of this section need two frameworks that the older tests did not: AVFoundation
// for the engine's buffer format, and Combine to count every lighting that a count-along
// publishes (a published step that nobody subscribed to cannot be told from one that never came).

/// The count notes: the scale, the two count voices, the note bank, the slider's gate and every
/// tone plan with its mix (Tests/LogicChecks.swift, `checkNumberTones`).
final class NumberTonesTests: XCTestCase {
    func testCountNotesBankGateAndTonePlans() {
        LogicChecks.checkNumberTones(makeChecker())
    }
}

/// What an activity sounds is what its session holds: seeded rounds of all seven activities
/// (Tests/LogicChecks.swift, `checkSessionTones`).
final class SessionTonesTests: XCTestCase {
    func testEveryMoveSoundsExactlyItsUnits() {
        LogicChecks.checkSessionTones(makeChecker())
    }
}

/// The music: the score under the composer's rules, the nine stems, the level of every mix, the
/// guides' phrases, and the gate that keeps all of it behind the voice (Tests/LogicChecks.swift,
/// `checkGardenScore` and `checkSpeechGate`).
final class GardenScoreTests: XCTestCase {
    func testScoreStemsMixLevelsAndPhrases() {
        LogicChecks.checkGardenScore(makeChecker())
    }

    func testSpeechGate() {
        LogicChecks.checkSpeechGate(makeChecker())
    }
}

/// The numbers behind the motion: springs, particle zones, pickers, the frozen state and the
/// budget of every moment (Tests/LogicChecks.swift, `checkGardenMoments`).
final class GardenMomentsTests: XCTestCase {
    func testSpringsParticlesPickersAndBudget() {
        LogicChecks.checkGardenMoments(makeChecker())
    }
}

/// The garden's count, every homecoming, every replay of the map, the guides' places and the new
/// sentences (Tests/LogicChecks.swift, `checkGardenLedger`).
final class GardenLedgerTests: XCTestCase {
    func testGardenCountHomecomingsMapReplaysAndCopy() {
        LogicChecks.checkGardenLedger(makeChecker())
    }
}

/// The music switch is the one stored value of version 14: a setting that is on until an adult
/// switches it off, read without SwiftUI like the sound setting.
final class MusicSettingTests: XCTestCase {
    private func scratchDefaults() throws -> (defaults: UserDefaults, suite: String) {
        let suite = "TallhagenTests.\(UUID().uuidString)"
        return (try XCTUnwrap(UserDefaults(suiteName: suite)), suite)
    }

    func testAnAbsentValueMeansOn() throws {
        let scratch = try scratchDefaults()
        defer { scratch.defaults.removePersistentDomain(forName: scratch.suite) }
        XCTAssertNil(scratch.defaults.object(forKey: StorageKey.musicOn), "Nothing stored in a fresh suite")
        XCTAssertTrue(GardenMusic.isMusicOn(in: scratch.defaults), "Without a stored value the music is on")
    }

    func testAStoredFalseMeansOff() throws {
        let scratch = try scratchDefaults()
        defer { scratch.defaults.removePersistentDomain(forName: scratch.suite) }
        scratch.defaults.set(false, forKey: StorageKey.musicOn)
        XCTAssertFalse(GardenMusic.isMusicOn(in: scratch.defaults))
    }

    func testTheSwitchRoundTripsThroughUserDefaults() throws {
        let scratch = try scratchDefaults()
        defer { scratch.defaults.removePersistentDomain(forName: scratch.suite) }
        for value in [false, true, false] {
            scratch.defaults.set(value, forKey: StorageKey.musicOn)
            XCTAssertEqual(GardenMusic.isMusicOn(in: scratch.defaults), value)
        }
        scratch.defaults.removeObject(forKey: StorageKey.musicOn)
        XCTAssertTrue(GardenMusic.isMusicOn(in: scratch.defaults), "Removing the value brings the default back")
    }
}

/// The unit-test host is frozen: the garden renders nothing and starts nothing in it, so the
/// other tests of this bundle never play under a bed or wait for a render.
final class GardenMusicHostTests: XCTestCase {
    func testTheTestHostIsFrozen() {
        XCTAssertTrue(GardenStage.isFrozen, "The process that hosts the unit tests must count as frozen")
        XCTAssertTrue(GardenStillness.isRequested(arguments: ProcessInfo.processInfo.arguments,
                                                  environment: ProcessInfo.processInfo.environment))
    }

    func testTheBedIsNotWantedWhileFrozen() {
        // The engine hands out no inputs of its own, so they are composed here with everything else in the
        // bed's favour (`GardenMusic.switchInputs` reads the live values): the frozen state alone decides.
        let live = MusicSwitch.Inputs(soundOn: true, musicOn: true, voiceOverOff: true, otherAudioSilent: true, appActive: true,
                                      routeOpen: true, awake: true, memoryOK: true, notFrozen: !GardenStage.isFrozen,
                                      enabled: GardenMusic.isEnabled, placeEntered: true)
        XCTAssertFalse(MusicSwitch.bedWanted(live))
        var thawed = live
        thawed.notFrozen = true
        XCTAssertEqual(MusicSwitch.bedWanted(thawed), GardenMusic.isEnabled, "Nothing else stands in the bed's way here")
    }

    func testNoToneAndNoPhraseIsAcceptedAndNothingHoldsTheEngineAwake() {
        let music = GardenMusic.shared
        XCTAssertEqual(music.play(TonePlan.strum(base: 7, adding: 8), automatic: false), .unavailable,
                       "A tone plan cannot sound in the frozen host: its caller plays the cue instead")
        let phrase = music.playPhrase(.cell(.snail, index: 1)) { _ in }
        XCTAssertNil(phrase, "Nor can a guide's phrase")
        music.enter(.home)
        XCTAssertFalse(music.holdsEngineAwake, "Entering a place renders and starts nothing")
        let later = expectation(description: "a moment for anything that might have been started")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { later.fulfill() }
        wait(for: [later], timeout: 5)
        XCTAssertFalse(music.holdsEngineAwake, "Nothing was started behind the call either")
        #if DEBUG
        XCTAssertEqual(music.musicBusTargetForTesting, 0, "By its own live state the music may not be heard in this host")
        #endif
    }
}

/// A lead is the largest thing the app renders while it runs. It must fit the engine's own buffer
/// format and take no time that a child would notice, also in a Debug build.
final class LeadRenderTests: XCTestCase {
    func testOneLeadRendersIntoAnEngineBufferWithinThreeSeconds() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: GardenScale.sampleRate, channels: 1))
        let frames = StemRole.lead.frames
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = AVAudioFrameCount(frames)
        let channel = try XCTUnwrap(buffer.floatChannelData?[0])
        let begun = Date()
        StemRenderer.render(.lead, lead: .home, into: UnsafeMutableBufferPointer(start: channel, count: frames))
        let seconds = Date().timeIntervalSince(begun)
        print("LeadRenderTests: the home lead (\(frames) frames) rendered in \(String(format: "%.3f", seconds)) s")

        XCTAssertEqual(buffer.format.sampleRate, 22_050)
        XCTAssertEqual(buffer.format.channelCount, 1)
        XCTAssertEqual(Int(buffer.frameLength), 960_000)
        XCTAssertLessThan(seconds, 3, "One lead must render in less than 3 s in a Debug build")
        var peak: Float = 0
        var finite = true
        for frame in 0..<frames {
            let sample = channel[frame]
            if !sample.isFinite { finite = false }
            peak = max(peak, abs(sample))
        }
        XCTAssertTrue(finite, "The rendered lead holds only finite samples")
        XCTAssertGreaterThan(peak, 0, "The rendered lead is not silent")
        XCTAssertLessThanOrEqual(peak, 0.0631, "A lead alone stays under the bed's ceiling of -24 dBFS")
    }
}

// The two classes below are the only tests that play anything. They use the hooks that `GardenMusic` compiles
// into debug builds alone, so a release build of the test target leaves them out.
#if DEBUG

/// What the tests with a running engine share: the voice is silent before each of them, the frozen state is
/// lifted for the music alone, and afterwards the host is as frozen and as quiet as every other test expects it.
///
/// A test is skipped where no audio engine can start at all or where the app cannot be heard for a reason of the
/// device's; whatever the app itself refuses on a device that plays is a failure.
class SoundingGardenTestCase: XCTestCase {
    struct Level { let at: Date; let rms, step: Float; let rate: Double }

    let music = GardenMusic.shared
    let voice = NorwegianVoice.shared
    /// What the tap at the main mixer reported, one value for each of its buffers (a tenth of a second).
    private(set) var levels: [Level] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        levels = []
        // The host app reads its menu when it is launched: no tone is accepted and no bed starts under a voice.
        voice.stop()
        XCTAssertTrue(wait(upTo: 5) { self.voice.isIdle }, "The voice is idle a moment after it was stopped")
        try XCTSkipIf(!Self.anEngineCanStart, "No audio engine can start on this device: nothing can sound here")
        try XCTSkipIf(UIAccessibility.isVoiceOverRunning, "VoiceOver runs, and the music gives way to it")
        try XCTSkipIf(AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint, "Another app plays, and the music gives way to it")
        try XCTSkipUnless(wait(upTo: 10) { UIApplication.shared.applicationState == .active }, "The host app is not in front, so it is silent")
        try XCTSkipUnless(GardenMusic.isEnabled, "The music is switched off by its lever")
        var ready: Bool?
        music.prepareForTesting { ready = $0 }
        XCTAssertTrue(wait(upTo: 25) { ready != nil }, "The preparation answers")
        XCTAssertEqual(ready, true, "The nodes, the bank and the snail's phrases are there")
        XCTAssertTrue(music.installLevelTap { [weak self] rms, step, rate in
            self?.levels.append(Level(at: Date(), rms: rms, step: step, rate: rate))
        }, "The tap at the main mixer")
    }

    override func tearDown() {
        voice.stop()
        music.endTesting()
        XCTAssertTrue(wait(upTo: 5) { !self.music.holdsEngineAwake }, "Nothing holds the engine awake after a test")
        music.removeLevelTap()
        XCTAssertEqual(music.play(.strum(base: 0, adding: 1), automatic: false), .unavailable, "The host is frozen again")
        XCTAssertTrue(wait(upTo: 5) { self.voice.isIdle }, "And nobody speaks into the next test")
        super.tearDown()
    }

    /// Whether this device starts an engine at all, asked of one that has nothing to do with the app's.
    private static let anEngineCanStart: Bool = {
        let engine = AVAudioEngine()
        guard engine.outputNode.outputFormat(forBus: 0).sampleRate > 0 else { return false }
        _ = engine.mainMixerNode
        do { try engine.start() } catch { return false }
        engine.stop()
        return true
    }()

    /// Lets the main run loop turn until `condition` holds; false when it does not within `seconds`.
    @discardableResult
    func wait(upTo seconds: TimeInterval, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.005)) }
        return condition()
    }

    func pass(_ seconds: TimeInterval) {
        wait(upTo: seconds) { false }
    }

    func startBed(_ place: MusicPlace) {
        var started: Bool?
        music.startBedForTesting(place) { started = $0 }
        XCTAssertTrue(wait(upTo: 35) { started != nil }, "The start of the bed is answered")
        XCTAssertEqual(started, true, "The bed plays at its full level")
    }

    /// The mean level at the tap since `date`.
    func meanLevel(since date: Date) -> Float {
        let heard = levels.filter { $0.at >= date }.map(\.rms)
        return heard.isEmpty ? 0 : heard.reduce(0, +) / Float(heard.count)
    }
}

/// The real engine plays what the app hands it: a short plan, plans of a whole count and a guide's cell. A buffer
/// whose format differs from its player's connection would end the process here with an exception.
final class TonePlaybackTests: SoundingGardenTestCase {
    /// Quieter than any note and louder than a silent mixer: 0.0005 is -66 dBFS.
    private let audible: Float = 0.0005

    /// The time from `date` until the tap reported something audible, or nil if nothing came within five seconds.
    private func soundDelay(after date: Date) -> TimeInterval? {
        var first: Date?
        wait(upTo: 5) {
            first = levels.first { $0.at >= date && $0.rms > audible }?.at
            return first != nil
        }
        return first?.timeIntervalSince(date)
    }

    private func checkPlays(_ plan: TonePlan, _ name: String) {
        XCTAssertTrue(levels.allSatisfy { $0.rms <= audible }, "\(name): nothing sounds before it")
        var startedAt: Date?
        var answers = 0
        let result = music.play(plan, automatic: false) {
            startedAt = $0
            answers += 1
        }
        guard case .played(let token) = result else { return XCTFail("\(name) must be accepted, not \(result)") }
        XCTAssertEqual(answers, 0, "\(name): the start is never reported inside the call")
        XCTAssertTrue(wait(upTo: 5) { answers > 0 }, "\(name): the start is reported")
        guard let startedAt else { return XCTFail("\(name): the start has a date") }
        let delay = soundDelay(after: startedAt)
        XCTAssertLessThanOrEqual(delay ?? .infinity, 0.4, "\(name): energy at the main mixer within 0.4 s of its start")
        print("TonePlaybackTests: \(name) was heard at the tap \(delay.map { String(format: "%.3f", $0) } ?? "never") s after its start")
        XCTAssertTrue(music.holdsEngineAwake, "\(name): a sounding plan holds the engine awake")
        music.cancelTones(token)
        XCTAssertTrue(wait(upTo: 2) { !self.music.holdsEngineAwake }, "\(name): it is over soon after it was cancelled")
        XCTAssertEqual(answers, 1, "\(name): the start is reported exactly once")
    }

    func testAStrumPlays() {
        checkPlays(.strum(base: 7, adding: 8), "the strum of 8 on 7")
    }

    func testTheCountOfFourteenPlays() {
        checkPlays(.countAlong([CountTrack(id: "test.frame", segments: [14])], columns: 5), "the count of 14")
    }

    func testTheCountOfFortyIsMixedOffTheMainThreadAndPlays() {
        let plan = TonePlan.countAlong([CountTrack(id: "test.frame", segments: [40])], columns: 5)
        XCTAssertEqual(plan.eventCount, 44, "Enough notes for the queue that mixes long plans")
        checkPlays(plan, "the count of 40")
    }

    func testAGuidesCellPlaysAndReportsItsNotes() {
        let phrase = GuidePhrase.cell(.snail, index: 1)
        var notes: [Int] = []
        let asked = Date()
        let token = music.playPhrase(phrase) { notes.append($0) }
        XCTAssertNotNil(token, "The snail's first cell is accepted")
        let delay = soundDelay(after: asked)
        XCTAssertLessThanOrEqual(delay ?? .infinity, 0.4, "Energy at the main mixer within 0.4 s of the request")
        print("TonePlaybackTests: the snail's first cell was heard at the tap \(delay.map { String(format: "%.3f", $0) } ?? "never") s after the request")
        XCTAssertTrue(wait(upTo: 5) { notes.count >= phrase.onsets.count }, "Every note is reported")
        XCTAssertEqual(notes, Array(phrase.onsets.indices), "The notes are reported once each and in their order")
    }

    /// A player that was faded gets its volume back in silence before it plays again; otherwise the mixer takes the
    /// volume up while the next note begins, and the note loses its strike. Three quick notes fade two players, and
    /// the fourth note, two seconds later, falls on the first of them.
    func testANoteOnAPlayerThatWasFadedKeepsItsStrike() throws {
        /// The samples of one channel, collected on the tap's thread.
        final class Recording: @unchecked Sendable {
            private let lock = NSLock()
            private var samples: [Float] = []
            private var rate = 0.0
            func add(_ buffer: AVAudioPCMBuffer) {
                guard let channel = buffer.floatChannelData?[0] else { return }
                lock.lock()
                samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
                rate = buffer.format.sampleRate
                lock.unlock()
            }
            func take() -> (samples: [Float], rate: Double) {
                lock.lock()
                defer { lock.unlock() }
                defer { samples = [] }
                return (samples, rate)
            }
        }
        // The samples themselves are needed, and only one tap fits on the mixer. The engine is the app's own and
        // has no accessor, so the test finds it where the music keeps it.
        let kept = Mirror(reflecting: music).children.first { $0.label == "engine" }?.value
        let engine = try XCTUnwrap(kept as? AVAudioEngine, "GardenMusic keeps the engine in a property named engine")
        music.removeLevelTap()
        let recording = Recording()
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 4_096, format: nil) { buffer, _ in recording.add(buffer) }
        defer { engine.mainMixerNode.removeTap(onBus: 0) }

        let note = TonePlan.strum(base: 0, adding: 1)
        for _ in 0..<3 {
            guard case .played = music.play(note, automatic: false) else { return XCTFail("A quick note is accepted") }
            pass(0.3)
        }
        pass(1.7)
        _ = recording.take()
        guard case .played = music.play(note, automatic: false) else { return XCTFail("The fourth note is accepted") }
        pass(0.6)
        let (samples, rate) = recording.take()
        let onset = try XCTUnwrap(samples.firstIndex { abs($0) > 0.0001 }, "The fourth note sounds")
        let peak = samples.map(abs).max() ?? 0
        let loudest = try XCTUnwrap(samples.firstIndex { abs($0) == peak })
        let milliseconds = Double(loudest - onset) / rate * 1_000
        print("TonePlaybackTests: the note on a faded player peaks at \(peak), \(String(format: "%.1f", milliseconds)) ms after its onset")
        XCTAssertGreaterThan(onset, 0, "The recording begins in silence")
        XCTAssertLessThanOrEqual(milliseconds, 12, "A struck note is loudest at its strike")
    }
}

/// The bed at the main mixer's output, with the ground alone: a steady pad, so a click stands out and nothing
/// depends on where a struck note falls.
///
/// No step from one sample to the next may be larger than the pad's own largest step at its volume and at the
/// tap's sample rate, with half as much again to spare. There is no factor for the pan law in that bound: the main
/// mixer hands a mono source on at its full level here (measured on both simulators), and a bound with the 0.71 of
/// a panned source would leave six per cent. A click is many times the bound either way.
final class MixerTapTests: SoundingGardenTestCase {
    /// The largest step inside the ground stem, its seam included.
    private static let groundStep: Float = {
        let samples = StemRenderer.render(.ground, lead: .home)
        var largest = abs(samples[0] - samples[samples.count - 1])
        samples.withUnsafeBufferPointer { source in
            for index in 1..<source.count { largest = max(largest, abs(source[index] - source[index - 1])) }
        }
        return largest
    }()

    /// Under the thread sanitizer the audio thread is too slow and drops cycles, and each is a step of its own.
    private static let runsUnderThreadSanitizer = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") != nil

    override func setUpWithError() throws {
        // Rendered first: while the main thread renders, no report of the tap arrives.
        XCTAssertGreaterThan(Self.groundStep, 0)
        try super.setUpWithError()
        startBed(.ending)
        XCTAssertTrue(wait(upTo: 5) { self.levels.contains { $0.rms > 0.001 } }, "The pad arrives at the tap")
        pass(0.5)
    }

    private func checkNoClick(since date: Date, _ name: String) {
        let heard = levels.filter { $0.at >= date }
        XCTAssertGreaterThan(heard.count, 10, "\(name): the tap reports all the while")
        guard let rate = heard.last?.rate, let largest = heard.map(\.step).max() else { return }
        let own = Float(GardenScale.sampleRate / rate) * MixTable.mix(for: .ending)[.ground] * Self.groundStep
        print("MixerTapTests: \(name): largest step \(largest), \(String(format: "%.3f", largest / own)) times the pad's own")
        if Self.runsUnderThreadSanitizer {
            print("MixerTapTests: \(name): the bound is not asserted under the thread sanitizer")
        } else {
            XCTAssertLessThanOrEqual(largest, 1.5 * own, "\(name): no click")
        }
    }

    func testNoClickWhenThePlaceChangesAndTheBedIsSilencedAndStartsAgain() {
        let begun = Date()
        music.enter(.task(.fresh, leaves: 0))
        pass(0.8)
        music.silenceAll()
        XCTAssertTrue(wait(upTo: 2) { self.music.musicBusVolumeForTesting < 0.01 }, "Silencing takes the bed out")
        checkTheBedFadesIn()
        startBed(.ending)
        let back = Date()
        pass(0.8)
        XCTAssertGreaterThan(meanLevel(since: back), 0.002, "The pad is heard again, not only started")
        checkNoClick(since: begun, "a change of place, silence and a restart")
    }

    /// The bus opens over 1.2 s. A bed that began at its full level would not show in the largest step: the pad's loop
    /// begins near enough to zero that such a start stays below the bound.
    private func checkTheBedFadesIn() {
        var opening: Date?, open: Date?
        wait(upTo: 5) {
            let volume = music.musicBusVolumeForTesting
            if volume > 0.1, opening == nil { opening = Date() }
            if volume > 0.9 { open = Date() }
            return open != nil
        }
        guard let opening, let open else { return XCTFail("The bed comes back by itself while sound is on") }
        XCTAssertGreaterThan(open.timeIntervalSince(opening), 0.3, "The bed returns along its fade, not at once")
    }

    func testTheBedStepsBackUnderASentenceAndReturnsWithoutAClick() throws {
        guard try aSentenceIsSpoken() else { return }
        XCTAssertTrue(wait(upTo: 5) { self.music.musicBusVolumeForTesting >= 0.99 * self.music.musicBusTargetForTesting },
                      "The bed is back from under the sentence that was spoken first")
        let open = Date()
        pass(0.8)
        let openLevel = meanLevel(since: open)
        XCTAssertGreaterThan(openLevel, 0.002, "The pad is heard before the sentence")

        voice.say("En, to, tre, fire, fem.", enabled: true, deferToVoiceOver: false)
        checkTheBedStepsBack()
        pass(0.35)
        let ducked = Date()
        pass(0.6)
        XCTAssertFalse(voice.isIdle, "The sentence is still spoken")
        XCTAssertLessThan(meanLevel(since: ducked), 0.3 * openLevel, "And it is far back at the main mixer as well")

        XCTAssertTrue(wait(upTo: 10) { self.voice.isIdle }, "The sentence ends")
        checkTheBedReturns(to: openLevel)
        checkNoClick(since: open, "a sentence over the bed")
    }

    /// The same way back and forth without a voice that has to be heard: the music steps back when a sentence is asked for,
    /// and returns when the sentence is stopped before its first word. So the duck and its release are also shown
    /// where the synthesizer speaks no Norwegian (the iPadOS 17.0 simulator).
    func testTheBedStepsBackForASentenceThatIsStoppedBeforeItIsHeard() throws {
        try makeTheVoiceWell()
        XCTAssertTrue(wait(upTo: 5) { self.music.musicBusVolumeForTesting >= 0.99 * self.music.musicBusTargetForTesting }, "The bed is open")
        let open = Date()
        pass(0.8)
        let openLevel = meanLevel(since: open)
        XCTAssertGreaterThan(openLevel, 0.002, "The pad is heard before the sentence")

        voice.say("En, to, tre, fire, fem.", enabled: true, deferToVoiceOver: false, after: 0.55)
        XCTAssertTrue(wait(upTo: 45) { self.voice.health.outstanding > 0 }, "The sentence is handed over")
        checkTheBedStepsBack()
        pass(0.15)
        voice.stop()
        XCTAssertTrue(wait(upTo: 2) { self.voice.isIdle }, "The voice is idle a moment after the stop")
        checkTheBedReturns(to: openLevel)
        checkNoClick(since: open, "a sentence that was stopped")
    }

    /// A synthesizer that gave up the menu the host app read at its launch has left the voice judged as failing, and the
    /// music does not step back for a failing voice. Only a finish makes it well again, so the test reports one in the
    /// synthesizer's place, for a sentence that is held back too long to be heard. The voice hands its sentences to
    /// nobody, so the test finds this one where the voice keeps it.
    private func makeTheVoiceWell() throws {
        guard voice.health.isFailing else { return }
        voice.say("Velg en lek.", enabled: true, deferToVoiceOver: false, after: 60)
        XCTAssertTrue(wait(upTo: 45) { self.voice.health.outstanding > 0 }, "The sentence is handed over")
        let kept = Mirror(reflecting: voice).children.first { $0.label == "handed" }?.value
        let handed = try XCTUnwrap(kept as? [ObjectIdentifier: (utterance: AVSpeechUtterance, id: Int)],
                                   "NorwegianVoice keeps what it handed over in a property named handed")
        let sentence = try XCTUnwrap(handed.values.first?.utterance)
        voice.speechSynthesizer(AVSpeechSynthesizer(), didFinish: sentence)
        XCTAssertTrue(wait(upTo: 2) { !self.voice.health.isFailing }, "A finish makes the voice well")
        print("MixerTapTests: the voice was failing, and a finish was reported in the synthesizer's place")
    }

    private func checkTheBedStepsBack() {
        pass(0.15)
        XCTAssertEqual(music.musicBusTargetForTesting, 1)
        XCTAssertLessThanOrEqual(music.musicBusVolumeForTesting, 0.17 * music.musicBusTargetForTesting, "The bed is far back 0.15 s after the request")
    }

    private func checkTheBedReturns(to openLevel: Float) {
        pass(1.3)
        XCTAssertEqual(music.musicBusVolumeForTesting, music.musicBusTargetForTesting, accuracy: 0.01 * music.musicBusTargetForTesting,
                       "The bed is back 1.3 s after the voice is idle")
        // The bus is at its volume also when a player has lost its loop: only the level shows that the pad plays.
        let returned = Date()
        pass(0.8)
        XCTAssertGreaterThan(meanLevel(since: returned), 0.6 * openLevel, "The pad is heard again at its own level")
    }

    /// Has one sentence spoken to its end; otherwise the test is skipped, or has failed when it answers false. The synthesizer of a simulator may lack a Norwegian
    /// voice (iPadOS 17.0): it gives its sentences up, the app judges it to be failing, and a failing voice does not
    /// turn the music down, so there is no duck to look at. A voice may also need its first sentence to load.
    private func aSentenceIsSpoken() throws -> Bool {
        for _ in 0..<2 {
            let wasFailing = voice.health.isFailing
            voice.say("Velg en lek.", enabled: true, deferToVoiceOver: false)
            // The voice keeps a sentence until the system has named its voices, which takes up to twenty seconds
            // right after a simulator was started.
            guard wait(upTo: 45, until: { voice.health.outstanding > 0 }) else { continue }
            let handed = voice.health
            // A sentence that somebody else stops also ends; one that was spoken has reported its start before,
            // which changes the health although it still waits. Only a finish makes a failing voice well.
            var began = wasFailing
            wait(upTo: 9) {
                if voice.health.outstanding == 1, !voice.health.isFailing, voice.health != handed { began = true }
                return voice.health.outstanding == 0
            }
            let spoken = began && voice.health.outstanding == 0 && !voice.health.isFailing
            if !spoken { voice.stop() }
            wait(upTo: 2) { voice.isIdle }
            if spoken { return true }
        }
        // Skipped only if the device is at fault: a synthesizer that speaks for the test must speak for the app.
        if Self.theDeviceSpeaks() {
            XCTFail("The device speaks, but no sentence of the app's voice was reported to its end")
            return false
        }
        throw XCTSkip("The synthesizer of this device speaks no Norwegian sentence to its end: there is no duck to assert")
    }

    /// Whether a synthesizer that has nothing to do with the app's speaks a short sentence, unheard, to its end.
    private static func theDeviceSpeaks() -> Bool {
        final class Listener: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
            private let lock = NSLock()
            private var began: Date?
            private var length: TimeInterval?
            /// How long the sentence took, once it has ended by itself.
            var spokenFor: TimeInterval? {
                lock.lock()
                defer { lock.unlock() }
                return length
            }
            func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
                lock.lock()
                began = Date()
                lock.unlock()
            }
            func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
                lock.lock()
                length = began.map { Date().timeIntervalSince($0) }
                lock.unlock()
            }
        }
        let synthesizer = AVSpeechSynthesizer(), listener = Listener()
        synthesizer.delegate = listener
        let sentence = AVSpeechUtterance(string: "Velg en lek.")
        sentence.voice = AVSpeechSynthesisVoice(language: "nb-NO")
        sentence.volume = 0
        synthesizer.speak(sentence)
        let deadline = Date().addingTimeInterval(8)
        while listener.spokenFor == nil && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        let spokenFor = listener.spokenFor
        if spokenFor == nil { synthesizer.stopSpeaking(at: .immediate) }
        print("MixerTapTests: a synthesizer of the test's own spoke for \(spokenFor.map { String(format: "%.2f s", $0) } ?? "no time: its sentence never ended")")
        return (spokenFor ?? 0) > 0.3
    }
}

#endif

/// The count-along in the frozen host, without notes: what it publishes, step by step, is what a
/// dot frame draws. Every published value is counted, so the tests subscribe to the lighting.
final class CountAlongTests: XCTestCase {
    private let track = "test.frame"

    private func settle(_ seconds: Double) {
        let done = expectation(description: "time passes")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { done.fulfill() }
        wait(for: [done], timeout: seconds + 10)
    }

    func testASilentRunPublishesItsStepsInOrder() {
        let counter = CountAlong()
        let plan = TonePlan.countAlong([CountTrack(id: track, segments: [14])], columns: 5)
        XCTAssertEqual(plan.steps.map(\.pulse), [0..<5, 5..<10, 10..<14], "Fourteen in rows of five is counted row by row")
        var published: [BeadLighting?] = []
        var events: [String] = []
        var answers: [Bool] = []
        let finished = expectation(description: "the count is over")
        let cleared = expectation(description: "the lights have gone")
        cleared.assertForOverFulfill = false
        counter.onEvent = { events.append($0) }
        let watching = counter.$lighting.dropFirst().sink { [track] lighting in
            published.append(lighting[track])
            if lighting.isEmpty, !answers.isEmpty { cleared.fulfill() }
        }
        counter.run(plan, start: .now, soundOn: false, automatic: false) { answer in
            answers.append(answer)
            finished.fulfill()
        }
        XCTAssertEqual(counter.runningTracks, [track], "The track counts as running from the call on")
        wait(for: [finished], timeout: 20)

        let counted = published.compactMap { $0 }.filter(\.dims)
        XCTAssertEqual(counted.map(\.lit), plan.steps.map(\.lit), "One published lighting per step, in the plan's order")
        XCTAssertEqual(counted.map(\.pulse), plan.steps.map(\.pulse))
        XCTAssertEqual(counted.map(\.rings), [[], [0], [0]], "The first ten is ringed from the step that completes it")
        XCTAssertEqual(counted.map(\.beat), counted.map(\.beat).sorted(), "The beat only rises")
        XCTAssertEqual(Set(counted.map(\.beat)).count, counted.count, "Every step has a beat of its own")
        XCTAssertEqual(answers, [true], "The completion hears of the end exactly once")
        XCTAssertEqual(events, ["count", "done"])
        XCTAssertEqual(counter.pops, [track: 1])
        XCTAssertTrue(counter.runningTracks.isEmpty, "A count that is over holds no track")

        wait(for: [cleared], timeout: 20)
        XCTAssertTrue(counter.lighting.isEmpty, "When the rings have faded nothing is left")
        XCTAssertEqual(published.compactMap { $0 }.filter(\.dims).count, plan.steps.count, "No step is published twice or late")
        watching.cancel()
    }

    func testAfterCancelNoFurtherStepIsPublished() {
        let counter = CountAlong()
        let plan = TonePlan.countAlong([CountTrack(id: track, segments: [40])], columns: 5)
        XCTAssertEqual(plan.steps.count, 8)
        var publishedValues = 0
        var steps = 0
        var events: [String] = []
        var answers: [Bool] = []
        let secondStep = expectation(description: "the second step is lit")
        secondStep.assertForOverFulfill = false
        counter.onEvent = { events.append($0) }
        let watching = counter.$lighting.dropFirst().sink { [track] lighting in
            publishedValues += 1
            if lighting[track]?.dims == true {
                steps += 1
                if steps == 2 { secondStep.fulfill() }
            }
        }
        counter.run(plan, start: .now, soundOn: false, automatic: false) { answers.append($0) }
        wait(for: [secondStep], timeout: 20)

        counter.cancel()
        XCTAssertTrue(counter.lighting.isEmpty, "A cancel clears the lights in the same turn")
        XCTAssertTrue(counter.runningTracks.isEmpty)
        XCTAssertEqual(answers, [false], "The completion hears that the count did not finish")
        XCTAssertEqual(events, ["count", "stop"])
        let afterCancel = publishedValues
        let stepsAtCancel = steps
        settle(1.0)
        XCTAssertEqual(publishedValues, afterCancel, "Nothing is published after a cancel")
        XCTAssertEqual(steps, stepsAtCancel)
        XCTAssertLessThan(stepsAtCancel, plan.steps.count, "The count was cancelled before its end")
        XCTAssertTrue(counter.lighting.isEmpty)
        XCTAssertEqual(answers, [false], "And the completion is not called a second time")
        watching.cancel()
    }

    func testAWaveOfFourTensPublishesExactlyFourStepsAndIsNotEndedByCancel() {
        let counter = CountAlong()
        let card = "test.card"
        var pulses: [BeadLighting] = []
        let over = expectation(description: "the wave has run to its end")
        over.assertForOverFulfill = false
        let watching = counter.$lighting.dropFirst().sink { lighting in
            if let light = lighting[card], !light.pulse.isEmpty { pulses.append(light) }
            if lighting[card] == nil, !pulses.isEmpty { over.fulfill() }
        }
        counter.wave(TonePlan.tensWave(track: card, tens: 4))
        counter.cancel()
        XCTAssertEqual(counter.lighting[card]?.pulse, 0..<10, "cancel() is for counts and flourishes, not for the chooser's waves")
        settle(0.5)
        counter.cancel()
        XCTAssertNotNil(counter.lighting[card], "A second cancel in the middle of the wave leaves it alone as well")
        wait(for: [over], timeout: 20)

        XCTAssertEqual(pulses.map(\.pulse), [0..<10, 10..<20, 20..<30, 30..<40], "One step per ten, and no more")
        XCTAssertEqual(pulses.map(\.lit), [10, 20, 30, 40])
        XCTAssertTrue(pulses.allSatisfy { !$0.dims }, "A wave dims nothing")
        XCTAssertTrue(counter.lighting.isEmpty)
        XCTAssertTrue(counter.runningTracks.isEmpty, "A wave is no count")
        watching.cancel()
    }

    func testCancelAllEndsAWave() {
        let counter = CountAlong()
        let card = "test.card"
        var publishedValues = 0
        let watching = counter.$lighting.dropFirst().sink { _ in publishedValues += 1 }
        counter.wave(TonePlan.tensWave(track: card, tens: 10))
        XCTAssertNotNil(counter.lighting[card])
        counter.cancelAll()
        XCTAssertTrue(counter.lighting.isEmpty, "Resetting the stage ends the waves too")
        let afterCancel = publishedValues
        settle(0.8)
        XCTAssertEqual(publishedValues, afterCancel, "No pulse of the ended wave follows")
        watching.cancel()
    }

    func testACountThatStartsOnATrackOwnsItsLighting() {
        // A flourish is motion and nothing else, so the calm test host shows none: what can be asserted here is
        // that asking for one publishes nothing, and that the count which follows has the track to itself.
        XCTAssertTrue(GardenStage.isFrozen)
        let counter = CountAlong()
        let plan = TonePlan.countAlong([CountTrack(id: track, segments: [8, 6])], columns: 5)
        var undimmed = 0
        let watching = counter.$lighting.dropFirst().sink { [track] lighting in
            if lighting[track]?.dims == false { undimmed += 1 }
        }
        counter.flourish(for: plan)
        XCTAssertTrue(counter.lighting.isEmpty, "The host is calm: a flourish is not shown")
        counter.run(plan, start: .now, soundOn: false, automatic: false)
        XCTAssertEqual(counter.lighting[track]?.dims, true, "The lighting of the track is the count's")
        XCTAssertEqual(counter.lighting[track]?.pulse, plan.steps.first?.pulse)
        settle(0.5)
        XCTAssertEqual(counter.lighting[track]?.dims, true)
        XCTAssertEqual(undimmed, 0, "Nothing but the count wrote to the track while it ran")
        counter.cancelAll()
        XCTAssertTrue(counter.lighting.isEmpty)
        watching.cancel()
    }

    /// The child taps the dots while the count of a solve still waits (for its date, or for the success
    /// sentence). Replacing that count would cost its notes and the guide's answer, so the tap hurries it instead.
    func testARequestWhileASolvesCountWaitsHurriesThatCountInsteadOfReplacingIt() {
        NorwegianVoice.shared.stop()
        settle(0.4)                                   // the hold after a stop: the voice counts as idle again
        let counter = CountAlong()
        let plan = TonePlan.countAlong([CountTrack(id: track, segments: [14])], columns: 5)
        var solveAnswers: [Bool] = []
        var tapAnswers: [Bool] = []
        let finished = expectation(description: "the count of the solve has run")
        counter.run(plan, start: .afterSpeech(notBefore: Date().addingTimeInterval(8)), soundOn: false, automatic: true) {
            solveAnswers.append($0)
            finished.fulfill()
        }
        XCTAssertTrue(counter.runningTracks.isEmpty, "A count that waits holds no track")
        XCTAssertTrue(counter.lighting.isEmpty, "And lights nothing")

        // A request that would count nothing (a group without dots) leaves the waiting count alone.
        let nothing = TonePlan.countAlong([CountTrack(id: track, segments: [0])], columns: 5)
        XCTAssertTrue(nothing.steps.isEmpty)
        counter.run(nothing, start: .now, soundOn: false, automatic: false) { tapAnswers.append($0) }
        XCTAssertEqual(tapAnswers, [false])
        XCTAssertEqual(solveAnswers, [], "The count of the solve still waits")
        XCTAssertTrue(counter.runningTracks.isEmpty)

        // A request for the same track, now.
        counter.run(TonePlan.countAlong([CountTrack(id: track, segments: [14])], columns: 5),
                    start: .now, soundOn: false, automatic: false) { tapAnswers.append($0) }
        XCTAssertEqual(tapAnswers, [false, false], "The request does not become a count of its own")
        XCTAssertEqual(solveAnswers, [], "And it does not end the count of the solve")
        XCTAssertEqual(counter.runningTracks, [track], "That count begins at once: it no longer waits for its date")
        XCTAssertEqual(counter.lighting[track]?.dims, true)
        wait(for: [finished], timeout: 20)
        XCTAssertEqual(solveAnswers, [true], "It runs to its end, so that what follows it is not lost")
        counter.cancelAll()
    }

    func testARequestForAnotherTrackReplacesAWaitingCount() {
        let counter = CountAlong()
        var solveAnswers: [Bool] = []
        counter.run(TonePlan.countAlong([CountTrack(id: track, segments: [14])], columns: 5),
                    start: .afterSpeech(notBefore: Date().addingTimeInterval(8)), soundOn: false, automatic: true) {
            solveAnswers.append($0)
        }
        let other = "test.other"
        counter.run(TonePlan.countAlong([CountTrack(id: other, segments: [3])], columns: 5),
                    start: .now, soundOn: false, automatic: false)
        XCTAssertEqual(solveAnswers, [false], "There is one count at a time: a count on another frame takes its place")
        XCTAssertEqual(counter.runningTracks, [other])
        counter.cancelAll()
    }
}

/// The stage belongs to the screen that appeared last. A screen that disappears half a second
/// after the next one has appeared must not take that screen's count or effect away with it.
final class StageOwnershipTests: XCTestCase {
    private let track = "test.frame"

    /// A stage that two screens have claimed one after the other, with a silent count running and an effect on
    /// it. In the frozen host a solve starts neither, so the count is asked for and the effect is the island's
    /// wave, the one effect that is set there.
    private func busyStage() -> (stage: GardenStage, leaving: Int, current: Int) {
        let stage = GardenStage()
        let leaving = stage.claim()
        let current = stage.claim()
        stage.counter.run(TonePlan.countAlong([CountTrack(id: track, segments: [40])], columns: 5),
                          start: .now, soundOn: false, automatic: false)
        stage.islandBloomed()
        return (stage, leaving, current)
    }

    func testAnOldEpochLeavesTheRunningCountAndTheEffectAlone() {
        let (stage, leaving, current) = busyStage()
        XCTAssertNotEqual(leaving, current, "Every claim is a new epoch")
        XCTAssertEqual(stage.epoch, current)
        XCTAssertEqual(stage.counter.runningTracks, [track])
        XCTAssertNotNil(stage.effect)

        stage.reset(ifEpoch: leaving)
        stage.newPuzzle(ifEpoch: leaving)
        XCTAssertEqual(stage.counter.runningTracks, [track], "The screen that left cannot stop the next screen's count")
        XCTAssertEqual(stage.counter.lighting[track]?.dims, true)
        XCTAssertNotNil(stage.effect, "Nor take its effect away")
        XCTAssertEqual(stage.epoch, current, "And it does not become the owner again")
        stage.reset()
    }

    func testTheCurrentEpochClearsTheCountAndTheEffect() {
        let (stage, _, current) = busyStage()
        stage.reset(ifEpoch: current)
        XCTAssertTrue(stage.counter.runningTracks.isEmpty)
        XCTAssertTrue(stage.counter.lighting.isEmpty)
        XCTAssertNil(stage.effect)
        XCTAssertEqual(stage.epoch, current, "A reset is no claim")
    }

    /// The map calls for the island's wave from a timetable. Half a second passes between a tap on a stone and the
    /// end of that timetable, and the stone's task has the stage by then.
    func testTheIslandsWaveStaysOffATasksStage() {
        let stage = GardenStage()
        _ = stage.beginTask(StageContext(guide: .butterfly, rewardFree: false, host: nil))
        stage.islandBloomed()
        XCTAssertNil(stage.effect, "Nothing decorative moves while a task is open")
        _ = stage.beginTask(StageContext(guide: nil, rewardFree: true, host: nil))
        stage.islandBloomed()
        XCTAssertNil(stage.effect, "Nor on a screen that is free of rewards")
        _ = stage.claim()
        stage.islandBloomed()
        XCTAssertNotNil(stage.effect, "On a screen without a task the wave is put on stage")
        stage.reset()
        XCTAssertNil(stage.effect)
    }

    func testARewardFreeTaskStartsAtWorking() {
        let stage = GardenStage()
        let epoch = stage.beginTask(StageContext(guide: nil, rewardFree: true, host: nil))
        XCTAssertEqual(epoch, stage.epoch)
        XCTAssertEqual(stage.phase, .working, "A screen without a task to solve never sounds fresh")
        XCTAssertTrue(stage.context.rewardFree)
        stage.noteOutcome(.solved)
        XCTAssertEqual(stage.phase, .working, "And nothing it reports moves its phase")
        stage.reset()
    }

    func testAWrongAnswerLeavesThePhase() {
        let stage = GardenStage()
        let epoch = stage.beginTask(StageContext())
        XCTAssertEqual(stage.phase, .fresh)
        for outcome in [AnswerOutcome.incorrect, .rejected, .ignored] {
            stage.noteOutcome(outcome)
            XCTAssertEqual(stage.phase, .fresh, "\(outcome) must not move a fresh task")
        }
        stage.noteOutcome(.progress)
        XCTAssertEqual(stage.phase, .working)
        stage.noteOutcome(.incorrect)
        XCTAssertEqual(stage.phase, .working, "A wrong answer leaves a task that is in work where it is")
        stage.noteOutcome(.solved)
        XCTAssertEqual(stage.phase, .solved)
        stage.noteOutcome(.incorrect)
        XCTAssertEqual(stage.phase, .solved)
        stage.newPuzzle(ifEpoch: epoch)
        XCTAssertEqual(stage.phase, .fresh, "The next puzzle starts fresh")
        stage.reset()
    }
}
