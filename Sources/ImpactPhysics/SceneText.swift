import Foundation

/// Allowed keys inside a body's `gasPocket`, its `release` and its `flow` (the CodingKeys of GasPocket, GasPocket.Release, GasFlow).
let gasPocketKeys: Set<String> = ["enabled", "hole", "pressure", "temperature", "gamma", "outsidePressure", "release", "ventTime", "ventModel",
                                  "dischargeCoefficient", "molarMass", "crackLoading", "flow"]
let gasReleaseKeys: Set<String> = ["trigger", "triggerValue", "fill", "fillFraction", "energyPerKilogram", "fillDensity", "gasPerKilogram", "gasShare", "duration"]
let gasFlowKeys: Set<String> = ["cellSize", "maxCells", "margin", "crackChannels", "crackViscosity", "allBodies"]

/// The scene reader checks every key except those inside a gas pocket (they are decoded later and a misspelling is
/// silently dropped), so this checks them: a typo such as "fillFraction" must not quietly turn into a default.
public func gasPocketKeyProblems(_ data: Data) -> [String] {
    guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let parts = root["parts"] as? [Any] else { return [] }
    var problems: [String] = []
    func check(_ object: Any?, _ path: String, _ allowed: Set<String>) {
        guard let object = object as? [String: Any] else { return }
        for key in object.keys.sorted() where !allowed.contains(key) {
            let near = allowed.min { sceneEditDistance($0, key) < sceneEditDistance($1, key) }
            let hint = near.map { "; did you mean \"\($0)\"? Allowed: " } ?? "; allowed: "
            problems.append("\(path).\(key): unknown gas pocket setting\(hint)\(allowed.sorted().joined(separator: ", "))")
        }
    }
    for (index, raw) in parts.enumerated() {
        guard let part = raw as? [String: Any], let pocket = part["gasPocket"] as? [String: Any] else { continue }
        let path = "parts[\(index)] \"\(part["name"] as? String ?? "")\".gasPocket"
        check(pocket, path, gasPocketKeys)
        check(pocket["release"], path + ".release", gasReleaseKeys)
        check(pocket["flow"], path + ".flow", gasFlowKeys)
    }
    return problems
}

/// Edit distance, for "did you mean" hints.
func sceneEditDistance(_ a: String, _ b: String) -> Int {
    let a = Array(a), b = Array(b)
    var row = Array(0...b.count)
    for i in 0..<a.count {
        var previous = row[0]
        row[0] = i + 1
        for j in 0..<b.count {
            let current = row[j + 1]
            row[j + 1] = min(row[j + 1] + 1, row[j] + 1, previous + (a[i] == b[j] ? 0 : 1))
            previous = current
        }
    }
    return row[b.count]
}

extension AssemblyScene {
    /// Reads a scene pasted as text, exactly as opening a file does (same reader, same limits), plus the gas pocket
    /// key check. Every problem is a SceneDocumentError in plain words; nothing here throws anything else or traps.
    public static func pasted(_ text: String) throws -> Self {
        // A chat reply often wraps the JSON in a ```json fence; strip that, and any stray text outside the outermost braces.
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.isEmpty {
            throw SceneDocumentError(issues: ["Nothing was pasted. Copy the whole scene text (it starts with { and ends with }) and paste it into the box."])
        }
        if body.hasPrefix("```") {
            body = String(body.drop(while: { $0 != "\n" }).dropFirst())
            if let fence = body.range(of: "```", options: .backwards) { body = String(body[..<fence.lowerBound]) }
        }
        if let first = body.firstIndex(of: "{"), let last = body.lastIndex(of: "}"), first < last {
            body = String(body[first...last])
        }
        let data = Data(body.utf8)
        let keyProblems = gasPocketKeyProblems(data)
        if !keyProblems.isEmpty { throw SceneDocumentError(issues: keyProblems) }
        return try document(data)
    }
}
