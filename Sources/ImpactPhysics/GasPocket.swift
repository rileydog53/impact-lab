import Foundation
import simd

/// A sealed gas pocket: one hole of an outline body treated as a closed cavity full of ideal gas.
///
/// What is modelled (all in 2D plane strain, per metre of depth):
///  - The gas is ideal, uniform and adiabatic: p V^γ stays constant while the walls move, so squeezing the
///    pocket raises its pressure and temperature exactly as the ideal-gas law says.
///  - The gas pushes on the cavity wall with (p - outside air) on every wall node, through the real solver.
///  - Optional "simplified release": once triggered, a stored energy (J/kg times the fill mass) is added over
///    a set time. A share goes into the gas (raising p and T), the rest is booked as heat passed to the
///    surrounding material. No reaction chemistry, no shock fronts, no gas flow.
///
///  - Breach (venting): when a continuous chain of fully opened crack faces joins the pocket wall to any other
///    surface of the body, the pocket is "breached". From then on the gas pressure relaxes toward the outside
///    pressure on a set time scale (`ventTime`, a labelled guess): each step the gas energy above the outside
///    level shrinks by exp(-dt / ventTime). The energy that leaves is booked as "vented" (carried away by the
///    escaping gas), so the ledger still closes. The gas left behind cools as it expands (isentropic).
///    No gas solver: no jet, no flow through the crack, no push on the crack faces themselves.
///
/// What is not modelled: gas flow or waves inside the pocket, gas pressure inside a crack before it breaks
/// through, how the escape rate depends on the size of the opening, heat flow from the gas into the walls,
/// real-gas effects.
/// Off by default: a part without `gasPocket` (or with `enabled: false`) runs bit-identically to before.
public struct GasPocket: Codable, Equatable, Sendable {
    public enum Trigger: String, Codable, Sendable {
        /// Start the release at `triggerValue` seconds.
        case time
        /// Start the release when the equivalent stress in any element touching the pocket wall first reaches
        /// `triggerValue` pascals (an impact or squeeze "sets it off").
        case wallStress
    }

    /// Simplified energy release into the pocket. Illustrative cause, real energy accounting.
    public struct Release: Codable, Equatable, Sendable {
        /// Typical placeholder for stored energy per kilogram of fill, J/kg. Not a measured value for any
        /// material: replace from the materials sheet.
        public static let typicalEnergyPerKilogram = 1.0e6
        public static let typicalFillDensity = 1000.0
        /// Typical placeholder for gas made per kilogram of fill, mol/kg. Without it a small pocket of air
        /// would reach absurd temperatures. Not a measured value.
        public static let typicalGasPerKilogram = 30.0

        public var trigger: Trigger = .time
        public var triggerValue = 0.0
        /// Stored energy of the fill, J/kg. Defaults to the typical placeholder.
        public var energyPerKilogram: Double = typicalEnergyPerKilogram
        /// Density of the fill (kg/m³); fill mass is this times the pocket's starting area, per metre of depth.
        public var fillDensity: Double = typicalFillDensity
        /// Gas made per kilogram of fill (mol/kg), added at the same steady rate as the energy.
        public var gasPerKilogram: Double = typicalGasPerKilogram
        /// Share of the released energy that goes into the gas; the rest is heat for the surrounding material.
        public var gasShare = 0.3
        /// Time over which the energy is released at a steady rate (s). Keeps it gentle: no shock front.
        public var duration = 20e-6

        public init() {}

        private enum CodingKeys: String, CodingKey { case trigger, triggerValue, energyPerKilogram, fillDensity, gasPerKilogram, gasShare, duration }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            trigger = try c.decodeIfPresent(Trigger.self, forKey: .trigger) ?? trigger
            triggerValue = try c.decodeIfPresent(Double.self, forKey: .triggerValue) ?? triggerValue
            energyPerKilogram = try c.decodeIfPresent(Double.self, forKey: .energyPerKilogram) ?? energyPerKilogram
            fillDensity = try c.decodeIfPresent(Double.self, forKey: .fillDensity) ?? fillDensity
            gasPerKilogram = try c.decodeIfPresent(Double.self, forKey: .gasPerKilogram) ?? gasPerKilogram
            gasShare = try c.decodeIfPresent(Double.self, forKey: .gasShare) ?? gasShare
            duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? duration
        }

