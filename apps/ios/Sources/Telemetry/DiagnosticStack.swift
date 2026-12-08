import Foundation

/// One frame of a flattened call stack.
struct StackFrame: Equatable {
    var binaryName: String
    var binaryUUID: String
    var offset: Int64

    /// `"<binaryName>+0x<offsetIntoBinaryTextSegment>"`
    var text: String { "\(binaryName)+0x\(String(offset, radix: 16))" }
}

/// Turns MetricKit's `callStackTree` JSON into frames, and frames into
/// `client_logs` details that fit the 4 KB cap.
///
/// A tree looks like this (Apple's shape; each frame is the caller of its
/// `subFrames`, so the leaf is at the end of the chain):
///
///     { "callStackPerThread": true,
///       "callStacks": [ { "threadAttributed": true,
///         "callStackRootFrames": [ { "binaryName": "Coach", "binaryUUID": "…",
///           "offsetIntoBinaryTextSegment": 4660, "sampleCount": 20,
///           "subFrames": [ { … } ] } ] } ] }
enum DiagnosticStack {
    /// Frames from the thread flagged `threadAttributed` (or the first thread),
    /// leaf first. Where the tree branches, follows the branch with the most
    /// samples. Nil when `data` isn't a call stack tree.
    static func frames(fromCallStackTree data: Data) -> [StackFrame]? {
        guard
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let stacks = root["callStacks"] as? [[String: Any]],
            let stack = stacks.first(where: { ($0["threadAttributed"] as? Bool) == true }) ?? stacks.first
        else { return nil }

        var chain: [StackFrame] = []
        var level = (stack["callStackRootFrames"] as? [[String: Any]]) ?? []
        while let next = heaviest(level) {
            chain.append(StackFrame(
                binaryName: (next["binaryName"] as? String) ?? "?",
                binaryUUID: (next["binaryUUID"] as? String) ?? "",
                offset: (next["offsetIntoBinaryTextSegment"] as? NSNumber)?.int64Value ?? 0
            ))
            level = (next["subFrames"] as? [[String: Any]]) ?? []
        }
        return chain.reversed()
    }

    /// The frame with the most samples; the first of equals.
    private static func heaviest(_ frames: [[String: Any]]) -> [String: Any]? {
        var best: [String: Any]?
        var bestCount = -1
        for frame in frames {
            let count = (frame["sampleCount"] as? NSNumber)?.intValue ?? 0
            if count > bestCount {
                best = frame
                bestCount = count
            }
        }
        return best
    }

    // MARK: - Fitting the 4 KB cap

    static let maxParts = 3
    /// Frames from the top of the stack that are never dropped before the
    /// rest of the stack is.
    static let topKeep = 8
    static let appBinary = "Coach"
    private static let gap = "..."

    /// The details for each event to send: one when everything fits, up to
    /// `maxParts` sharing `diag_id` when it takes more, each under `limit`
    /// bytes as `ClientLogger` measures them.
    ///
    /// `header` goes on the first event. When the frames don't fit, the ones
    /// nearest the root of the stack are dropped first, a `...` standing in for
    /// each run left out; the top `topKeep` frames and frames from the app's
    /// own binary go last.
    static func details(
        header: [String: Any],
        frames: [StackFrame],
        thread: String,
        diagId: String,
        limit: Int = ClientLogger.maxDetailsBytes
    ) -> [[String: Any]] {
        // Leave room for a number that ran wider than the template's.
        var budget = limit - 32
        while true {
            let built = build(header: header, frames: frames, thread: thread, diagId: diagId, budget: budget)
            if built.allSatisfy({ size($0) <= limit }) || budget < 512 { return built }
            budget -= 64
        }
    }

    private struct Item {
        var text: String
        var binary: (name: String, uuid: String)?
    }

