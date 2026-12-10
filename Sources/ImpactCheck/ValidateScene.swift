import Foundation
import ImpactPhysics

/// `ImpactCheck --validate-scene FILE... [--json]` and `ImpactCheck --list-materials`.
///
/// Opens each scene file exactly the way the app does (AssemblyScene.document, then AssemblyRun for the start-up
/// checks such as bodies overlapping at time zero) but does NOT run the solver. It answers "will this file open, and
/// will Calculate be enabled?" in plain words, so an outside AI can fix a file in one round trip.
/// It reports what the file says (bodies, materials, speeds) and the app's own advisory notes; it says nothing about
/// whether the physics will come out right. Exit status: 0 every file is good, 2 at least one file is rejected,
/// 64 usage error. Nothing here changes the solver.
func validateSceneCommand(_ arguments: [String]) -> Never {
    var paths: [String] = []
    var asJSON = false
    for argument in arguments {
        if argument == "--json" { asJSON = true }
        else if argument.hasPrefix("--") && argument != "--validate-scene" {
            FileHandle.standardError.write(Data("Unknown option \(argument)\nUsage: ImpactCheck --validate-scene SCENE.json... [--json]\n".utf8))
            exit(64)
        } else if argument != "--validate-scene" { paths.append(argument) }
    }
    if paths.isEmpty {
        FileHandle.standardError.write(Data("Usage: ImpactCheck --validate-scene SCENE.json... [--json]\n".utf8))
        exit(64)
    }
    var allGood = true
    var reports: [[String: Any]] = []
    for path in paths {
        let report = validateOneScene(path)
        if report["ok"] as? Bool != true { allGood = false }
        reports.append(report)
        if !asJSON { printSceneReport(report) }
    }
    if asJSON {
        if let data = try? JSONSerialization.data(withJSONObject: reports, options: [.prettyPrinted, .sortedKeys]),
           let text = String(data: data, encoding: .utf8) { print(text) }
    } else if paths.count > 1 {
        print(allGood ? "All \(paths.count) files are good." : "At least one file needs fixing.")
    }
    exit(allGood ? 0 : 2)
}

private func validateOneScene(_ path: String) -> [String: Any] {
    var report: [String: Any] = ["file": path, "ok": false]
    let data: Data
    do { data = try Data(contentsOf: URL(fileURLWithPath: path)) }
    catch { report["errors"] = ["The file could not be read: \(error.localizedDescription)"]; return report }

    // The reader checks every key except those inside a gas pocket (they are decoded later and a misspelling is silently
    // dropped), so check those here: a typo such as "fillFraction" must not quietly turn into a default.
    let pocketProblems = gasPocketKeyProblems(data)
    if !pocketProblems.isEmpty { report["errors"] = pocketProblems; return report }

    let scene: AssemblyScene
    do { scene = try AssemblyScene.document(data) }
    catch let error as SceneDocumentError { report["errors"] = error.issues; return report }
    catch { report["errors"] = [error.localizedDescription]; return report }

    // The same start-up checks the app makes before it enables Calculate. The solver is built but never stepped.
    let run: AssemblyRun
    do { run = try AssemblyRun(scene) }
    catch { report["errors"] = ["The scene opens but the solver would not start: \(error.localizedDescription)"]; return report }
    if let issue = run.simulation.initialIssue { report["errors"] = [issue]; return report }

    var notes: [String] = scene.sceneAdvisories
    let uncracked = scene.parts.filter { $0.fracture == nil && $0.fractureUnavailableReason == nil }.map(\.name)
    if !uncracked.isEmpty {
        let shown = uncracked.prefix(5).joined(separator: ", ") + (uncracked.count > 5 ? ", and \(uncracked.count - 5) more" : "")
        notes.append("Cracking is OFF for \(uncracked.count) bod\(uncracked.count == 1 ? "y" : "ies") (\(shown)) because the file has no \"fracture\" setting for \(uncracked.count == 1 ? "it" : "them") (the app switches cracking on for new bodies; a file must say so). Add \"fracture\": { \"strength\": Pa, \"energy\": J/m2 } to any that should crack; see docs/SCENE_AI_MATERIALS.md for starting numbers.")
    }
    for part in scene.parts {
        for note in scene.advisories(for: part) { notes.append("\(part.name): \(note)") }
    }
    notes += legacyFillNotes(data)
    if scene.parts.contains(where: { $0.gasPocket != nil }) {
        notes.append("Run time: this scene has a gas pocket. The estimate above is a rough guess for plain contact scenes; runs with gas have taken 1 to 15 times longer than it, and flowing gas with cracking longer still. Plan for the long end, and shorten the simulated time if you need quick answers.")
    }
    var bodies: [[String: Any]] = []
    var fastest = 0.0
    for part in scene.parts {
        let speed = (part.velocity.x * part.velocity.x + part.velocity.y * part.velocity.y).squareRoot()
        fastest = max(fastest, speed)
        var body: [String: Any] = ["name": part.name, "width_m": part.size.x, "height_m": part.size.y,
                                   "speed_m_per_s": speed]
        body["material"] = part.material.provenance?.name ?? "custom values"
        body["fixed_support"] = part.support == .fixed
        bodies.append(body)
    }
    let cost = RunCostEstimate(run.simulation)
    report["ok"] = true
    report["bodies"] = bodies
    report["body_count"] = scene.parts.count
    report["duration_s"] = scene.duration
    report["fastest_body_m_per_s"] = fastest
    report["estimated_steps"] = cost.steps
    report["estimated_run_time"] = RunCostEstimate.range(cost.seconds)
    report["estimate_is_a_rough_guess"] = true
    report["notes"] = notes
    return report
}

