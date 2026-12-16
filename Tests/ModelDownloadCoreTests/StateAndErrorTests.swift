import XCTest
@testable import ModelDownloadCore

/// State transitions, resume/cancel, size and checksum mismatches, disk-space decisions and user-facing error
/// messages. Everything uses files under a scratch directory and fake option closures: no server, no network.
final class StateAndErrorTests: XCTestCase {
    private var downloaders: [ModelDownloader] = []

    override func tearDown() {
        downloaders.forEach { $0.shutdown() }
        downloaders.removeAll()
        super.tearDown()
    }

    private func scratch(_ name: String = #function) throws -> URL {
        let root = ProcessInfo.processInfo.environment["TF_TEST_SCRATCH"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory
        let dir = root.appendingPathComponent("state-" + name.filter { $0.isLetter || $0.isNumber } + "-" + UUID().uuidString.prefix(8))
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func makeDownloader(manifest: ModelManifest, documents: URL,
                                _ change: (inout ModelDownloader.Options) -> Void = { _ in }) -> ModelDownloader {
        var options = ModelDownloader.Options()
        options.continueOnRestore = false
        options.retryDelay = { _ in 0 }
        options.callbackQueue = DispatchQueue(label: "state.tests.callbacks")
        options.freeBytes = { _ in Int64.max / 4 }
        change(&options)
        let downloader = ModelDownloader(manifest: manifest, documents: documents, options: options)
        downloaders.append(downloader)
        return downloader
    }

    private func waitUntil(_ what: String, timeout: TimeInterval = 2,
                           file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline {
                XCTFail("timed out waiting for: \(what)", file: file, line: line)
                return
            }
            Thread.sleep(forTimeInterval: 0.005)
        }
    }

    private func sha256(of data: Data, in dir: URL) throws -> String {
        let url = dir.appendingPathComponent("sha-" + UUID().uuidString)
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return try XCTUnwrap(FileHasher.sha256Hex(of: url))
    }

    // MARK: Saved download state

    func testDownloadStateRoundTripAndUnreadableState() throws {
        let dir = try scratch()
        let m = try ModelManifest.parse(UnitTests.manifestJSON())
        let store = ModelStore(manifest: m, documents: dir)
        XCTAssertNil(store.readState())
        try store.preparePartial()

        let paused = DownloadState(revision: m.revision, allowCellular: true, paused: true, message: "Waiting for Wi-Fi")
        try store.writeState(paused)
        XCTAssertEqual(store.readState(), paused)

        let running = DownloadState(revision: m.revision, allowCellular: false, paused: false)
        try store.writeState(running)
        XCTAssertEqual(store.readState(), running)
        XCTAssertNil(store.readState()?.message)

        try Data("not json".utf8).write(to: store.stateURL)
        XCTAssertNil(store.readState(), "an unreadable state file is treated as no state")
    }

    // MARK: Downloader restore and start transitions

    func testRestoreWithoutPartialIsIdleAndResumeReportsNothingToResume() throws {
        let dir = try scratch()
        let m = try ModelManifest.parse(UnitTests.manifestJSON())
        let d = makeDownloader(manifest: m, documents: dir)
        d.restoreAndWait()
        let s = d.snapshot
        XCTAssertEqual(s.phase, .idle)
        XCTAssertEqual(s.totalBytes, m.totalBytes)
        XCTAssertEqual(s.doneBytes, 0)
        XCTAssertEqual(s.fileCount, m.files.count)
        XCTAssertEqual(s.filesDone, 0)
        XCTAssertEqual(s.fraction, 0)
        XCTAssertNil(s.currentFile)
        XCTAssertEqual(s.currentFileNumber, 0)
        XCTAssertFalse(s.isBusy)
        XCTAssertFalse(s.allowCellular)
        XCTAssertEqual(d.resume(), .failed("nothing to resume"))
        XCTAssertFalse(d.store.partialExists)
        XCTAssertFalse(d.store.finalExists)
    }

    func testRestoreWithFinishedFolderIsInstalledAndProtectedFromCancel() throws {
        let dir = try scratch()
        let m = try ModelManifest.parse(UnitTests.manifestJSON())
        let store = ModelStore(manifest: m, documents: dir)
        try FileManager.default.createDirectory(at: store.finalDir, withIntermediateDirectories: true)
        try Data("done".utf8).write(to: store.finalDir.appendingPathComponent("marker"))

        let d = makeDownloader(manifest: m, documents: dir)
        d.restoreAndWait()
        let s = d.snapshot
        XCTAssertEqual(s.phase, .installed)
        XCTAssertEqual(s.doneBytes, m.totalBytes)
        XCTAssertEqual(s.filesDone, m.files.count)
        XCTAssertEqual(s.fraction, 1)
        XCTAssertFalse(s.isBusy)
        XCTAssertNil(s.currentFile)
        XCTAssertEqual(d.start(allowCellular: false), .alreadyInstalled)
        XCTAssertEqual(d.resume(), .alreadyInstalled)

        d.cancel()
        XCTAssertEqual(d.snapshot.phase, .installed, "cancel never removes a finished model")
        XCTAssertTrue(store.finalExists)

        try d.deleteInstalled()
        XCTAssertEqual(d.snapshot.phase, .idle)
        XCTAssertEqual(d.snapshot.doneBytes, 0)
        XCTAssertEqual(d.snapshot.filesDone, 0)
        XCTAssertFalse(store.finalExists)
        XCTAssertNoThrow(try d.deleteInstalled(), "deleting an absent model is not an error")
    }

    func testRestorePausedStateKeepsProgressAndCellularChoice() throws {
        let dir = try scratch()
        let m = try ModelManifest.parse(UnitTests.manifestJSON())
        let store = ModelStore(manifest: m, documents: dir)
        try store.preparePartial()
        try Data(count: 7).write(to: store.partURL(0))
        try store.writeState(DownloadState(revision: m.revision, allowCellular: true, paused: true))

        let d = makeDownloader(manifest: m, documents: dir)
        d.restoreAndWait()
        let s = d.snapshot
        XCTAssertEqual(s.phase, .paused)
        XCTAssertEqual(s.allowCellular, true)
        XCTAssertEqual(s.doneBytes, 7)
        XCTAssertEqual(s.currentFile, "config.json")
        XCTAssertEqual(s.currentFileNumber, 1)
        XCTAssertEqual(s.currentFileBytes, 7)
        XCTAssertEqual(s.currentFileSize, 10)
        XCTAssertEqual(d.store.readState()?.paused, true)
        XCTAssertTrue(d.store.partialExists, "a paused launch keeps what it downloaded")
    }

    func testRestoreStoredFailureMessageBecomesFailedPhase() throws {
        let dir = try scratch()
        let m = try ModelManifest.parse(UnitTests.manifestJSON())
        let store = ModelStore(manifest: m, documents: dir)
        try store.preparePartial()
        try Data(count: 5).write(to: store.partURL(0))
        let why = "The download stopped: the file was not found on the server."
        try store.writeState(DownloadState(revision: m.revision, allowCellular: true, paused: true, message: why))

        let d = makeDownloader(manifest: m, documents: dir)
        d.restoreAndWait()
        XCTAssertEqual(d.snapshot.phase, .failed(why))
        XCTAssertEqual(d.snapshot.allowCellular, true)
        XCTAssertEqual(d.snapshot.doneBytes, 5)
        XCTAssertFalse(d.snapshot.isBusy)
        XCTAssertEqual(d.store.readState()?.message, why)
    }

    func testRestoreInterruptedDownloadStaysPausedWhenContinueOnRestoreIsOff() throws {
        let dir = try scratch()
        let m = try ModelManifest.parse(UnitTests.manifestJSON())
        let store = ModelStore(manifest: m, documents: dir)
        try store.preparePartial()
        try Data(count: 7).write(to: store.partURL(0))
        try store.writeState(DownloadState(revision: m.revision, allowCellular: true, paused: false, message: "ignored while not paused"))

        let d = makeDownloader(manifest: m, documents: dir) { $0.continueOnRestore = false }
        d.restoreAndWait()
        XCTAssertEqual(d.snapshot.phase, .paused)
        XCTAssertEqual(d.snapshot.allowCellular, true)
        XCTAssertEqual(d.snapshot.doneBytes, 7)
        XCTAssertNil(d.snapshot.phase.failureMessage, "an old message is not shown for a clean interruption")
        XCTAssertEqual(d.store.readState()?.paused, false, "restore alone does not rewrite the state file")
    }

    func testRestoreDiscardsPartialFromAnotherRevisionOrWithoutState() throws {
        // Another revision: the old pieces do not belong to this manifest.
        do {
            let dir = try scratch()
            let m = try ModelManifest.parse(UnitTests.manifestJSON())
            let store = ModelStore(manifest: m, documents: dir)
            try store.preparePartial()
            try Data(count: 4).write(to: store.partURL(0))
            try store.writeState(DownloadState(revision: String(repeating: "f", count: 40), allowCellular: false, paused: true))
            let d = makeDownloader(manifest: m, documents: dir)
            d.restoreAndWait()
            XCTAssertEqual(d.snapshot.phase, .idle)
            XCTAssertEqual(d.snapshot.doneBytes, 0)
            XCTAssertFalse(store.partialExists)
            XCTAssertFalse(store.finalExists)
        }
        // No state file, and no state file that can be read.
        for corrupt in [false, true] {
            let dir = try scratch(corrupt ? "corrupt" : "nostate")
            let m = try ModelManifest.parse(UnitTests.manifestJSON())
            let store = ModelStore(manifest: m, documents: dir)
            try store.preparePartial()
            try Data(count: 4).write(to: store.partURL(0))
            if corrupt { try Data("{".utf8).write(to: store.stateURL) }
            let d = makeDownloader(manifest: m, documents: dir)
            d.restoreAndWait()
            XCTAssertEqual(d.snapshot.phase, .idle)
            XCTAssertFalse(store.partialExists, "a partial folder without usable state is removed")
            XCTAssertFalse(store.finalExists)
        }
    }

    func testStartRefusesUnpinnedManifestWithoutTouchingDisk() throws {
        let dir = try scratch()
        let m = try ModelManifest.parse(UnitTests.manifestJSON(revision: "main"))
        XCTAssertFalse(m.isPinned)
        let d = makeDownloader(manifest: m, documents: dir)
        d.restoreAndWait()
        XCTAssertEqual(d.start(allowCellular: false), .notPinned)
        XCTAssertEqual(d.snapshot.phase, .idle)
        XCTAssertFalse(d.store.partialExists)
        XCTAssertFalse(d.store.finalExists)
    }

    func testStartRefusesWhenDiskIsTooSmallAndReportsExactNumbers() throws {
        let dir = try scratch()
        let m = try ModelManifest.parse(UnitTests.manifestJSON())
        var free: Int64? = 129
        let d = makeDownloader(manifest: m, documents: dir) { options in
            options.marginBytes = 100
            options.freeBytes = { _ in free }
        }
        d.restoreAndWait()
        // 30 bytes of model + 100 bytes of margin = 130 needed.
        XCTAssertEqual(d.spaceDecision(), .tooSmall(needed: 130, free: 129))
        XCTAssertEqual(d.start(allowCellular: false), .notEnoughSpace(needed: 130, free: 129))
        XCTAssertEqual(d.snapshot.phase, .idle)
        XCTAssertFalse(d.store.partialExists, "nothing was written when there is no room")
        XCTAssertFalse(d.store.finalExists)
        XCTAssertEqual(d.resume(), .failed("nothing to resume"))

        // Bytes already on disk are not needed a second time.
        try d.store.preparePartial()
        try Data(count: 10).write(to: d.store.partURL(0))
        free = 119
        XCTAssertEqual(d.spaceDecision(), .tooSmall(needed: 120, free: 119))
        XCTAssertEqual(d.start(allowCellular: false), .notEnoughSpace(needed: 120, free: 119))
        free = 120
        XCTAssertEqual(d.spaceDecision(), .fits(needed: 120, free: 120), "exactly enough room starts")
        XCTAssertNil(d.store.readState(), "a refused start never writes a state file")
    }

    func testStartReportsStorageFailure() throws {
        let dir = try scratch()
        let m = try ModelManifest.parse(UnitTests.manifestJSON())
        let notADirectory = dir.appendingPathComponent("file")
        try Data("x".utf8).write(to: notADirectory)
        let d = makeDownloader(manifest: m, documents: notADirectory)
        d.restoreAndWait()
        guard case .failed(let message) = d.start(allowCellular: false) else {
            return XCTFail("expected a storage failure")
        }
        XCTAssertTrue(message.hasPrefix("Could not write to the app's storage:"), message)
        XCTAssertEqual(d.snapshot.phase, .idle)
    }

    func testShutdownTurnsCommandsIntoStoppedFailure() throws {
        let dir = try scratch()
        let m = try ModelManifest.parse(UnitTests.manifestJSON())
        let d = makeDownloader(manifest: m, documents: dir)
        d.restoreAndWait()
        d.shutdown()
        XCTAssertEqual(d.start(allowCellular: false), .failed("stopped"))
        XCTAssertEqual(d.resume(), .failed("stopped"))
        d.restoreAndWait()
        XCTAssertEqual(d.snapshot.phase, .idle)
    }

    func testCancelDeletesPartialAndResetsSnapshot() throws {
        let dir = try scratch()
        let m = try ModelManifest.parse(UnitTests.manifestJSON())
        let d = makeDownloader(manifest: m, documents: dir)
        try d.store.preparePartial()
        try Data(count: 7).write(to: d.store.partURL(0))
        try d.store.writeState(DownloadState(revision: m.revision, allowCellular: true, paused: true))
        d.restoreAndWait()
        XCTAssertEqual(d.snapshot.phase, .paused)
        XCTAssertEqual(d.snapshot.doneBytes, 7)

        d.cancel()
        XCTAssertEqual(d.snapshot.phase, .idle)
        XCTAssertEqual(d.snapshot.doneBytes, 0)
        XCTAssertEqual(d.snapshot.filesDone, 0)
        XCTAssertEqual(d.snapshot.fraction, 0)
        XCTAssertNil(d.snapshot.currentFile)
        XCTAssertFalse(d.store.partialExists)
        XCTAssertFalse(d.store.finalExists)
        XCTAssertNil(d.store.readState())
        XCTAssertEqual(d.resume(), .failed("nothing to resume"))
        d.cancel()
        XCTAssertEqual(d.snapshot.phase, .idle, "cancel with nothing to remove is harmless")
    }

    func testSetAllowCellularPersistsStateOnlyWhenPartialExists() throws {
        let dir = try scratch()
        let m = try ModelManifest.parse(UnitTests.manifestJSON())
        let d = makeDownloader(manifest: m, documents: dir)
        try d.store.preparePartial()
        try d.store.writeState(DownloadState(revision: m.revision, allowCellular: false, paused: true))
        d.restoreAndWait()
        XCTAssertEqual(d.snapshot.phase, .paused)
        XCTAssertFalse(d.snapshot.allowCellular)

        d.setAllowCellular(true)
        waitUntil("cellular choice published") { d.snapshot.allowCellular }
        XCTAssertEqual(d.store.readState(), DownloadState(revision: m.revision, allowCellular: true, paused: true))

        let cleanDir = try scratch("celldry")
        let clean = makeDownloader(manifest: m, documents: cleanDir)
        clean.restoreAndWait()
        clean.setAllowCellular(true)
        waitUntil("cellular choice published without partial") { clean.snapshot.allowCellular }
        XCTAssertNil(clean.store.readState(), "no state is written before a download starts")
    }

    // MARK: Checksum and size mismatches

    func testChecksumHashingDetectsAChangedByte() throws {
        let dir = try scratch()
        let url = dir.appendingPathComponent("bytes.bin")
        let good = Data("hello world".utf8)
        try good.write(to: url)
        let expected = try XCTUnwrap(FileHasher.sha256Hex(of: url))
        XCTAssertEqual(expected.utf8.count, 64)
        XCTAssertTrue(expected.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102) })

