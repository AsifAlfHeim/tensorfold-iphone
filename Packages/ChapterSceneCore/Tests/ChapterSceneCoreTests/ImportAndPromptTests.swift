import XCTest
@testable import ChapterSceneCore

final class ImporterTests: XCTestCase {
    func testPastedTextWithBlankLinesJoinsHardWrappedLines() {
        let text = "\r\n\r\nThe tide was\r\nlow.\r\n\r\nMara waited.\r\n***\r\nNight fell.\r\n\r\n"
        XCTAssertEqual(ChapterImporter.paragraphs(from: text), ["The tide was low.", "Mara waited.", "***", "Night fell."])
    }

    func testTextWithoutBlankLinesIsOneParagraphPerLine() {
        XCTAssertEqual(ChapterImporter.paragraphs(from: "One.\nTwo.\n"), ["One.", "Two."])
    }

    func testTitleDefaultsToFirstWordsAndIDFollowsTheText() throws {
        let one = try ChapterImporter.fromText("The boat left the harbor before anyone woke.")
        XCTAssertEqual(one.title, "The boat left the harbor before")
        XCTAssertEqual(one.id, try ChapterImporter.fromText("The boat left the harbor before anyone woke.", title: "x").id)
        XCTAssertNotEqual(one.id, try ChapterImporter.fromText("The boat left the harbor before anyone rose.").id)
        XCTAssertEqual(one.id.count, 16)
    }

    func testEmptyAndSeparatorOnlyTextIsRefused() {
        for text in ["", "  \n\n ", "* * *"] {
            XCTAssertThrowsError(try ChapterImporter.fromText(text)) { XCTAssertEqual($0 as? ChapterImportError, .empty) }
        }
    }

    func testTextFileEncodingsAndTitle() throws {
        let utf16 = "A grey morning.".data(using: .utf16)!
        XCTAssertEqual(try ChapterImporter.chapters(data: utf16, filename: "dir/Morning.txt")[0].title, "Morning")
        let bom = Data([0xEF, 0xBB, 0xBF]) + Data("Fog.".utf8)
        XCTAssertEqual(try ChapterImporter.chapters(data: bom, filename: "a.txt")[0].paragraphs, ["Fog."])
        XCTAssertEqual(try ChapterImporter.decodeText(Data([0x63, 0x61, 0x66, 0xE9])), "café")
        XCTAssertThrowsError(try ChapterImporter.decodeText(Data([0x00, 0xC3, 0x28])))
    }

    func testInflateMatchesZlibForEveryBlockType() throws {
        let plain = Fixtures.data(Fixtures.plain)
        for packed in [Fixtures.dynamicDeflate, Fixtures.fixedDeflate, Fixtures.storedDeflate] {
            let out = try Inflate.inflate([UInt8](Fixtures.data(packed)), limit: 1 << 20)
            XCTAssertEqual(Data(out), plain)
        }
    }

    func testInflateStopsAtTheLimitAndOnTruncation() {
        let packed = [UInt8](Fixtures.data(Fixtures.dynamicDeflate))
        XCTAssertThrowsError(try Inflate.inflate(packed, limit: 100))
        XCTAssertThrowsError(try Inflate.inflate(Array(packed.prefix(packed.count / 2)), limit: 1 << 20))
    }

    func testEpubChaptersFollowTheSpineAndSkipNavAndTitlePages() throws {
        let chapters = try ChapterImporter.chapters(data: Fixtures.data(Fixtures.epub), filename: "Book.EPUB")
        XCTAssertEqual(chapters.map(\.title), ["The First Night", "The Second Night"])
        XCTAssertEqual(chapters[1].paragraphs.count, 3)
        XCTAssertEqual(chapters[1].paragraphs.last, "“Wait,” she said & left.")
    }

    func testEncryptedChaptersAreReportedButObfuscatedFontsAreNot() throws {
        XCTAssertThrowsError(try ChapterImporter.epub(Fixtures.data(Fixtures.protectedEpub))) {
            XCTAssertEqual($0 as? ChapterImportError, .protected)
        }
        XCTAssertEqual(try ChapterImporter.epub(Fixtures.data(Fixtures.obfuscatedFontEpub)).count, 2)
    }

    func testBrokenEpubIsUnreadableNotACrash() {
        let whole = Fixtures.data(Fixtures.epub)
        for data in [Data(), Data("not a zip at all, only words".utf8), whole.prefix(whole.count / 2), whole.suffix(60)] {
            XCTAssertThrowsError(try ChapterImporter.epub(Data(data)))
        }
    }