    private static func build(
        header: [String: Any], frames: [StackFrame], thread: String, diagId: String, budget: Int
    ) -> [[String: Any]] {
        var head = header
        head["diag_id"] = diagId
        head["thread"] = thread
        head["frames_total"] = frames.count

        // Template sizes with the widest numbers the counters can take.
        var firstTemplate = head
        firstTemplate["part"] = 1
        firstTemplate["parts"] = maxParts
        firstTemplate["frames_dropped"] = 9999
        firstTemplate["frames_total"] = 9999
        firstTemplate["frames"] = [String]()
        firstTemplate["binaries"] = [String: String]()
        let firstBase = size(firstTemplate)
        let restBase = size([
            "diag_id": diagId, "part": maxParts, "parts": maxParts,
            "frames": [String](), "binaries": [String: String](),
        ])

        // The order frames are given up in: root side first, app frames and the
        // top of the stack last.
        let isProtected = { (i: Int) in i < topKeep || frames[i].binaryName == appBinary }
        let dropOrder =
            frames.indices.reversed().filter { !isProtected($0) }
            + frames.indices.reversed().filter { isProtected($0) && $0 >= topKeep }
            + frames.indices.reversed().filter { $0 < topKeep }

        var kept = Set(frames.indices)
        var dropIndex = 0
        var chunks: [[Item]]
        while true {
            let items = render(frames, kept: kept)
            if let fitted = chunk(items, firstBase: firstBase, restBase: restBase, budget: budget) {
                chunks = fitted
                break
            }
            guard dropIndex < dropOrder.count else {
                chunks = [[]]
                break
            }
            kept.remove(dropOrder[dropIndex])
            dropIndex += 1
        }

        let dropped = frames.count - kept.count
        let parts = chunks.count
        return chunks.enumerated().map { index, items in
            var map: [String: String] = [:]
            for case let binary? in items.map(\.binary) { map[binary.name] = binary.uuid }
            var out: [String: Any]
            if index == 0 {
                out = head
                out["frames_dropped"] = dropped
            } else {
                out = ["diag_id": diagId]
            }
            out["part"] = index + 1
            out["parts"] = parts
            out["frames"] = items.map(\.text)
            out["binaries"] = map
            return out
        }
    }

    /// The kept frames in stack order, with `...` where a run was left out.
    private static func render(_ frames: [StackFrame], kept: Set<Int>) -> [Item] {
        var items: [Item] = []
        var skipping = false
        for (i, frame) in frames.enumerated() {
            if kept.contains(i) {
                items.append(Item(text: frame.text, binary: (frame.binaryName, frame.binaryUUID)))
                skipping = false
            } else if !skipping {
                items.append(Item(text: gap, binary: nil))
                skipping = true
            }
        }
        return items
    }

    /// Packs `items` in order into events no bigger than `budget` by estimate,
    /// or nil when it takes more than `maxParts`.
    private static func chunk(_ items: [Item], firstBase: Int, restBase: Int, budget: Int) -> [[Item]]? {
        var parts: [[Item]] = []
        var current: [Item] = []
        var used = firstBase
        var seen = Set<String>()
        for item in items {
            var cost = encodedSize(item.text) + 1
            if let binary = item.binary, !seen.contains(binary.name) {
                cost += encodedSize(binary.name) + encodedSize(binary.uuid) + 2
            }
            if used + cost > budget, !current.isEmpty {
                parts.append(current)
                if parts.count == maxParts { return nil }
                current = []
                used = restBase
                seen = []
                cost = encodedSize(item.text) + 1
                if let binary = item.binary {
                    cost += encodedSize(binary.name) + encodedSize(binary.uuid) + 2
                }
            }
            if used + cost > budget { return nil }
            used += cost
            if let binary = item.binary { seen.insert(binary.name) }
            current.append(item)
        }
        parts.append(current)
        return parts
    }

    private static func encodedSize(_ string: String) -> Int {
        (try? JSONSerialization.data(withJSONObject: [string]).count).map { $0 - 2 } ?? string.utf8.count + 2
    }

    private static func size(_ details: [String: Any]) -> Int {
        (try? JSONSerialization.data(withJSONObject: details).count) ?? Int.max
    }
}