        var isValid: Bool {
            triggerValue >= 0 && triggerValue.isFinite && (0...1e9).contains(energyPerKilogram)
                && (0...30000).contains(fillDensity) && (0...1000).contains(gasPerKilogram) && (0...1).contains(gasShare) && (1e-7...1).contains(duration)
        }
    }

    public static let ambientPressure = 101_325.0
    public static let gasConstant = 8.314_462_618

    public var enabled = true
    /// Which hole of the outline holds the gas (0 = first).
    public var hole = 0
    /// Starting absolute gas pressure, Pa.
    public var pressure = ambientPressure
    /// Starting gas temperature, K.
    public var temperature = 293.15
    /// Ratio of specific heats; 1.4 is air.
    public var gamma = 1.4
    /// Absolute pressure of the air outside the body, Pa. The wall feels the difference.
    public var outsidePressure = ambientPressure
    public var release: Release?
    /// Time scale for the pressure to fall to the outside level once a crack breaks through the wall, s.
    /// A labelled GUESS (20 µs): a real escape rate depends on the size of the opening and the gas.
    public static let typicalVentTime = 20e-6
    public var ventTime = typicalVentTime

    public init() {}

    private enum CodingKeys: String, CodingKey { case enabled, hole, pressure, temperature, gamma, outsidePressure, release, ventTime }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        hole = try c.decodeIfPresent(Int.self, forKey: .hole) ?? hole
        pressure = try c.decodeIfPresent(Double.self, forKey: .pressure) ?? pressure
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature) ?? temperature
        gamma = try c.decodeIfPresent(Double.self, forKey: .gamma) ?? gamma
        outsidePressure = try c.decodeIfPresent(Double.self, forKey: .outsidePressure) ?? outsidePressure
        release = try c.decodeIfPresent(Release.self, forKey: .release)
        ventTime = try c.decodeIfPresent(Double.self, forKey: .ventTime) ?? ventTime
    }

    var isValid: Bool {
        hole >= 0 && (1...1e10).contains(pressure) && (1...10_000).contains(temperature)
            && (1.01...1.7).contains(gamma) && (0...1e8).contains(outsidePressure) && (release?.isValid ?? true)
            && (1e-8...1).contains(ventTime)
    }
}

/// What the pocket is doing at the current time.
public struct GasPocketReading: Sendable {
    public let part: Int
    /// Gas volume per metre of depth (m³/m, which is the cavity area in m²).
    public let volume: Double
    /// Absolute gas pressure, Pa.
    public let pressure: Double
    public let temperature: Double
    /// Amount of gas, mol per metre of depth.
    public let amount: Double
    public let startVolume, startPressure: Double
    public let gamma: Double
    /// Energy released so far (J/m), how much went into the gas, and how much went to the surroundings as heat.
    public let released, releasedToGas, releasedAsHeat: Double
    /// When the release started, or nil if it has not.
    public let releaseStart: Double?
    /// When a crack first broke through the wall, or nil while the pocket is sealed.
    public let breachTime: Double?
    /// Gas energy carried out through the breach so far (J/m). Negative would mean outside air drawn in.
    public let vented: Double
    /// Pressure at the moment of breach, Pa (nil while sealed).
    public let breachPressure: Double?
    /// Pressure an ideal adiabatic gas would have at this volume with nothing released: p0 (V0/V)^γ.
    /// Only meaningful before any release.
    public var adiabaticPressure: Double { startPressure * pow(startVolume / volume, gamma) }
}

/// Runtime state of one pocket inside `AssemblySimulation`.
struct GasPocketState: Sendable {
    let part: Int
    let settings: GasPocket
    /// Wall nodes in loop order.
    let loop: [Int]
    /// +1 or -1 so that `sign * signedArea` is the positive cavity area.
    let sign: Double
    /// Elements that touch the wall, for the wall-stress trigger.
    let wallElements: [Int]
    let startAmount: Double
    var amount: Double
    let startVolume: Double
    let fillEnergy: Double
    let fillGas: Double
    var volume: Double
    var internalEnergy: Double
    var released = 0.0
    var releasedToGas = 0.0
    var releaseStart: Double?
    /// Breach bookkeeping. `originalCorners[3e + k]` is the starting-mesh node at corner k of element e (node ids of
    /// the starting mesh survive crack splits); `wallNodes` and `otherNodes` are the starting-mesh nodes on the pocket
    /// wall and on every other surface of the body.
    let originalCorners: [Int]
    let wallNodes: Set<Int>
    let otherNodes: Set<Int>
    var breachTime: Double?
    var breachPressure: Double?
    var vented = 0.0
    /// True once the gas has fully escaped (or the wall loop stopped making sense after breach): no more force.
    var spent = false
    var checkedFailedFaces = 0

