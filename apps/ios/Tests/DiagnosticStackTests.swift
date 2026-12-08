import XCTest
@testable import Coach

/// Flattening and budgeting against a synthetic `callStackTree`, shaped like
/// the JSON MetricKit produces. Every name, UUID and offset here is made up.
final class DiagnosticStackTests: XCTestCase {
    // MARK: Fixture

    private struct Spec {
        var binary: String
        var offset: Int
        var samples = 10
    }

    /// A `callStackTree` JSON whose thread has the given chain, root first
    /// (as Apple writes it: each frame's `subFrames` are what it called).
    private func tree(threads: [(attributed: Bool, root: [Spec])]) -> Data {
        func uuid(_ name: String) -> String {
            let hex = String(format: "%08X", abs(name.hashValue) & 0xFFFF_FFFF)
            return "\(hex)-0000-4000-8000-000000000000"
        }
        func nest(_ chain: ArraySlice<Spec>) -> [[String: Any]] {
            guard let first = chain.first else { return [] }
            return [[
                "binaryName": first.binary,
                "binaryUUID": uuid(first.binary),
                "offsetIntoBinaryTextSegment": first.offset,
                "sampleCount": first.samples,
                "address": 4_300_000_000 + first.offset,
                "subFrames": nest(chain.dropFirst()),
            ]]
        }
        let stacks: [[String: Any]] = threads.map { thread in
            var stack: [String: Any] = ["callStackRootFrames": nest(thread.root[...])]
            if thread.attributed { stack["threadAttributed"] = true }
            return stack
        }
        let root: [String: Any] = ["callStackPerThread": true, "callStacks": stacks]
        return try! JSONSerialization.data(withJSONObject: root)
    }

    /// `depth` frames root first: a few system frames, then a run of app and
    /// SwiftUI frames, then deep AttributeGraph frames at the leaf.
    private func chain(depth: Int, nameLength: Int = 12) -> [Spec] {
        (0..<depth).map { i in
            let binary: String
            switch i {
            case 0..<4: binary = "dyld_sys\(i)"
            case let n where n % 7 == 0: binary = "Coach"
            default: binary = "Framework\(i % 9)".padding(toLength: nameLength, withPad: "x", startingAt: 0)
            }
            return Spec(binary: binary, offset: 0x1000 + i * 0x24)
        }
    }

    private func size(_ details: [String: Any]) -> Int {
        try! JSONSerialization.data(withJSONObject: details).count
    }

    // MARK: Flattening

    func testFlattensLeafFirstWithHexOffsets() throws {
        let data = tree(threads: [(true, [
            Spec(binary: "dyld", offset: 0x10),
            Spec(binary: "Coach", offset: 0x1A2B),
            Spec(binary: "AttributeGraph", offset: 255),
        ])])
        let frames = try XCTUnwrap(DiagnosticStack.frames(fromCallStackTree: data))
        XCTAssertEqual(frames.map(\.text), ["AttributeGraph+0xff", "Coach+0x1a2b", "dyld+0x10"])
        XCTAssertEqual(frames.first?.binaryName, "AttributeGraph")
        XCTAssertFalse(frames.first?.binaryUUID.isEmpty ?? true)
    }

    func testPicksTheAttributedThreadNotTheFirst() throws {
        let data = tree(threads: [
            (false, [Spec(binary: "Idle", offset: 1)]),
            (true, [Spec(binary: "Main", offset: 2)]),
        ])
        XCTAssertEqual(DiagnosticStack.frames(fromCallStackTree: data)?.map(\.text), ["Main+0x2"])
    }

    func testFallsBackToTheFirstThread() throws {
        let data = tree(threads: [
            (false, [Spec(binary: "First", offset: 3)]),
            (false, [Spec(binary: "Second", offset: 4)]),
        ])
        XCTAssertEqual(DiagnosticStack.frames(fromCallStackTree: data)?.map(\.text), ["First+0x3"])
    }