/// Allowed keys inside a body's `gasPocket`, its `release` and its `flow` (the CodingKeys of GasPocket, GasPocket.Release, GasFlow).
let gasPocketKeys: Set<String> = ["enabled", "hole", "pressure", "temperature", "gamma", "outsidePressure", "release", "ventTime", "ventModel",
                                  "dischargeCoefficient", "molarMass", "crackLoading", "flow"]
let gasReleaseKeys: Set<String> = ["trigger", "triggerValue", "fill", "fillFraction", "energyPerKilogram", "fillDensity", "gasPerKilogram", "gasShare", "duration"]
let gasFlowKeys: Set<String> = ["cellSize", "maxCells", "margin", "crackChannels", "crackViscosity", "allBodies"]

func gasPocketKeyProblems(_ data: Data) -> [String] {
    guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let parts = root["parts"] as? [Any] else { return [] }
    var problems: [String] = []
    func check(_ object: Any?, _ path: String, _ allowed: Set<String>) {
        guard let object = object as? [String: Any] else { return }
        for key in object.keys.sorted() where !allowed.contains(key) {
            let near = allowed.min { editDistance($0, key) < editDistance($1, key) }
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

/// A note (not an error) for a fill id that is not one of the five neutral categories: older saved scenes still open.
func legacyFillNotes(_ data: Data) -> [String] {
    guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let parts = root["parts"] as? [Any] else { return [] }
    var notes: [String] = []
    for raw in parts {
        guard let part = raw as? [String: Any], let release = (part["gasPocket"] as? [String: Any])?["release"] as? [String: Any],
              let fill = release["fill"] as? String, !PocketFill.categoryIDs.contains(fill) else { continue }
        notes.append("\(part["name"] as? String ?? "?"): the charge fill \"\(fill)\" is an older materials-sheet id. It still opens, but write one of the five neutral categories in new scenes: \(PocketFill.categoryIDs.joined(separator: ", ")).")
    }
    return notes
}

private func printSceneReport(_ report: [String: Any]) {
    let file = report["file"] as? String ?? "?"
    if report["ok"] as? Bool == true {
        let count = report["body_count"] as? Int ?? 0
        print("GOOD: \(file)")
        print("  \(count) bodies, run length \(String(format: "%g", (report["duration_s"] as? Double ?? 0) * 1000)) ms, fastest body \(String(format: "%.0f", report["fastest_body_m_per_s"] as? Double ?? 0)) m/s.")
        print("  Rough run time: \(report["estimated_run_time"] as? String ?? "unknown") (a guess, good to a factor of about 2, on a default-speed Mac).")
        for note in report["notes"] as? [String] ?? [] { print("  \(note)") }
        print("  The file opens and Calculate would be enabled. That says nothing about whether the physics is realistic.")
    } else {
        print("REJECTED: \(file)")
        for error in report["errors"] as? [String] ?? [] { print("  - \(error)") }
    }
}

/// `ImpactCheck --list-materials`: every material name a scene file may use, with its basic numbers.
func listMaterialsCommand(markdown: Bool = false) -> Never {
    if markdown { print(materialsMarkdown(), terminator: ""); exit(0) }
    print("Use the id in a scene file: \"material\": \"<id>\". Values are Young's modulus (GPa) and density (kg/m3).")
    print("Crack start = what the app gives a new body of this material when cracking is on. To get the same in a file, write")
    print("\"fracture\": { \"strength\": <Pa>, \"energy\": <J/m2> } on the body (library materials need this real-unit form; a file with no fracture key does not crack).")
    for profile in MaterialProfile.library {
        let m = profile.material
        let crack = AssemblyPart.startingFracture(for: profile)
        let crackText = crack.strength.map { String(format: "crack start strength %.4g Pa, energy %.4g J/m2", $0, crack.energy) } ?? "crack start: none"
        print(String(format: "%@  |  %@  |  E %.3g GPa  |  %.0f kg/m3  |  nu %.2f  |  ", profile.id, profile.name, m.young / 1e9, m.density, m.poisson) + crackText)
    }
    exit(0)
}

/// Edit distance, for "did you mean" hints.
private func editDistance(_ a: String, _ b: String) -> Int {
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

/// The materials table of docs/SCENE_AI_MATERIALS.md, from the live library (`--list-materials --markdown`). `--ai-showcases`
/// fails when the committed file differs, so the table an AI reads cannot go stale.
func materialsMarkdown() -> String {
    var lines = ["| Material id | Name | E (GPa) | Density (kg/m3) | Poisson | Crack start strength (Pa) | Crack start energy (J/m2) | What the app does with it | Heating and rate data |",
                 "|---|---|---|---|---|---|---|---|---|"]
    for profile in MaterialProfile.library {
        let m = profile.material
        let crack = AssemblyPart.startingFracture(for: profile)
        let strength = crack.strength.map { String(format: "%.4g", $0) } ?? "none"
        let behaviour: String
        if profile.springsBackOnly { behaviour = "springs back, cracks; never bends for good" }
        else { behaviour = String(format: "bends for good; flow stress %.0f MPa at start, %.0f MPa at %.0f%% strain", (profile.hardening.points.first?.stress ?? 0) / 1e6, (profile.hardening.points.last?.stress ?? 0) / 1e6, (profile.hardening.points.last?.strain ?? 0) * 100) }
        let heat = profile.heat == nil ? "none" : "yes, when heatSoftening is true (warms, softens, strengthens at speed)"
        lines.append(String(format: "| `%@` | %@ | %.3g | %.0f | %.2f | %@ | %.4g | %@ | %@ |", profile.id, profile.name, m.young / 1e9, m.density, m.poisson, strength, crack.energy, behaviour, heat))
    }
    return lines.joined(separator: "\n") + "\n"
}