    var cv: Double { GasPocket.gasConstant / (settings.gamma - 1) }
    var temperature: Double { internalEnergy / (amount * cv) }
    var pressure: Double { (settings.gamma - 1) * internalEnergy / volume }
    /// Ledger entry: gas internal energy plus work done against the outside air, U + p_out V (J/m).
    var storedEnergy: Double { spent ? 0 : internalEnergy + settings.outsidePressure * volume }

    init(part: Int, settings: GasPocket, mesh: Mesh, reference hole: [Point], position: [Point]) throws {
        self.part = part
        self.settings = settings
        guard let loop = Self.wallLoop(mesh: mesh, hole: hole) else {
            throw AssemblyError.outline("gas pocket", "its hole wall could not be found in the mesh.")
        }
        self.loop = loop
        let area = Self.signedArea(loop, mesh.reference)
        sign = area < 0 ? -1 : 1
        let nodes = Set(loop)
        wallElements = mesh.elements.indices.filter { e in
            let t = mesh.elements[e]
            return nodes.contains(t.a) || nodes.contains(t.b) || nodes.contains(t.c)
        }
        let volume = sign * Self.signedArea(loop, position)
        self.volume = volume
        startVolume = volume
        amount = settings.pressure * volume / (GasPocket.gasConstant * settings.temperature)
        startAmount = amount
        fillGas = settings.release.map { $0.gasPerKilogram * $0.fillDensity * volume } ?? 0
        internalEnergy = settings.pressure * volume / (settings.gamma - 1)
        fillEnergy = settings.release.map { $0.energyPerKilogram * $0.fillDensity * volume } ?? 0
        originalCorners = mesh.elements.flatMap { [$0.a, $0.b, $0.c] }
        wallNodes = nodes
        otherNodes = Set(mesh.boundary.flatMap { [$0.a, $0.b] }).subtracting(nodes)
    }

    /// Mark the pocket breached if fully opened crack faces (given as element-corner pairs) form a continuous chain
    /// from the pocket wall to any other surface. Returns true on the step the breach is found.
    mutating func checkBreach(failedFaces: [Edge], time: Double) -> Bool {
        guard breachTime == nil, failedFaces.count > checkedFailedFaces else { return false }
        checkedFailedFaces = failedFaces.count
        var parent: [Int: Int] = [:]
        func root(_ x: Int) -> Int {
            var r = x
            while let p = parent[r], p != r { r = p }
            var y = x
            while let p = parent[y], p != r { parent[y] = r; y = p }
            return r
        }
        for face in failedFaces {
            let a = root(originalCorners[face.a]), b = root(originalCorners[face.b])
            if a != b { parent[a] = b }
        }
        var wallRoots = Set<Int>()
        for node in wallNodes where parent[node] != nil { wallRoots.insert(root(node)) }
        guard !wallRoots.isEmpty else { return false }
        for node in otherNodes where parent[node] != nil && wallRoots.contains(root(node)) {
            breachTime = time
            breachPressure = pressure
            return true
        }
        return false
    }

    static func signedArea(_ loop: [Int], _ x: [Point]) -> Double {
        var sum = 0.0
        for k in loop.indices {
            let a = x[loop[k]], b = x[loop[(k + 1) % loop.count]]
            sum += a.x * b.y - b.x * a.y
        }
        return 0.5 * sum
    }