    func testFollowsTheHeaviestBranch() throws {
        // root → two children; the second has more samples.
        let json = """
        {"callStacks":[{"threadAttributed":true,"callStackRootFrames":[
          {"binaryName":"Root","binaryUUID":"U1","offsetIntoBinaryTextSegment":1,"sampleCount":30,"subFrames":[
            {"binaryName":"Light","binaryUUID":"U2","offsetIntoBinaryTextSegment":2,"sampleCount":5,"subFrames":[]},
            {"binaryName":"Heavy","binaryUUID":"U3","offsetIntoBinaryTextSegment":3,"sampleCount":25,"subFrames":[
              {"binaryName":"Leaf","binaryUUID":"U4","offsetIntoBinaryTextSegment":4,"sampleCount":25,"subFrames":[]}]}]}]}]}
        """
        let frames = DiagnosticStack.frames(fromCallStackTree: Data(json.utf8))
        XCTAssertEqual(frames?.map(\.text), ["Leaf+0x4", "Heavy+0x3", "Root+0x1"])
    }

    func testRejectsJSONThatIsNotACallStackTree() {
        XCTAssertNil(DiagnosticStack.frames(fromCallStackTree: Data("[]".utf8)))
        XCTAssertNil(DiagnosticStack.frames(fromCallStackTree: Data("nope".utf8)))
        XCTAssertNil(DiagnosticStack.frames(fromCallStackTree: Data(#"{"callStacks":[]}"#.utf8)))
    }

    // MARK: Budgeting

    private func frames(depth: Int, nameLength: Int = 12) throws -> [StackFrame] {
        try XCTUnwrap(DiagnosticStack.frames(fromCallStackTree: tree(threads: [(true, chain(depth: depth, nameLength: nameLength))])))
    }

    private let header: [String: Any] = [
        "hang_duration_s": 9.4, "app_build": "180", "os_version": "iPhone OS 26.0",
        "window_start": "2026-01-01T00:00:00Z", "window_end": "2026-01-02T00:00:00Z",
    ]

    /// `JSONSerialization` stops at 512 levels of nesting, two per frame, so a
    /// stack deeper than about 250 frames is read by the scanner instead.
    func testATreeNestedPastTheParsersLimitIsStillRead() throws {
        let deep = chain(depth: 300)
        let data = tree(threads: [(false, chain(depth: 5)), (true, deep)])
        XCTAssertNil(try? JSONSerialization.jsonObject(with: data), "the fixture must be past the parser's limit")
        let frames = try XCTUnwrap(DiagnosticStack.frames(fromCallStackTree: data))
        XCTAssertEqual(frames.map(\.text), deep.reversed().map { "\($0.binary)+0x\(String($0.offset, radix: 16))" })
    }

    /// The scanner gives the same frames as the parser on a tree both can read.
    func testScannerMatchesTheParserOnAnUnbranchedTree() throws {
        let data = tree(threads: [(false, chain(depth: 6)), (true, chain(depth: 40))])
        let parsed = try XCTUnwrap(DiagnosticStack.frames(fromCallStackTree: data))
        XCTAssertEqual(DiagnosticStack.scannedFrames(fromCallStackTree: data), parsed)
    }

    func testScannerFallsBackToTheFirstThreadAndRejectsNonTrees() {
        let data = tree(threads: [(false, [Spec(binary: "A", offset: 1), Spec(binary: "B", offset: 2)])])
        XCTAssertEqual(DiagnosticStack.scannedFrames(fromCallStackTree: data)?.map(\.text), ["B+0x2", "A+0x1"])
        XCTAssertNil(DiagnosticStack.scannedFrames(fromCallStackTree: Data("[]".utf8)))
    }

    func testAShortStackIsOneEventWithEveryFrame() throws {
        let stack = try frames(depth: 20)
        let events = DiagnosticStack.details(header: header, frames: stack, thread: "attributed", diagId: "abcd1234")
        XCTAssertEqual(events.count, 1)
        let event = events[0]
        XCTAssertEqual(event["frames"] as? [String], stack.map(\.text))
        XCTAssertEqual(event["frames_dropped"] as? Int, 0)
        XCTAssertEqual(event["frames_total"] as? Int, 20)
        XCTAssertEqual(event["diag_id"] as? String, "abcd1234")
        XCTAssertEqual(event["hang_duration_s"] as? Double, 9.4)
        XCTAssertLessThanOrEqual(size(event), ClientLogger.maxDetailsBytes)
    }

    func testBinaryUUIDsAreListedOncePerBinary() throws {
        let stack = try frames(depth: 30)
        let event = DiagnosticStack.details(header: header, frames: stack, thread: "attributed", diagId: "x")[0]
        let map = try XCTUnwrap(event["binaries"] as? [String: String])
        XCTAssertEqual(Set(map.keys), Set(stack.map(\.binaryName)))
        let listed = try XCTUnwrap(event["frames"] as? [String])
        XCTAssertFalse(listed.contains { $0.contains("-0000-4000") }, "frames carry no UUID")
    }

    func testALongStackSplitsAndEveryEventFits() throws {
        let stack = try frames(depth: 150, nameLength: 22)
        let events = DiagnosticStack.details(header: header, frames: stack, thread: "attributed", diagId: "feedbeef")
        XCTAssertGreaterThan(events.count, 1)
        XCTAssertLessThanOrEqual(events.count, 3)
        for (i, event) in events.enumerated() {
            XCTAssertLessThanOrEqual(size(event), ClientLogger.maxDetailsBytes, "part \(i + 1)")
            XCTAssertEqual(event["diag_id"] as? String, "feedbeef")
            XCTAssertEqual(event["part"] as? Int, i + 1)
            XCTAssertEqual(event["parts"] as? Int, events.count)
        }
        // The pieces read in order from the leaf.
        let joined = events.flatMap { $0["frames"] as? [String] ?? [] }
        XCTAssertEqual(joined.first, stack.first?.text)
        let kept = joined.filter { $0 != "..." }
        XCTAssertEqual(kept, stack.map(\.text).filter { kept.contains($0) }, "order preserved")
        // The header is on the first event only.
        XCTAssertNotNil(events[0]["hang_duration_s"])
        XCTAssertNil(events[1]["hang_duration_s"])
    }

    func testAHugeStackDropsFromTheRootAndKeepsTheTopAndTheApp() throws {
        let stack = try frames(depth: 240, nameLength: 64)
        let events = DiagnosticStack.details(header: header, frames: stack, thread: "attributed", diagId: "0badf00d")
        XCTAssertEqual(events.count, 3)
        for event in events { XCTAssertLessThanOrEqual(size(event), ClientLogger.maxDetailsBytes) }

        let joined = events.flatMap { $0["frames"] as? [String] ?? [] }
        // The top of the stack survives whole.
        XCTAssertEqual(Array(joined.prefix(DiagnosticStack.topKeep)), stack.prefix(DiagnosticStack.topKeep).map(\.text))
        // Frames from the app's binary outlast other frames: every kept slot is
        // either one of them, near the top, or a gap marker.
        let appFrames = Set(stack.filter { $0.binaryName == "Coach" }.map(\.text))
        let keptApp = joined.filter { appFrames.contains($0) }
        XCTAssertGreaterThanOrEqual(keptApp.count, min(appFrames.count, 10))
        // The root end is what went: the very last frame is not there, and the
        // first event says how many went.
        XCTAssertFalse(joined.contains(stack.last!.text))
        let dropped = try XCTUnwrap(events[0]["frames_dropped"] as? Int)
        XCTAssertGreaterThan(dropped, 0)
        XCTAssertEqual(events[0]["frames_total"] as? Int, 240)
        XCTAssertEqual(joined.filter { $0 != "..." }.count, 240 - dropped)
    }

    func testGapMarkersStandInForRunsThatWereLeftOut() throws {
        let stack = try frames(depth: 240, nameLength: 64)
        let events = DiagnosticStack.details(header: header, frames: stack, thread: "attributed", diagId: "g")
        let joined = events.flatMap { $0["frames"] as? [String] ?? [] }
        // No two markers in a row: one stands for the whole run.
        for (a, b) in zip(joined, joined.dropFirst()) { XCTAssertFalse(a == "..." && b == "...") }
    }

    func testNoFramesStillSendsTheHeader() {
        let events = DiagnosticStack.details(header: header, frames: [], thread: "attributed", diagId: "e")
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0]["frames"] as? [String], [])
        XCTAssertEqual(events[0]["frames_total"] as? Int, 0)
    }

    /// What `ClientLogger` does to oversized details is replace them with a
    /// stub, so whatever the budgeter returns must pass its own check.
    func testBudgetedEventsPassTheLoggersOwnLimit() throws {
        let stack = try frames(depth: 250, nameLength: 26)
        for event in DiagnosticStack.details(header: header, frames: stack, thread: "attributed", diagId: "z") {
            let data = try JSONSerialization.data(withJSONObject: event)
            XCTAssertLessThanOrEqual(data.count, ClientLogger.maxDetailsBytes)
            XCTAssertNil(event["truncated"])
        }
    }
}