    func testRelativePathsInsideTheArchive() {
        XCTAssertEqual(ChapterImporter.resolve("OEBPS/./text/../../a.xhtml"), "a.xhtml")
        XCTAssertEqual(ChapterImporter.resolve("../../a"), "a")
    }
}

final class SegmenterTests: XCTestCase {
    private func paragraph(_ words: Int, _ tag: String = "w") -> String {
        (0..<words).map { "\(tag)\($0)" }.joined(separator: " ")
    }

    func testBeatsAreOrderedStableAndCoverEveryWord() {
        let chapter = Chapter(title: "t", paragraphs: (0..<12).map { paragraph(60, "p\($0)-") })
        let beats = SceneSegmenter.segment(chapter)
        XCTAssertEqual(beats, SceneSegmenter.segment(chapter))
        XCTAssertEqual(beats.map(\.index), Array(0..<beats.count))
        XCTAssertEqual(beats.count, 4)
        XCTAssertEqual(beats.map { $0.paragraphs }, [0...2, 3...5, 6...8, 9...11])
        XCTAssertEqual(Set(beats.map(\.id)).count, beats.count)
        XCTAssertTrue(beats[0].id.hasPrefix("000-"))
        XCTAssertEqual(beats.flatMap { $0.text.split(whereSeparator: \.isWhitespace) }.count, chapter.wordCount)
    }

    func testSeparatorsBreakScenes() {
        let chapter = Chapter(title: "t", paragraphs: ["Short one.", "* * *", "Short two.", "⁂", "Short three."])
        XCTAssertEqual(SceneSegmenter.segment(chapter).map(\.text), ["Short one.", "Short two.", "Short three."])
        XCTAssertFalse(SceneSegmenter.isSeparator("Yes - no."))
    }

    func testAnOversizedParagraphIsSharedBetweenBeats() {
        let long = (0..<40).map { _ in paragraph(20) + "." }.joined(separator: " ")
        let beats = SceneSegmenter.segment(Chapter(title: "t", paragraphs: [long, "End."]))
        XCTAssertGreaterThan(beats.count, 2)
        XCTAssertTrue(beats.allSatisfy { $0.text.split(whereSeparator: \.isWhitespace).count <= 320 })
        XCTAssertTrue(beats.dropLast().allSatisfy { $0.paragraphs == 0...0 })
        let unbroken = SceneSegmenter.segment(Chapter(title: "t", paragraphs: [paragraph(900)]))
        XCTAssertEqual(unbroken.count, 3)
    }

    func testBeatForParagraph() {
        let chapter = Chapter(title: "t", paragraphs: ["One.", "***", "Two.", "***"])
        let beats = SceneSegmenter.segment(chapter)
        XCTAssertEqual((0..<4).map { SceneSegmenter.beatIndex(forParagraph: $0, in: beats) }, [0, 1, 1, 1])
        XCTAssertEqual(SceneSegmenter.beatIndex(forParagraph: 3, in: []), 0)
    }
}

final class PromptTests: XCTestCase {
    private let chapter = Chapter(title: "t", paragraphs: [
        "\"I do not know,\" said Mara. She thought about it for a while.",
        "Mara walked along the grey shore at dusk with a lantern while Tobias watched the sea. "
            + "Tobias did not speak. The Tobias family had never spoken much.",
    ])

    func testPromptIsStyleLockedShortAndPicturable() {
        let beat = SceneSegmenter.segment(chapter)[0]
        for style in SceneStyle.allCases {
            let prompt = ScenePromptBuilder.prompt(for: beat, chapter: chapter, style: style)
            XCTAssertTrue(prompt.positive.hasPrefix(style.promptPrefix))
            XCTAssertTrue(prompt.positive.contains("grey shore at dusk"))
            XCTAssertLessThanOrEqual(prompt.positive.split(separator: " ").count, 55)
            XCTAssertTrue(prompt.negative.contains("nsfw"))
        }
    }

    func testCharacterNotesAppearOnlyWhenTheCharacterDoes() {
        let notes = CharacterNote.parse("Mara: red coat, black braid\nnonsense\nIlse: white hair\n: x\nTobias:")
        XCTAssertEqual(notes.map(\.name), ["Mara", "Ilse"])
        let prompt = ScenePromptBuilder.prompt(for: SceneSegmenter.segment(chapter)[0], chapter: chapter,
                                               style: .ink, notes: notes)
        XCTAssertTrue(prompt.positive.hasSuffix("Mara is red coat, black braid"))
        XCTAssertFalse(prompt.positive.contains("Ilse"))
    }