    /// The closed boundary loop of the mesh whose centroid lies closest to the hole polygon's centroid.
    static func wallLoop(mesh: Mesh, hole: [Point]) -> [Int]? {
        var next: [Int: Int] = [:]
        for edge in mesh.boundary { next[edge.a] = edge.b }
        var seen = Set<Int>()
        var loops: [[Int]] = []
        for start in next.keys.sorted() where !seen.contains(start) {
            var loop: [Int] = []
            var node = start
            while !seen.contains(node), let following = next[node] {
                seen.insert(node)
                loop.append(node)
                node = following
            }
            if node == start, loop.count >= 3 { loops.append(loop) }
        }
        guard !hole.isEmpty else { return nil }
        // Score each loop by how far its centroid is from the hole's and how different its area is, so the outer
        // boundary never wins just because it shares the hole's centroid.
        let target = hole.reduce(Point.zero, +) / Double(hole.count)
        var holeArea = 0.0
        for k in hole.indices { let a = hole[k], b = hole[(k + 1) % hole.count]; holeArea += 0.5 * (a.x * b.y - b.x * a.y) }
        let holeSize = abs(holeArea).squareRoot()
        func score(_ loop: [Int]) -> Double {
            simd_distance(centroid(loop, mesh.reference), target)
                + abs(abs(signedArea(loop, mesh.reference)) - abs(holeArea)).squareRoot()
        }
        guard let best = loops.min(by: { score($0) < score($1) }), score(best) < 0.5 * holeSize else { return nil }
        return best
    }

    private static func centroid(_ loop: [Int], _ x: [Point]) -> Point {
        loop.reduce(Point.zero) { $0 + x[$1] } / Double(loop.count)
    }

    /// Release energy (J/m) delivered during [t, t + dt].
    func releaseDuring(_ t: Double, _ dt: Double) -> Double {
        guard let release = settings.release, let start = releaseStart else { return 0 }
        let overlap = min(t + dt, start + release.duration) - max(t, start)
        return overlap > 0 ? fillEnergy * overlap / release.duration : 0
    }

    /// Move the gas to the new wall positions (exact adiabat), add any released energy, and add the wall
    /// forces (p - p_out) dV/dx to `force`.
    mutating func advance(position: [Point], time: Double, dt: Double, force: inout [Point]) -> Bool {
        if spent { return true }
        let newVolume = sign * Self.signedArea(loop, position)
        guard newVolume > 0, newVolume.isFinite else {
            // After a breach the wall may fly apart and the loop stop enclosing anything: the gas is gone.
            if breachTime != nil { vent(all: true); return true }
            return false
        }
        internalEnergy *= pow(volume / newVolume, settings.gamma - 1)
        volume = newVolume
        let delivered = releaseDuring(time, dt)
        if delivered > 0 {
            let share = settings.release?.gasShare ?? 0
            released += delivered
            releasedToGas += share * delivered
            internalEnergy += share * delivered
            if fillEnergy > 0 { amount += fillGas * delivered / fillEnergy }
        }
        if let start = breachPressure {
            let ambient = settings.outsidePressure * volume / (settings.gamma - 1)
            let before = pressure
            let next = ambient + (internalEnergy - ambient) * exp(-dt / settings.ventTime)
            vented += internalEnergy - next
            internalEnergy = next
            // The gas left inside expands isentropically as the rest escapes: T falls with (p/p0)^((γ-1)/γ).
            if before > 0, pressure > 0 {
                let t = temperature * pow(pressure / before, (settings.gamma - 1) / settings.gamma)
                amount = pressure * volume / (GasPocket.gasConstant * t)
            }
            let drive = max(abs(start - settings.outsidePressure), 1)
            if abs(pressure - settings.outsidePressure) < 1e-3 * drive, releaseDuring(time + dt, dt) == 0 {
                vent(all: true)
                return true
            }
        }
        applyForces(position: position, to: &force)
        return internalEnergy.isFinite
    }

    /// Book everything still stored as vented and stop the pocket (no more wall force).
    mutating func vent(all: Bool) {
        vented += storedEnergy
        spent = true
    }

    func applyForces(position: [Point], to force: inout [Point]) {
        if spent { return }
        let load = (pressure - settings.outsidePressure) * sign * 0.5
        let n = loop.count
        for k in 0..<n {
            let before = position[loop[(k + n - 1) % n]], after = position[loop[(k + 1) % n]]
            force[loop[k]] += load * Point(after.y - before.y, before.x - after.x)
        }
    }

    func reading(time: Double) -> GasPocketReading {
        GasPocketReading(part: part, volume: volume, pressure: spent ? settings.outsidePressure : pressure, temperature: temperature, amount: amount,
                         startVolume: startVolume, startPressure: settings.pressure, gamma: settings.gamma,
                         released: released, releasedToGas: releasedToGas, releasedAsHeat: released - releasedToGas,
                         releaseStart: releaseStart, breachTime: breachTime, vented: vented, breachPressure: breachPressure)
    }
}