        var bad = good
        bad[0] ^= 0x01
        try bad.write(to: url)
        let actual = try XCTUnwrap(FileHasher.sha256Hex(of: url))
        XCTAssertNotEqual(actual, expected, "one changed byte changes the checksum")
        XCTAssertNil(try FileHasher.sha256Hex(of: url) { true }, "a stopped check gives no verdict")
    }

    func testVerifiedFileWithWrongSizeIsRejectedOnPromote() throws {
        let dir = try scratch()
        let content = Data("0123456789".utf8)
        let hex = try sha256(of: content, in: dir)
        let files = #"[{"path":"config.json","size":10,"sha256":"\#(hex)"}]"#
        let m = try ModelManifest.parse(UnitTests.manifestJSON(files: files, total: 10))
        let store = ModelStore(manifest: m, documents: dir)
        try store.preparePartial()
        try content.write(to: store.partURL(0))
        try store.markVerified(0)
        XCTAssertTrue(store.isVerified(0))

        // A short file at the verified name is a size mismatch even though the name looks right.
        try Data("012345678".utf8).write(to: store.verifiedURL(0))
        XCTAssertFalse(store.isVerified(0))
        XCTAssertEqual(store.bytesPresent().total, 0)
        XCTAssertThrowsError(try store.promote()) { error in
            guard let promotion = error as? ModelStore.PromotionError,
                  case .notComplete(let path) = promotion else {
                return XCTFail("expected notComplete, got \(error)")
            }
            XCTAssertEqual(path, "config.json")
            XCTAssertEqual(promotion.errorDescription, "config.json is not complete")
        }
        XCTAssertFalse(store.finalExists)
        XCTAssertTrue(store.partialExists)

        // Putting the right size back makes the folder promotable again.
        try content.write(to: store.verifiedURL(0))
        XCTAssertTrue(store.isVerified(0))
        try store.promote()
        XCTAssertTrue(store.finalExists)
        XCTAssertEqual(try Data(contentsOf: store.finalDir.appendingPathComponent("config.json")), content)
    }

    func testPromotionErrorMessages() throws {
        XCTAssertEqual(ModelStore.PromotionError.notComplete("weights/a.bin").errorDescription, "weights/a.bin is not complete")
        XCTAssertEqual(ModelStore.PromotionError.folderInTheWay.errorDescription, "a folder with the model's name is already there")

        let dir = try scratch()
        let m = try ModelManifest.parse(UnitTests.manifestJSON())
        let store = ModelStore(manifest: m, documents: dir)
        try store.preparePartial()
        try Data(count: 10).write(to: store.partURL(0))
        try store.markVerified(0)
        try FileManager.default.createDirectory(at: store.partURL(1).deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 20).write(to: store.partURL(1))
        try store.markVerified(1)
        try FileManager.default.createDirectory(at: store.finalDir, withIntermediateDirectories: true)
        try Data("cable".utf8).write(to: store.finalDir.appendingPathComponent("config.json"))
        XCTAssertThrowsError(try store.promote()) { error in
            guard let promotion = error as? ModelStore.PromotionError,
                  case .folderInTheWay = promotion else {
                return XCTFail("expected folderInTheWay, got \(error)")
            }
            XCTAssertEqual(promotion.errorDescription, "a folder with the model's name is already there")
        }
        XCTAssertEqual(try Data(contentsOf: store.finalDir.appendingPathComponent("config.json")), Data("cable".utf8))
        XCTAssertTrue(store.partialExists)
    }

    // MARK: Server answer and manifest messages

    func testSegmentOutcomeStatusAndSizeMessages() {
        let asked = ByteRange(offset: 100, length: 100)
        let size: Int64 = 1000
        func decide(_ status: Int, _ header: String?, _ body: Int64) -> SegmentOutcome {
            SegmentOutcome.decide(status: status, contentRange: header, bodyBytes: body, requested: asked, fileSize: size)
        }
        XCTAssertEqual(decide(206, "bytes 100-199/1000", 100), .segment(asked))
        XCTAssertEqual(decide(206, nil, 100), .retry("the server sent an unclear answer"))
        XCTAssertEqual(decide(206, "bytes something", 100), .retry("the server sent an unclear answer"))
        XCTAssertEqual(decide(206, "bytes 100-199/2000", 100),
                       .fatal("the file on the server has a different size than expected"))
        XCTAssertEqual(decide(206, "bytes 101-200/1000", 100),
                       .retry("the server sent a different part than asked for"))
        XCTAssertEqual(decide(206, "bytes 100-1999/*", 100),
                       .retry("the server sent a different part than asked for"))
        XCTAssertEqual(decide(206, "bytes 100-199/1000", 99), .retry("a part arrived incomplete"))
        XCTAssertEqual(decide(206, "bytes 100-249/1000", 150), .retry("a part arrived incomplete"))
        XCTAssertEqual(decide(200, nil, 1000), .wholeFile)
        XCTAssertEqual(decide(200, nil, 999), .retry("a file arrived incomplete"))
        XCTAssertEqual(decide(200, nil, 1001), .retry("a file arrived incomplete"))
        for status in [401, 403] {
            XCTAssertEqual(decide(status, nil, 0), .fatal("the server refused the download"), "\(status)")
        }
        for status in [404, 410] {
            XCTAssertEqual(decide(status, nil, 0), .fatal("the file was not found on the server"), "\(status)")
        }
        for status in [408, 416, 425, 429, 500, 503, 599] {
            XCTAssertEqual(decide(status, nil, 0), .retry("the server answered with error \(status)"), "\(status)")
        }
        for status in [400, 418, 600] {
            XCTAssertEqual(decide(status, nil, 0), .fatal("the server answered with error \(status)"), "\(status)")
        }
    }

    func testManifestValidationMessages() {
        func problem(_ data: Data) -> ModelManifest.Problem? {
            do {
                _ = try ModelManifest.parse(data)
                return nil
            } catch let error as ModelManifest.Problem {
                return error
            } catch {
                return nil
            }
        }
        func changed(_ transform: (String) -> String, files: String? = nil, total: Int = 30,
                     folder: String = "demo", revision: String = UnitTests.revision, copies: String = "[]") -> Data {
            let text = String(decoding: UnitTests.manifestJSON(files: files, total: total, folder: folder,
                                                               revision: revision, copies: copies), as: UTF8.self)
            return Data(transform(text).utf8)
        }
        XCTAssertEqual(ModelManifest.Problem.invalid("bad folder name").errorDescription,
                       "The model list in the app is not valid: bad folder name")

        XCTAssertEqual(problem(Data("nope".utf8)), .invalid("it could not be read"))
        XCTAssertEqual(problem(changed { $0.replacingOccurrences(of: "\"schema\":1", with: "\"schema\":2") }),
                       .invalid("unknown format 2"))
        XCTAssertEqual(problem(changed({ $0 }, folder: "demo.partial")), .invalid("bad folder name"))
        XCTAssertEqual(problem(changed({ $0 }, folder: "a/b")), .invalid("bad folder name"))
        XCTAssertEqual(problem(changed { $0.replacingOccurrences(of: "\"repo\":\"owner/name\"", with: "\"repo\":\"owner\"") }),
                       .invalid("bad repo id"))
        XCTAssertEqual(problem(changed { $0.replacingOccurrences(of: "\"repo\":\"owner/name\"", with: "\"repo\":\"a/b/c\"") }),
                       .invalid("bad repo id"))
        XCTAssertEqual(problem(changed({ $0 }, revision: "bad/rev")), .invalid("bad revision"))
        XCTAssertEqual(problem(changed { $0.replacingOccurrences(of: UnitTests.revision, with: "") }),
                       .invalid("bad revision"))
        XCTAssertEqual(problem(changed({ $0 }, files: "[]", total: 0)), .invalid("no files"))
        XCTAssertEqual(problem(changed({ $0 }, files: #"[{"path":"../x","size":30,"sha256":"\#(UnitTests.hexA)"}]"#)),
                       .invalid("bad path ../x"))
        XCTAssertEqual(problem(changed({ $0 }, files: #"[{"path":"a//b","size":30,"sha256":"\#(UnitTests.hexA)"}]"#)),
                       .invalid("bad path a//b"))
        XCTAssertEqual(problem(changed({ $0 }, files: #"[{"path":"a/a/a/a/a/a/a/a/a","size":30,"sha256":"\#(UnitTests.hexA)"}]"#)),
                       .invalid("bad path a/a/a/a/a/a/a/a/a"))
        XCTAssertEqual(problem(changed({ $0 }, files: #"[{"path":"x","size":15,"sha256":"\#(UnitTests.hexA)"},{"path":"x","size":15,"sha256":"\#(UnitTests.hexA)"}]"#)),
                       .invalid("x is listed twice"))
        XCTAssertEqual(problem(changed({ $0 }, files: #"[{"path":"x","size":-1,"sha256":"\#(UnitTests.hexA)"}]"#, total: -1)),
                       .invalid("bad size for x"))
        XCTAssertEqual(problem(changed({ $0 }, files: #"[{"path":"x","size":30,"sha256":"abc"}]"#)),
                       .invalid("bad sha256 for x"))
        XCTAssertEqual(problem(changed({ $0 }, total: 31)), .invalid("the sizes do not add up to the total"))
        XCTAssertEqual(problem(changed({ $0 }, copies: #"[{"path":"t.json","from":"missing.json"}]"#)),
                       .invalid("t.json is a copy of a file that is not listed"))
        XCTAssertEqual(problem(changed({ $0 }, copies: #"[{"path":"config.json","from":"sub/big.bin"}]"#)),
                       .invalid("config.json is listed twice"))
        XCTAssertEqual(problem(changed({ $0 }, copies: #"[{"path":"../t.json","from":"config.json"}]"#)),
                       .invalid("bad path ../t.json"))
        XCTAssertNil(problem(UnitTests.manifestJSON()), "the valid fixture has no problem")
    }

    // MARK: Disk-space decisions

    func testSpaceDecisionBoundaries() {
        XCTAssertEqual(SpaceDecision.defaultMargin, 2 << 30)
        XCTAssertEqual(SpaceDecision.decide(bytesOnDisk: 100, alreadyThere: 0, margin: 0, free: 100),
                       .fits(needed: 100, free: 100))
        XCTAssertEqual(SpaceDecision.decide(bytesOnDisk: 100, alreadyThere: 0, margin: 0, free: 99),
                       .tooSmall(needed: 100, free: 99))
        XCTAssertEqual(SpaceDecision.decide(bytesOnDisk: 100, alreadyThere: 150, margin: 10, free: 10),
                       .fits(needed: 10, free: 10), "more on disk than the manifest asks for is not negative need")
        XCTAssertEqual(SpaceDecision.decide(bytesOnDisk: 100, alreadyThere: -20, margin: -5, free: 100),
                       .fits(needed: 100, free: 100), "negative progress and margin are treated as zero")
        XCTAssertEqual(SpaceDecision.decide(bytesOnDisk: 100, alreadyThere: 0, margin: 10, free: nil),
                       .unknown(needed: 110))
    }

    func testSpaceDecisionCountsCopiesAndBytesAlreadyPresent() throws {
        let dir = try scratch()
        let copies = #"[{"path":"alias.json","from":"config.json"}]"#
        let m = try ModelManifest.parse(UnitTests.manifestJSON(copies: copies))
        XCTAssertEqual(m.totalBytes, 30)
        XCTAssertEqual(m.bytesOnDisk, 40, "the copy of config.json takes another 10 bytes")
        let store = ModelStore(manifest: m, documents: dir)
        try store.preparePartial()
        try Data(count: 6).write(to: store.partURL(0))
        XCTAssertEqual(store.bytesPresent().total, 6)

        var free: Int64? = nil
        let d = makeDownloader(manifest: m, documents: dir) { options in
            options.marginBytes = 5
            options.freeBytes = { _ in free }
        }
        // 40 on disk - 6 already present + 5 margin = 39 needed.
        XCTAssertEqual(d.spaceDecision(), .unknown(needed: 39))
        free = 39
        XCTAssertEqual(d.spaceDecision(), .fits(needed: 39, free: 39))
        free = 38
        XCTAssertEqual(d.spaceDecision(), .tooSmall(needed: 39, free: 38))
    }

    // MARK: Store file lifecycle

    func testResetFileClearsPartsVerifiedFilesAndSegments() throws {
        let dir = try scratch()
        let m = try ModelManifest.parse(UnitTests.manifestJSON())
        let store = ModelStore(manifest: m, documents: dir)
        try store.preparePartial()
        try Data(count: 10).write(to: store.partURL(0))
        try store.markVerified(0)
        let tmp0 = dir.appendingPathComponent("seg0")
        try Data(count: 5).write(to: tmp0)
        try store.keepSegment(from: tmp0, index: 0, range: ByteRange(offset: 0, length: 5))
        try FileManager.default.createDirectory(at: store.partURL(1).deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 4).write(to: store.partURL(1))
        let tmp1 = dir.appendingPathComponent("seg1")
        try Data(count: 20).write(to: tmp1)
        try store.keepSegment(from: tmp1, index: 1, range: ByteRange(offset: 0, length: 20))

        store.resetFile(0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.verifiedURL(0).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.partURL(0).path))
        XCTAssertEqual(store.segmentsOnDisk()[0] ?? [], [])
        XCTAssertEqual(store.partSize(1), 4, "another file is untouched")
        XCTAssertEqual(store.segmentsOnDisk()[1] ?? [], [ByteRange(offset: 0, length: 20)])

        store.resetFile(1)
        XCTAssertEqual(store.partSize(1), 0)
        XCTAssertTrue(store.segmentsOnDisk().isEmpty)
        XCTAssertEqual(store.bytesPresent().total, 0)
    }

    func testKeepWholeFileDropsEarlierPiecesAndMarkVerifiedReplacesTheOldFile() throws {
        let dir = try scratch()
        let m = try ModelManifest.parse(UnitTests.manifestJSON())
        let store = ModelStore(manifest: m, documents: dir)
        try store.preparePartial()
        try Data(count: 3).write(to: store.partURL(0))
        let seg = dir.appendingPathComponent("seg")
        try Data(count: 5).write(to: seg)
        try store.keepSegment(from: seg, index: 0, range: ByteRange(offset: 0, length: 5))

        let wholeA = Data("AAAAAAAAAA".utf8)
        let tmpA = dir.appendingPathComponent("a")
        try wholeA.write(to: tmpA)
        try store.keepWholeFile(from: tmpA, index: 0)
        XCTAssertEqual(store.partSize(0), 10)
        XCTAssertEqual(store.segmentsOnDisk()[0] ?? [], [])
        XCTAssertEqual(try Data(contentsOf: store.partURL(0)), wholeA)
        try store.markVerified(0)
        XCTAssertTrue(store.isVerified(0))

        let wholeB = Data("BBBBBBBBBB".utf8)
        let tmpB = dir.appendingPathComponent("b")
        try wholeB.write(to: tmpB)
        try store.keepWholeFile(from: tmpB, index: 0)
        XCTAssertFalse(store.isVerified(0), "the old verified file was dropped")
        try store.markVerified(0)
        XCTAssertEqual(try Data(contentsOf: store.verifiedURL(0)), wholeB)

        let old = Data("CCCCCCCCCC".utf8), new = Data("DDDDDDDDDD".utf8)
        try old.write(to: store.verifiedURL(0))
        try new.write(to: store.partURL(0))
        try store.markVerified(0)
        XCTAssertEqual(try Data(contentsOf: store.verifiedURL(0)), new)
    }

    func testSegmentsOnDiskDropsMalformedWrongSizeAndOutOfRangePieces() throws {
        let dir = try scratch()
        let files = #"[{"path":"weights.bin","size":100,"sha256":"\#(UnitTests.hexA)"}]"#
        let m = try ModelManifest.parse(UnitTests.manifestJSON(files: files, total: 100))
        let store = ModelStore(manifest: m, documents: dir)
        try store.preparePartial()

        let valid = store.segmentURL(0, ByteRange(offset: 0, length: 10))
        try Data(count: 10).write(to: valid)
        let wrongSize = store.segmentURL(0, ByteRange(offset: 10, length: 10))
        try Data(count: 3).write(to: wrongSize)
        let outOfRange = store.segmentURL(0, ByteRange(offset: 95, length: 10))
        try Data(count: 10).write(to: outOfRange)
        let badIndex = store.segmentsDir.appendingPathComponent("5_0_10.seg")
        try Data(count: 10).write(to: badIndex)
        let zeroLength = store.segmentsDir.appendingPathComponent("0_0_0.seg")
        try Data().write(to: zeroLength)
        for name in ["oops.seg", "0_1.seg", "0_1_2_3.seg"] {
            try Data(count: 10).write(to: store.segmentsDir.appendingPathComponent(name))
        }
        let readme = store.segmentsDir.appendingPathComponent("readme.txt")
        try Data("keep".utf8).write(to: readme)

        XCTAssertEqual(store.segmentsOnDisk(), [0: [ByteRange(offset: 0, length: 10)]])
        XCTAssertTrue(FileManager.default.fileExists(atPath: valid.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: readme.path), "files that are not pieces are ignored")
        for url in [wrongSize, outOfRange, badIndex, zeroLength] + ["oops.seg", "0_1.seg", "0_1_2_3.seg"].map({
            store.segmentsDir.appendingPathComponent($0)
        }) {
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), url.lastPathComponent)
        }
        XCTAssertEqual(store.bytesPresent().total, 10)
    }

    func testOversizedPartIsDiscardedOnJoinAndPiecesStillJoin() throws {
        let dir = try scratch()
        let files = #"[{"path":"weights.bin","size":10,"sha256":"\#(UnitTests.hexA)"}]"#
        let m = try ModelManifest.parse(UnitTests.manifestJSON(files: files, total: 10))
        let store = ModelStore(manifest: m, documents: dir)
        try store.preparePartial()
        try Data(count: 14).write(to: store.partURL(0))
        let pieceBytes = Data("0123456789".utf8)
        let tmp = dir.appendingPathComponent("piece")
        try pieceBytes.write(to: tmp)
        try store.keepSegment(from: tmp, index: 0, range: ByteRange(offset: 0, length: 10))

        XCTAssertTrue(try store.joinNext(0, pieces: store.segmentsOnDisk()[0] ?? []), "the oversized part is removed")
        XCTAssertEqual(store.partSize(0), 0)
        XCTAssertEqual(store.segmentsOnDisk()[0] ?? [], [ByteRange(offset: 0, length: 10)])
        XCTAssertTrue(try store.joinNext(0, pieces: store.segmentsOnDisk()[0] ?? []), "the waiting piece then joins")
        XCTAssertEqual(store.partSize(0), 10)
        XCTAssertEqual(try Data(contentsOf: store.partURL(0)), pieceBytes)
        XCTAssertEqual(store.segmentsOnDisk()[0] ?? [], [])
    }

    func testZeroByteFileVerifiesAndPromotes() throws {
        let dir = try scratch()
        let emptyHash = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        let files = #"[{"path":"empty.txt","size":0,"sha256":"\#(emptyHash)"}]"#
        let m = try ModelManifest.parse(UnitTests.manifestJSON(files: files, total: 0))
        let store = ModelStore(manifest: m, documents: dir)
        try store.preparePartial()
        try store.createEmptyPart(0)
        XCTAssertEqual(store.partSize(0), 0)
        XCTAssertEqual(try FileHasher.sha256Hex(of: store.partURL(0)), emptyHash)
        try store.markVerified(0)
        XCTAssertTrue(store.isVerified(0))
        XCTAssertEqual(store.bytesPresent().total, 0)
        XCTAssertEqual(store.bytesPresent().perFile, [0])
        try store.promote()
        XCTAssertTrue(store.finalExists)
        XCTAssertFalse(store.partialExists)
        XCTAssertEqual(ModelStore.size(of: store.finalDir.appendingPathComponent("empty.txt")), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.finalDir.appendingPathComponent(".tf-model.json").path))
    }
}

private extension ModelDownloader.Phase {
    /// The failure text when this is `.failed`, otherwise nil. Used to pin that a restored pause carries no message.
    var failureMessage: String? {
        if case .failed(let why) = self { return why }
        return nil
    }
}
