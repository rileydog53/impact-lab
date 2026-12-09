import Foundation
import ImpactPhysics

/// `--ai-showcases`: each showcase scene embedded in the app (`AIShowcase`) matches its file in
/// docs/scene-ai-examples/showcases/ and opens as a scene. Opening is not a physics check: the solver runs of these scenes
/// are recorded in research/breakup-audit/BREAKUP_AUDIT.md.
func aiShowcasesCheck() throws {
    setvbuf(stdout, nil, _IOLBF, 0)
    var failures = 0
    for showcase in AIShowcase.allCases {
        let path = "docs/scene-ai-examples/showcases/" + showcase.fileName
        guard let data = FileManager.default.contents(atPath: path) else {
            print("FAIL \(showcase.rawValue): \(path) not found"); failures += 1; continue
        }
        // Compare canonical forms (sorted keys); `as? NSDictionary` does not bridge on Linux.
        func canonical(_ d: Data) throws -> Data {
            try JSONSerialization.data(withJSONObject: try JSONSerialization.jsonObject(with: d), options: [.sortedKeys])
        }
        guard try canonical(data) == canonical(Data(showcase.json.utf8)) else {
            print("FAIL \(showcase.rawValue): the app's copy differs from \(path); regenerate Sources/ImpactPhysics/AIShowcases.swift")
            failures += 1; continue
        }
        do {
            let scene = try showcase.scene()
            print("ok   \(showcase.rawValue): \(scene.parts.count) bodies, \(scene.duration * 1e3) ms")
        } catch {
            print("FAIL \(showcase.rawValue): does not open: \(error.localizedDescription)"); failures += 1
        }
    }
    // The AI scene kit: the materials table an outside AI reads must match the live library, and every kit example opens
    // through the strict scene reader (the same reader the app uses) with no unknown keys inside gas pockets.
    let tablePath = "docs/SCENE_AI_MATERIALS.md"
    if let text = FileManager.default.contents(atPath: tablePath).flatMap({ String(data: $0, encoding: .utf8) }) {
        if text.contains(materialsMarkdown()) { print("ok   \(tablePath) matches the materials library") }
        else { print("FAIL \(tablePath): its table differs from the library; regenerate the table with ImpactCheck --list-materials --markdown"); failures += 1 }
    } else { print("FAIL \(tablePath) not found"); failures += 1 }
    for path in ["docs/scene-ai-prompt.txt", "docs/SCENE_JSON_GUIDE.md"] {
        let text = FileManager.default.contents(atPath: path).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let missing = PocketFill.categoryIDs.filter { !text.contains("`\($0)`") }
        if text.isEmpty { print("FAIL \(path) not found"); failures += 1 }
        else if !missing.isEmpty { print("FAIL \(path) does not name the charge categories \(missing.joined(separator: ", "))"); failures += 1 }
        else { print("ok   \(path) names all \(PocketFill.categoryIDs.count) charge categories") }
    }
    let kitFolder = "docs/scene-ai-examples"
    let kitFiles = ((try? FileManager.default.contentsOfDirectory(atPath: kitFolder)) ?? []).filter { $0.hasSuffix(".json") }.sorted()
    if kitFiles.isEmpty { print("FAIL no kit example scenes found in \(kitFolder)"); failures += 1 }
    for name in kitFiles {
        guard let data = FileManager.default.contents(atPath: kitFolder + "/" + name) else { print("FAIL \(name): unreadable"); failures += 1; continue }
        let keyProblems = gasPocketKeyProblems(data)
        do {
            let scene = try AssemblyScene.document(data)
            if keyProblems.isEmpty { print("ok   kit example \(name): \(scene.parts.count) bodies") }
            else { print("FAIL kit example \(name): \(keyProblems.joined(separator: "; "))"); failures += 1 }
        } catch { print("FAIL kit example \(name) does not open: \(error.localizedDescription)"); failures += 1 }
    }
    guard failures == 0 else { throw ShowcaseCheckError(message: "\(failures) showcase or kit check(s) failed") }
}

private struct ShowcaseCheckError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