    func testEachSceneHasItsOwnSeedCountedFromTheChapterSeed() {
        let long = Chapter(title: "t", paragraphs: ["The ship sailed.", "***", "Snow fell on the town."])
        let beats = SceneSegmenter.segment(long)
        XCTAssertEqual(beats.count, 2)
        let seeds = beats.map { ScenePromptBuilder.prompt(for: $0, chapter: long, style: .ink).seed }
        let chapterSeed = UInt32(truncatingIfNeeded: StableHash.fnv1a(long.id + "/ink"))
        XCTAssertEqual(seeds, [chapterSeed &+ 1, chapterSeed &+ 2])
        XCTAssertEqual(seeds, beats.map { ScenePromptBuilder.seed(for: $0, chapter: long, style: .ink) })
        XCTAssertNotEqual(seeds[0], ScenePromptBuilder.seed(for: beats[0], chapter: long, style: .watercolor))
    }

    func testRedrawingASceneChangesOnlyItsSeedAndIsStable() {
        let long = Chapter(title: "t", paragraphs: ["The ship sailed.", "***", "Snow fell on the town."])
        let beat = SceneSegmenter.segment(long)[0]
        func prompt(_ reroll: Int) -> ScenePrompt {
            ScenePromptBuilder.prompt(for: beat, chapter: long, style: .ink, reroll: reroll)
        }
        XCTAssertEqual(prompt(2), prompt(2))
        XCTAssertEqual(Set((0..<5).map { prompt($0).seed }).count, 5)
        XCTAssertEqual(prompt(1).seed, prompt(0).seed &+ ScenePromptBuilder.rerollStride)
        XCTAssertEqual(prompt(1).positive, prompt(0).positive)
        XCTAssertEqual(prompt(1).negative, prompt(0).negative)
    }

    func testSeedWrapsInsteadOfOverflowing() {
        XCTAssertEqual(ScenePromptBuilder.seed(chapterSeed: .max, sceneIndex: 0, reroll: 0), 0)
        XCTAssertEqual(ScenePromptBuilder.seed(chapterSeed: .max - 1, sceneIndex: 3, reroll: 0), 2)
        XCTAssertEqual(ScenePromptBuilder.seed(chapterSeed: .max, sceneIndex: 0, reroll: 2),
                       ScenePromptBuilder.rerollStride &* 2)
    }

    func testSeedCountsScenesFromOneAndTreatsNegativeRerollsAsZero() {
        XCTAssertEqual(ScenePromptBuilder.seed(chapterSeed: 10, sceneIndex: 0, reroll: 0), 11)
        XCTAssertEqual(ScenePromptBuilder.seed(chapterSeed: 10, sceneIndex: 4, reroll: 0), 15)
        XCTAssertEqual(ScenePromptBuilder.seed(chapterSeed: 10, sceneIndex: 4, reroll: -3),
                       ScenePromptBuilder.seed(chapterSeed: 10, sceneIndex: 4, reroll: 0))
        XCTAssertEqual(ScenePromptBuilder.seed(chapterSeed: 10, sceneIndex: 4, reroll: 2),
                       15 &+ ScenePromptBuilder.rerollStride &* 2)
    }

    func testSeedWrapCoversSceneNumberAndLargeRerolls() {
        XCTAssertEqual(ScenePromptBuilder.seed(chapterSeed: .max, sceneIndex: 1, reroll: 0), 1)
        XCTAssertEqual(ScenePromptBuilder.seed(chapterSeed: .max, sceneIndex: 1, reroll: 1),
                       1 &+ ScenePromptBuilder.rerollStride)
        XCTAssertEqual(ScenePromptBuilder.seed(chapterSeed: .max, sceneIndex: 0, reroll: Int(UInt32.max)),
                       0 &- ScenePromptBuilder.rerollStride)
    }

    func testEverySceneOfAChapterAndItsRerollsHaveDistinctSeeds() {
        let long = Chapter(title: "t", paragraphs: (0..<4).flatMap { ["The ship sailed \($0).", "***"] })
        let beats = SceneSegmenter.segment(long)
        XCTAssertEqual(beats.count, 4)
        var seeds: [UInt32] = []
        for beat in beats {
            for reroll in 0..<3 {
                seeds.append(ScenePromptBuilder.seed(for: beat, chapter: long, style: .watercolor, reroll: reroll))
            }
        }
        XCTAssertEqual(Set(seeds).count, seeds.count)
    }

    func testRecurringNamesIgnoreSentenceStarters() {
        XCTAssertEqual(ScenePromptBuilder.recurringNames(in: chapter), ["Tobias", "Mara"])
    }

    func testSentenceSplittingKeepsClosingQuotes() {
        XCTAssertEqual(SceneSegmenter.sentences(in: "\"Go.\" He went… Then? 3.5 miles"),
                       ["\"Go.\"", "He went…", "Then?", "3.5 miles"])
    }
}
