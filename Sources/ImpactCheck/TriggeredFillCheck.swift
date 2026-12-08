import Foundation
import ImpactPhysics

/// `--triggered-fills`: numerical checks of the energetic fill triggers (at a set time, when hot, when hit hard).
/// 1. Defaults: the heat trigger starts at the fill's decomposition temperature from the materials sheet (thermite, which
///    has none there, gets a labelled typical); the hard-hit trigger takes the fill's typical pressure; explicit numbers win;
///    documents round-trip; the editor's `Release(fill:)` matches what a scene file naming the fill gives.
/// 2. Heat: a soft block with an air pocket and a propellant fill is squeezed, which heats the gas. A threshold just above
///    room temperature starts the release only once the gas has reached it (and not before); a threshold far above the
///    hottest the gas gets never starts it and releases nothing. Either way the energy ledger closes, and a started release
///    gives up exactly the fill's sheet energy.
/// 3. Hard hit: a very low pressure threshold starts the release at once in the squeeze, a huge one never does, and a higher
///    threshold never starts earlier than a lower one.
/// 4. The same heat trigger on the flowing-gas model starts and books the same energy.
/// Numerical correctness only: the thresholds are typical values, not measured sensitivities of any real material.
func triggeredFillCheck() throws {
    // 1. Defaults and round trip.
    for fill in PocketFill.all {
        let id = fill.record.id
        for trigger in ["temperature", "shock"] {
            let json = #"{"fill": "\#(id)", "trigger": "\#(trigger)"}"#
            let release = try JSONDecoder().decode(GasPocket.Release.self, from: Data(json.utf8))
            let expected = trigger == "temperature" ? fill.ignitionTemperature : fill.shockPressure
            require(release.triggerValue == expected, "triggered fills: \(id) \(trigger) default is \(release.triggerValue), expected \(expected)")
            if trigger == "temperature", let sheet = fill.record.decompositionTemp {
                require(release.triggerValue == sheet && release.thresholdSource.contains("sheet"), "triggered fills: \(id) heat default is not the sheet value")
            }
            let again = try JSONDecoder().decode(GasPocket.Release.self, from: try JSONEncoder().encode(release))
            require(again == release, "triggered fills: \(id) \(trigger) does not round-trip")
            let built = GasPocket.Release(fill: id, trigger: trigger == "temperature" ? .temperature : .shock, fillFraction: 1)
            require(built != nil && built?.triggerValue == expected && built?.energyPerKilogram == release.energyPerKilogram
                    && built?.fillDensity == release.fillDensity && built?.gasShare == release.gasShare, "triggered fills: \(id) editor release differs from the scene-file one")
        }
        print(String(format: "Fill %@: heat trigger %.0f K (%@), hard-hit trigger %.2g GPa (typical, unchecked).", fill.record.name, fill.ignitionTemperature,
                     fill.record.decompositionTemp == nil ? "typical, unchecked" : "sheet decomposition temperature", fill.shockPressure / 1e9))
    }
    // Plain categories: every one resolves, carries its own burn time, labels its numbers as typical, and round-trips.
    require(PocketFill.categories.count == 5, "triggered fills: expected five plain categories, found \(PocketFill.categories.count)")
    for fill in PocketFill.categories {
        let id = fill.record.id
        let release = try JSONDecoder().decode(GasPocket.Release.self, from: Data(#"{"fill": "\#(id)"}"#.utf8))
        require(fill.isCategory && release.energyPerKilogram == fill.energyPerKilogram! && release.fillDensity == fill.density!
                && release.duration == fill.burnTime! && release.energySource.contains("category preset"), "triggered fills: category \(id) did not load its own numbers")
        require(release.isValid, "triggered fills: category \(id) gives an invalid release")
        let again = try JSONDecoder().decode(GasPocket.Release.self, from: try JSONEncoder().encode(release))
        require(again == release, "triggered fills: category \(id) does not round-trip")
        require(!fill.displayName.contains("TNT") && !fill.displayName.contains("C-4"), "triggered fills: category \(id) shows a product name")
        print(String(format: "Category %@: %.1f MJ/kg, %.0f kg/m³, gas %.1f mol/kg, gas share %.2f, burns over %.0f µs, heat trigger %.0f K, hard-hit %.2g GPa (typical, unchecked).",
                     fill.displayName, release.energyPerKilogram / 1e6, release.fillDensity, release.gasPerKilogram, release.gasShare, 1e6 * release.duration,
                     fill.ignitionTemperature, fill.shockPressure / 1e9))
    }
    // The older named rows still load exactly as before (saved scenes): the 20 µs default burn time and the sheet numbers.
    let legacy = try JSONDecoder().decode(GasPocket.Release.self, from: Data(#"{"fill": "tnt"}"#.utf8))
    require(legacy.duration == 20e-6 && legacy.energySource.hasPrefix("materials sheet"), "triggered fills: an older named fill changed")
    let explicit = try JSONDecoder().decode(GasPocket.Release.self, from: Data(#"{"fill": "tnt", "trigger": "temperature", "triggerValue": 700}"#.utf8))
    require(explicit.triggerValue == 700 && explicit.thresholdSource == "custom (edited)", "triggered fills: explicit trigger number did not win")
    require(GasPocket.Release(fill: "no-such-fill") == nil, "triggered fills: unknown fill accepted by the editor release")
    var switched = GasPocket.Release(fill: "c4")!
    switched.setTrigger(.shock)
    require(switched.trigger == .shock && switched.triggerValue == PocketFill(id: "c4")!.shockPressure, "triggered fills: switching trigger kept the old number")
    switched.setTrigger(.time)
    require(switched.triggerValue == 0, "triggered fills: time trigger did not go back to the start")

    // Scene builder: a 40 mm block with a 12 mm hole; the soft block is squeezed from the top, the aluminium one sits still.
    let square: [[Double]] = [[-0.02, -0.02], [0.02, -0.02], [0.02, 0.02], [-0.02, 0.02]]
    let hole = (0..<24).map { k -> [Double] in
        let a = 2 * Double.pi * Double(k) / 24
        return [0.006 * cos(a), 0.006 * sin(a)]
    }
    let soft: [String: Any] = ["young": 5e6, "density": 1100, "poisson": 0.45]
    let metal: [String: Any] = ["profile": "aluminum-6061-t6", "elasticOnly": false]
    func scene(material: [String: Any], pocket: [String: Any], grip: Bool, duration: Double) throws -> AssemblyScene {
        var part: [String: Any] = ["name": "Block", "shape": "outline", "center": [0, 0], "support": "clampBottom",
                                   "outline": ["outer": square, "holes": [hole], "meshSize": 0.002], "material": material, "gasPocket": pocket]
        if grip { part["grip"] = ["edge": "top", "velocity": [0, -2], "ramp": 0.0005] }
        return try AssemblyScene.document(try JSONSerialization.data(withJSONObject: ["duration": duration, "monitor": "Block", "parts": [part]] as [String: Any]))
    }
    /// Runs the scene; returns the end state, the first time the release had started, and the gas temperature in the step before.
    func run(_ scene: AssemblyScene) throws -> (end: GasPocketReading, startSeen: Double?, tempBefore: Double?, ledger: Double, hottest: Double, plainEnergy: Double) {
        var s = try AssemblySimulation(scene, refinement: scene.resolution.rawValue, stepLimit: .infinity)
        require(s.failure == nil, "triggered fills: \(s.failure ?? "")")
        var startSeen: Double?, before: Double?, last: Double?, worst = 0.0, hottest = 0.0
        while s.step() {
            let e = s.energies
            worst = max(worst, abs(e.total - s.initialEnergy) / (s.initialEnergy + abs(e.gripWork) + e.pocketReleased))
            if let r = s.gasPocketReading(0) {
                hottest = max(hottest, r.temperature)
                if startSeen == nil, r.releaseStart != nil { startSeen = r.releaseStart; before = last }
                last = r.temperature
            }
        }
        require(s.failure == nil, "triggered fills run failed: \(s.failure ?? "")")
        return (s.gasPocketReading(0)!, startSeen, before, worst, hottest, s.energies.pocketReleased)
    }
    let propellant = PocketFill(id: "nitrocellulose-propellant")!
    /// The soft rubber block cannot take a real charge (it inverts), so the squeezed runs use a tiny share of the hole; the
    /// aluminium flowing-gas run uses 5%.
    func fillRelease(_ trigger: String, _ value: Double, share: Double = 2e-4, duration: Double = 2e-5) -> [String: Any] {
        ["fill": propellant.record.id, "fillFraction": share, "trigger": trigger, "triggerValue": value, "duration": duration]
    }

    // The squeeze with air only gives the hottest the gas gets.
    let air = try run(try scene(material: soft, pocket: [:], grip: true, duration: 0.004))
    require(air.hottest > 297, "triggered fills: the squeeze barely warmed the gas (\(air.hottest) K)")

    // 2. Heat. Fill energy expected once fully released: sheet energy x density x share x starting pocket area.
    let hot = try run(try scene(material: soft, pocket: ["release": fillRelease("temperature", 296)], grip: true, duration: 0.004))
    require(hot.end.releaseStart != nil, "triggered fills: heat trigger never started in a squeeze that warmed the gas to \(air.hottest) K")
    require((hot.tempBefore ?? 0) < 296, "triggered fills: heat trigger started while the gas was only \(hot.tempBefore ?? 0) K")
    require(hot.end.releaseStart! > 0, "triggered fills: heat trigger started at once, before any warming")
    let full = propellant.energyPerKilogram! * propellant.density! * 2e-4 * hot.end.startVolume
    require(abs(hot.end.released / full - 1) < 1e-6, "triggered fills: heat release gave \(hot.end.released) J/m of \(full)")
    require(hot.ledger < 0.01, "triggered fills: heat trigger ledger off by \(100 * hot.ledger)%")
    let never = try run(try scene(material: soft, pocket: ["release": fillRelease("temperature", air.hottest + 500)], grip: true, duration: 0.004))
    require(never.end.releaseStart == nil && never.end.released == 0, "triggered fills: heat trigger far above the gas temperature still started")
    require(never.ledger < 0.01, "triggered fills: unstarted release ledger off by \(100 * never.ledger)%")
    print(String(format: "Heat trigger: gas warmed to at most %.1f K in the squeeze; 296 K started the release at %.3f ms (gas %.1f K just before) and booked %.1f J/m of %.1f; +500 K above the peak never started. Worst ledger error %.1e.",
                 air.hottest, 1e3 * hot.end.releaseStart!, hot.tempBefore ?? 0, hot.end.released, full, max(hot.ledger, never.ledger)))

    // 3. Hard hit.
    let low = try run(try scene(material: soft, pocket: ["release": fillRelease("shock", 1e3)], grip: true, duration: 0.004))
    let mid = try run(try scene(material: soft, pocket: ["release": fillRelease("shock", 1e5)], grip: true, duration: 0.004))
    let huge = try run(try scene(material: soft, pocket: ["release": fillRelease("shock", 1e12)], grip: true, duration: 0.004))
    require(low.end.releaseStart != nil, "triggered fills: a 1 kPa hard-hit threshold never started")
    require(huge.end.releaseStart == nil && huge.end.released == 0, "triggered fills: a 1 TPa hard-hit threshold started")
    if let m = mid.end.releaseStart { require(low.end.releaseStart! <= m, "triggered fills: a higher hard-hit threshold started earlier than a lower one") }
    require(max(low.ledger, mid.ledger, huge.ledger) < 0.01, "triggered fills: hard-hit ledger off")
    print(String(format: "Hard-hit trigger: 1 kPa started at %.3f ms, 100 kPa %@, 1 TPa never. Worst ledger error %.1e.",
                 1e3 * low.end.releaseStart!, mid.end.releaseStart.map { String(format: "at %.3f ms", 1e3 * $0) } ?? "never started", max(low.ledger, mid.ledger, huge.ledger)))

    // 4. Flowing gas: a heat threshold below the starting gas temperature starts the release at once and books the full energy.
    var flowPocket: [String: Any] = ["release": fillRelease("temperature", 250, share: 0.05), "flow": [String: Any]()]
    flowPocket["pressure"] = 101_325
    let flow = try run(try scene(material: metal, pocket: flowPocket, grip: false, duration: 1e-4))
    require(flow.end.releaseStart != nil && flow.end.isFlowModel, "triggered fills: flowing-gas heat trigger did not start")
    let flowFull = propellant.energyPerKilogram! * propellant.density! * 0.05 * flow.end.startVolume
    require(abs(flow.end.released / flowFull - 1) < 0.1, "triggered fills: flowing-gas release gave \(flow.end.released) J/m of \(flowFull)")
    print(String(format: "Flowing gas, heat trigger below room temperature: started at %.3f µs, booked %.1f J/m of %.1f.", 1e6 * flow.end.releaseStart!, flow.end.released, flowFull))

    // 5. A nearby charge: block A goes off at once, block B (60 mm away) is set off by it after the signal crosses the gap; with a
    //    reach of only 10 mm it never goes off.
    func pair(reach: Double) throws -> (a: GasPocketReading, b: GasPocketReading) {
        func block(_ name: String, _ x: Double, _ release: [String: Any]) -> [String: Any] {
            ["name": name, "shape": "outline", "center": [x, 0], "support": "clampBottom", "material": metal,
             "outline": ["outer": square, "holes": [hole], "meshSize": 0.002], "gasPocket": ["release": release]]
        }
        let a = block("A", -0.03, fillRelease("time", 0, share: 0.02))
        let b = block("B", 0.03, fillRelease("neighbor", reach, share: 0.02))
        let doc: [String: Any] = ["duration": 2e-4, "monitor": "A", "parts": [a, b]]
        let scene = try AssemblyScene.document(try JSONSerialization.data(withJSONObject: doc))
        var s = try AssemblySimulation(scene, refinement: scene.resolution.rawValue, stepLimit: .infinity)
        require(s.failure == nil, "triggered fills (neighbor): \(s.failure ?? "")")
        while s.step() {}
        require(s.failure == nil, "triggered fills (neighbor) run failed: \(s.failure ?? "")")
        return (s.gasPocketReading(0)!, s.gasPocketReading(1)!)
    }
    let near = try pair(reach: 0.1)
    require(near.a.releaseStart != nil && near.b.releaseStart != nil, "triggered fills: a nearby charge did not set the second one off")
    let lag = near.b.releaseStart! - near.a.releaseStart!
    let expected = 0.06 / GasPocket.Release.neighborSignalSpeed
    require(lag >= 0.9 * expected && lag <= 1.1 * expected + 5e-6, "triggered fills: neighbour lag \(lag) s, expected about \(expected) s")
    require(abs(near.b.released / near.a.released - 1) < 0.05, "triggered fills: the second charge did not release the same energy")
    let far = try pair(reach: 0.01)
    require(far.a.releaseStart != nil && far.b.releaseStart == nil && far.b.released == 0, "triggered fills: a charge out of reach still went off")
    print(String(format: "Nearby charge: B went off %.1f µs after A (60 mm gap at %.0f m/s is %.1f µs), released %.1f J/m like A (%.1f); out of reach (10 mm) it stayed quiet.",
                 lag * 1e6, GasPocket.Release.neighborSignalSpeed, expected * 1e6, near.b.released, near.a.released))
}
