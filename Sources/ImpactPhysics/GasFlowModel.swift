import Foundation
import simd

/// Settings for the second gas model: real 2D gas flow on a grid around the body (EXPERIMENTAL, off by default).
///
/// When a gas pocket has `flow` set, the pocket's gas and the outside air are solved as moving gas on a square grid
/// instead of as one uniform pressure: pressure waves cross the pocket, the gas pushes each piece of wall with the
/// pressure next to it, and once a crack breaks through, the gas finds its own way out through the gap.
/// Without `flow` (the default) the pocket is the lumped model and runs bit-identically to before.
public struct GasFlow: Codable, Equatable, Sendable {
    /// Grid cell size (m). nil chooses one from the pocket and wall size.
    public var cellSize: Double?
    /// Most grid cells allowed; the cells grow to stay under it.
    public var maxCells = 160_000
    /// Space of outside air around the body, as a share of the body's size (each side).
    public var margin = 0.5
    /// EXPERIMENTAL, off by default (nil): gas seeps into cracks too thin for the grid and pushes their faces apart
    /// (`CrackChannel`). Off, thin cracks pass gas only from mouth to mouth by the orifice formula, as before.
    public var crackChannels: Bool?
    /// Gas viscosity inside thin cracks (Pa s), for bracket runs. nil: nitrogen's, by temperature (`CrackChannel.viscosity`).
    public var crackViscosity: Double?
    /// EXPERIMENTAL, off by default (nil): the gas sees every body in the scene, not only the one holding the pocket.
    /// Every wall in the grid is pushed by the gas (each body gets its own share of the force, split along the edge the
    /// way the solid's shape functions do), and gas pushes bodies that stand free in the air. Off: the gas sees only its
    /// own body, exactly as before.
    public var allBodies: Bool?

    public init() {}

    private enum CodingKeys: String, CodingKey { case cellSize, maxCells, margin, crackChannels, crackViscosity, allBodies }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cellSize = try c.decodeIfPresent(Double.self, forKey: .cellSize)
        maxCells = try c.decodeIfPresent(Int.self, forKey: .maxCells) ?? maxCells
        margin = try c.decodeIfPresent(Double.self, forKey: .margin) ?? margin
        crackChannels = try c.decodeIfPresent(Bool.self, forKey: .crackChannels)
        crackViscosity = try c.decodeIfPresent(Double.self, forKey: .crackViscosity)
        allBodies = try c.decodeIfPresent(Bool.self, forKey: .allBodies)
    }

    /// Plain-words note shown with the gas-in-thin-cracks switch when it is on.
    public static let crackChannelLimitations = "Gas in thin cracks is experimental. Cracks too thin for the gas grid get their own one-line gas: it seeps in by a published thin-gap flow rule, held back by the gas's stickiness (nitrogen's, a stand-in for the burnt gas, whose mix is not sourced), its front never outruns the gas's own expansion speed, and it pushes the crack faces apart. Its books are checked and a straight slot matches the rule by hand; nothing is checked against experiments. Gas enters only fully broken faces, and none below 0.1 µm (a guess). The dry part of a crack ahead of the gas feels no pressure at all, where real gas would leave near-vacuum."

    /// Plain-words limits, shown in the app whenever the model is on.
    public static let limitations = "Flowing gas is experimental. Its energy books are checked, and the steel pipe and aluminium can run through bursting; the waves and jets look plausible but are not checked against experiments. Pocket gas and outside air are treated as one kind of gas, no heat passes between gas and wall, and, unless “gas sees every body” is on (allBodies), the gas sees only its own body. Cracks pass gas by a published thin-slit rule until they are six grid cells wide; after that the grid carries the gas, held to the same rule up to 24 cells and fading to the grid's own flow by 48. Gas that leaves the grid around the body counts as vented. The crack-width escape and gas-on-cracks settings do nothing while this is on."

    var isValid: Bool {
        (cellSize.map { (1e-6...1).contains($0) } ?? true) && (1_000...2_000_000).contains(maxCells) && (0.05...5).contains(margin)
            && (crackViscosity.map { (1e-6...1e-3).contains($0) } ?? true)
    }

    /// Discharge coefficient of a crack gap as a function of outside / upstream stagnation pressure, for a plane slot.
    /// Below 0.1: 0.8489. From 0.1 to the critical ratio 0.5283: Kosolapov & Sivoborod (1984) fit
    /// mu = k(r) gamma + b(r), with k = 1.691 r³ - 1.686 r² + 0.3797 r - 0.07779 and b = -2.6218 r³ + 2.1473 r² - 0.5482 r + 0.96189
    /// (0.8489 at 0.1, 0.8220 at 0.3, 0.7596 at 0.5). Above critical: Jobson (1955) Table 1, linear in between
    /// (0.745 at 0.528 up to 0.611 at 1). The small step at the critical ratio (0.747 to 0.745) is left as the papers give it.
    /// Fitted for air (gamma 1.4); other gases use the same curve (not checked).
    public static func dischargeCoefficient(pressureRatio r: Double, gamma: Double = 1.4) -> Double {
        if r <= 0.1 { return 0.8489 }
        if r <= 0.5283 {
            let k = ((1.691 * r - 1.686) * r + 0.3797) * r - 0.07779
            let b = ((-2.6218 * r + 2.1473) * r - 0.5482) * r + 0.96189
            return k * gamma + b
        }
        let table: [(Double, Double)] = [(0.528, 0.745), (0.543, 0.738), (0.590, 0.717), (0.639, 0.699), (0.692, 0.681),
                                         (0.747, 0.665), (0.805, 0.650), (0.867, 0.636), (0.932, 0.623), (1.000, 0.611)]
        if r >= 1 { return 0.611 }
        for i in 1..<table.count where r <= table[i].0 {
            let (r0, c0) = table[i - 1], (r1, c1) = table[i]
            return c0 + (c1 - c0) * (r - r0) / (r1 - r0)
        }
        return 0.611
    }
}

/// Runtime state of one gas pocket solved with the flow model inside `AssemblySimulation`.
///
/// Coupling (as the prototype's stage 4, research/gas-prototype/Deform2D.swift):
/// - The grid is rebuilt from the body's current boundary edges: the outer surface, every hole, and both faces of every
///   crack, each edge read off its own triangle on the current mesh. Every piece blocks the gas, loose torn panels
///   included (Joseph's choice, 2026-12-06: real gas cannot pass through a flying panel). This departs from the stage 6
///   plan's "only wall still attached to the owning body", which came from the single-loop pocket's needs
///   (research/crack-venting/DIAGNOSIS.md, PR 126: "a loose panel can still touch the gas"). Two edges lying exactly on
///   each other in opposite directions (a split whose daughters have not moved apart) touch no gas and are dropped.
/// - The original pocket wall is tracked side by side through splits by PR 136's PocketBoundary (each side owned by its
///   triangle). The grid does not need it to find the gas; it reports when the wall first tears open, including a crack
///   that does not reach the outside (a blind crack, which simply fills with gas on the grid).
/// - Crack flow follows stage 5's rule (PR 131, research/gas-prototype STAGE5.md and Crack2D.swift; Joseph's call of
///   2026-12-06: the papers' numbers up to a cutoff width, then the grid). A crack narrower than six cells is "bridged":
///   the thin gap between its faces counts as solid, and gas flows through it by the orifice formula (the papers'
///   pressure-dependent discharge coefficient, `GasFlow.dischargeCoefficient`), from the higher to the lower side,
///   through the narrowest gap. Past six cells the bridge is removed and the grid carries the flow (re-bridged only if
///   it closes below three cells), but up to 24 cells the grid's flow through the gap is held to the orifice formula,
///   fading linearly to the grid's own flow at 48 cells: the difference is moved back across the gap after each gas
///   step, with its own energy, so the books stay exact. The grid alone passes about 14% too much at six cells.
/// - One gas step spans several solid steps. At its start, each wall piece's pressure comes from the exact piston
///   problem; that force (minus the outside air pressure, as the lumped model) is held on the wall nodes for the whole
///   gas step. At its end the gas takes the opposite push and loses exactly the work the held force did over the nodes'
///   actual movement, so the energy books between gas and solid close.
/// - Cells the moving wall swallows hand their gas to the fullest neighbour they shared an open face with; cells it
///   uncovers join a merge group. What leaves the grid's outer edge is booked as vented.
/// Not modelled: other bodies (the gas sees only its own body), viscosity and heat flow, the jet's push back on the crack
/// faces, gas pressure inside a crack narrower than six cells.
struct GasFlowState: Sendable {
    let part: Int
    /// Lumped-model state, kept for the settings, the wall loop, the release and its trigger.
    var base: GasPocketState
    let flow: GasFlow
    var grid: GasFlowGrid
    let outside: Double
    let gamma: Double
    /// Specific gas constant R / M (J/(kg K)).
    let gasR: Double
    let startVolume: Double
    let startPressure: Double
    /// Notes for the report (cell size warnings).
    var notes: [String] = []
    /// The original pocket wall, side by side, owned by its triangles (PR 136's boundary tracking). The grid does not
    /// need it to find the gas; it tells the reading when the wall first tears open at a corner.
    private let walls: PocketBoundary
    var wallTornTime: Double?

    // Geometry.
    private var pieces: [GasWallPiece] = []
    private var boundaryVersion = -1
    private var boundaryEdges: [Edge] = []
    /// Crack faces (by element-corner key) opened past `openCells`: no longer bridged.
    private var unbridged: Set<SIMD2<Int>> = []
    private var orifices: [Orifice] = []
    private var held: [HeldCrack] = []

    // Gas in thin cracks (`GasFlow.crackChannels`, off by default): the gas in each fully broken bridged face, kept by
    // the face's element-corner key, and this outline's cracks as lines of faces.
    private let channelsOn: Bool
    private var channelGas: [SIMD2<Int>: CrackChannel.Face] = [:]
    private var channelMid: [SIMD2<Int>: Point] = [:]
    private var channelLines: [ChannelLine] = []
    private var channelHeld: [ChannelHold] = []
    struct ChannelLine: Sendable {
        var keys: [SIMD2<Int>]
        var links: [CrackChannel.Link]
        var mouths: [(mid: Point, normal: Point, face: Int, width: Double)]
        /// Each face's nodes: left side a, b and right side a, b (current mesh).
        var nodes: [(Int, Int, Int, Int)]
    }
    private var channelLive: Set<SIMD2<Int>> = []
    /// A crack face's gas force held over a gas step: its nodes, the opening direction (left side to right side), the
    /// full pressure and the wetted length.
    struct ChannelHold: Sendable {
        let key: SIMD2<Int>
        let left: (Int, Int), right: (Int, Int)
        let dir: Point
        let pressure: Double
        let length: Double
    }
    var channelSubsteps = 0, channelHalvings = 0
    var channelMassIn = 0.0, channelMassOut = 0.0, channelClamp = 0.0, channelHandedBack = 0.0, channelLost = 0.0

    // Gas step in progress ("macro" step over several solid steps).
    private var x0: [Point] = []
    private var heldNodes: [Int] = []
    private var heldForce: [Point] = []            // gauge force for the solid
    private var pendingRanges: [(part: Int, base: Int, count: Int)]? = nil
    /// Another body the gas sees (`GasFlow.allBodies`): its nodes follow the host's in one combined numbering.
    struct Neighbour: Sendable {
        var part: Int
        var position: [Point]
        var velocity: [Point] = []
        var mesh: Mesh
        var meshVersion: Int
        var sources: [Int]? = nil
    }
    /// Each body's node range in the combined numbering, host first (the host alone: one range from 0).
    private(set) var ranges: [(part: Int, base: Int, count: Int)] = []
    /// The bodies after the host, in combined order.
    var neighbourParts: [Int] { ranges.dropFirst().map(\.part) }
    private var pieceForce: [Double] = []          // full pressure x length, per piece (for the gas)
    private var pieceSealed: [Bool] = []           // piece on a sealed crumb of gas (no push, no work)
    private var macroSteps = 0
    private var macroLength = 1
    private var elapsed = 0.0
    private var startTime = 0.0
    private var energyAtStart = 0.0

    // Books (per metre of depth).
    private var swept = 0.0
    private var ledgerOffset = 0.0
    private var lostEnergy = 0.0
    var storedEnergy = 0.0
    var vented: Double { grid.outEnergy + lostEnergy }
    var released = 0.0
    var releasedToGas = 0.0
    var breachTime: Double?
    var breachPressure: Double?
    var peakThroat: Double?
    // Diagnostics.
    var gasSteps = 0
    var substeps = 0
    var orificeMass = 0.0
    var lostCells = 0
    var swallowed = 0, uncovered = 0, vacuumCells = 0
    var bridgedFaces = 0
    /// Narrow crack faces whose gap had folded over (their two faces slid past each other): a cell wide or more, left
    /// to the grid; narrower, bridged all the same (counted over the run).
    var foldedFaces = 0
    var foldedBridged = 0
    /// Flow hold on cracks the grid carries: gas steps held, steps where the correction hit its limit, and the
    /// summed target, grid and net flows (kg/m, signed along each crack).
    var holdSteps = 0, holdLimitHits = 0
    var holdTarget = 0.0, holdGrid = 0.0, holdNet = 0.0

    /// A bridged crack: its fully opened faces (gap widths and which share a node), and its mouths (the ends of the gap
    /// that face gas), each on one face. Gas takes the widest route between two mouths; its narrowest gap is the throat.
    struct Orifice: Sendable {
        var widths: [Double]
        var neighbours: [[Int]]
        var mouths: [(mid: Point, normal: Point, face: Int)]

        /// Narrowest gap on the widest route between two faces (0 if there is none).
        func throat(_ from: Int, _ to: Int) -> Double {
            var best = [Double](repeating: 0, count: widths.count), done = [Bool](repeating: false, count: widths.count)
            best[from] = widths[from]
            while true {
                guard let k = best.indices.filter({ !done[$0] && best[$0] > 0 }).max(by: { best[$0] < best[$1] }) else { return 0 }
                if k == to { return best[k] }
                done[k] = true
                for m in neighbours[k] where !done[m] { best[m] = max(best[m], min(best[k], widths[m])) }
            }
        }
    }

    /// A crack open wide enough for the grid, at its narrowest face pair: the middles of its two faces and the gap.
    struct HeldCrack: Sendable {
        var p: Point, q: Point
        var width: Double
    }

    // Crack flow rule, taken from stage 5 (PR 131: research/gas-prototype/Sources/GasProto/Crack2D.swift, CrackSeam,
    // and research/gas-prototype/STAGE5.md), Joseph's call of 2026-12-06: the papers' thin-slit numbers up to a cutoff
    // width, then the grid for big openings.
    /// Narrower than this many cells, a crack is bridged and passes gas by the orifice formula (PR 131's openCells).
    static let openCells = 6.0
    /// A crack the grid already carries is bridged again only if it closes below this many cells.
    static let rebridgeCells = 3.0
    /// Once the grid carries a crack, its flow is held to the orifice formula while the gap is under holdCells cells,
    /// fading linearly to the grid's own flow from blendFromCells (PR 131's holdCells and blendFromCells). The grid
    /// alone reads about 14% high at 6 cells and about 3% high by 48 against the papers (PR 131, PR 137).
    static let holdCells = 48.0
    static let blendFromCells = 24.0

    var settings: GasPocket { base.settings }
    /// The gas now, block-averaged for the replay (display only).
    func fieldSnapshot() -> GasFieldSnapshot {
        GasFieldSnapshot(part: part, grid: grid, gasConstant: gasR, ambientPressure: outside, ambientTemperature: 293.15,
                         ambientDensity: outside / (gasR * 293.15))
    }
    var wallElements: [Int] { base.wallElements }

    init(part: Int, settings: GasPocket, mesh: Mesh, hole: [Point], position hostPosition: [Point], velocity hostVelocity: [Point],
         seams: [CrackSeam], meshVersion hostVersion: Int, neighbours: [Neighbour] = []) throws {
        // Host nodes first, then every other body's (one body only: the same arrays as before).
        let position = neighbours.isEmpty ? hostPosition : hostPosition + neighbours.flatMap(\.position)
        let velocity = neighbours.isEmpty ? hostVelocity : hostVelocity + neighbours.flatMap { $0.velocity.isEmpty ? [Point](repeating: .zero, count: $0.position.count) : $0.velocity }
        let meshVersion = hostVersion + neighbours.reduce(0) { $0 + $1.meshVersion }
        var base0 = hostPosition.count
        var initialRanges: [(part: Int, base: Int, count: Int)] = [(part, 0, hostPosition.count)]
        for nb in neighbours { initialRanges.append((nb.part, base0, nb.position.count)); base0 += nb.position.count }
        ranges = initialRanges
        let flow = settings.flow ?? GasFlow()
        let base = try GasPocketState(part: part, settings: settings, mesh: mesh, reference: hole, position: hostPosition)
        self.part = part
        self.base = base
        do {
            walls = try PocketBoundary(loop: base.loop, mesh: mesh, orientation: base.sign)
            try walls.validate(base.loop, position: hostPosition)
        } catch {
            throw AssemblyError.gasFlow("Gas pocket", "its wall is not a simple closed outline (\(error))")
        }
        self.flow = flow
        channelsOn = flow.crackChannels == true
        outside = settings.outsidePressure
        gamma = settings.gamma
        gasR = GasPocket.gasConstant / settings.molarMass
        startPressure = settings.pressure
        // Cell size: the hole across 24 cells, 2.5 cells across the wall, and no larger than the hole's own edges.
        let loopPts = base.loop.map { position[$0] }
        let holeSize = base.startVolume.squareRoot()
        let wallNodes = Set(base.loop)
        let others = Set(mesh.boundary.flatMap { [$0.a, $0.b] }).subtracting(wallNodes).map { position[$0] }
        var thickness = Double.infinity
        for p in loopPts { for q in others { thickness = min(thickness, simd_distance(p, q)) } }
        var edgeLengths: [Double] = []
        for k in loopPts.indices { edgeLengths.append(simd_distance(loopPts[k], loopPts[(k + 1) % loopPts.count])) }
        edgeLengths.sort()
        let medianEdge = edgeLengths.isEmpty ? holeSize : edgeLengths[edgeLengths.count / 2]
        var h = flow.cellSize ?? min(holeSize / 24, thickness / 2.5, medianEdge)
        let lo = position.reduce(Point(repeating: .infinity)) { simd_min($0, $1) }
        let hi = position.reduce(Point(repeating: -.infinity)) { simd_max($0, $1) }
        let size = hi - lo
        func layout(_ h: Double) -> (Int, Int, Point) {
            let margin = simd_max(flow.margin * size, Point(repeating: 4 * h))
            let w = size + 2 * margin
            // Shift the grid by an irrational share of a cell, so straight edges do not lie on grid lines.
            let origin = lo - margin - h * Point(0.318_309_886, 0.271_828_183)
            return (Int((w.x / h).rounded(.up)) + 1, Int((w.y / h).rounded(.up)) + 1, origin)
        }
        var (nx, ny, origin) = layout(h)
        while nx * ny > flow.maxCells {
            h *= (Double(nx * ny) / Double(flow.maxCells)).squareRoot() * 1.01
            (nx, ny, origin) = layout(h)
        }
        if thickness.isFinite && h > thickness / 2 {
            notes.append(String(format: "Gas grid cells (%.2f mm) are more than half the wall (%.2f mm): gas may leak through the wall. Allow more cells.", h * 1000, thickness * 1000))
        }
        grid = GasFlowGrid(nx: nx, ny: ny, h: h, origin: origin, gamma: settings.gamma)
        startVolume = base.startVolume
        // Geometry and starting gas.
        boundaryVersion = meshVersion
        boundaryEdges = Self.combinedEdges(mesh, neighbours, ranges: initialRanges)
        rebuild(position: position, seams: seams, remap: false)
        // Cavity: every connected gas region holding a cell centre inside the hole wall.
        let regions = Self.regions(grid)
        var cavityRegions = Set<Int>()
        for k in 0..<(nx * ny) where grid.kappa[k] > 0 && Self.inside(grid.centre(k), loopPts) { cavityRegions.insert(regions[k]) }
        guard !cavityRegions.isEmpty else {
            throw AssemblyError.gasFlow("Gas pocket", "no grid cell fits inside the pocket. Make the cells smaller.")
        }
        let rIn = settings.pressure / (gasR * settings.temperature)
        let rOut = outside / (gasR * 293.15)
        grid.ambientRho = rOut
        grid.ambientEnergy = outside / (gamma - 1)
        var touchesEdge = false
        for k in 0..<(nx * ny) where grid.kappa[k] > 0 {
            let isCavity = cavityRegions.contains(regions[k])
            let (r, p) = isCavity ? (rIn, settings.pressure) : (rOut, outside)
            grid.rho[k] = r; grid.mx[k] = 0; grid.my[k] = 0; grid.en[k] = p / (gamma - 1); grid.tr[k] = isCavity ? r : 0
            if isCavity, k % nx == 0 || k % nx == nx - 1 || k / nx == 0 || k / nx == ny - 1 { touchesEdge = true }
        }
        if touchesEdge {
            throw AssemblyError.gasFlow("Gas pocket", "the pocket's gas reaches the open air through the wall on the grid (cells too coarse for the wall). Make the cells smaller.")
        }
        grid.equalizeGroups()
        // Ledger: the cavity counts as U + p_out V (as the lumped model); the outside air is a constant offset.
        var cavityEnergy = 0.0, cavityVolume = 0.0
        for k in 0..<(nx * ny) where grid.kappa[k] > 0 && cavityRegions.contains(regions[k]) {
            cavityEnergy += grid.kappa[k] * grid.en[k] * h * h; cavityVolume += grid.kappa[k] * h * h
        }
        let total = grid.totals().energy
        ledgerOffset = total - (cavityEnergy + outside * cavityVolume)
        storedEnergy = total - ledgerOffset
        startMacro(position: position, velocity: velocity, dt: nil)
    }

    // MARK: geometry

    /// Half-edges of the mesh that have no reverse partner: the outer surface, the holes and both faces of every crack.
    static func boundaryEdges(_ mesh: Mesh) -> [Edge] {
        var count: [SIMD2<Int>: Int] = [:]
        count.reserveCapacity(mesh.elements.count * 3)
        for t in mesh.elements {
            for (a, b) in [(t.a, t.b), (t.b, t.c), (t.c, t.a)] {
                let rev = SIMD2(b, a)
                if let c = count[rev], c > 0 { count[rev] = c - 1 } else { count[SIMD2(a, b), default: 0] += 1 }
            }
        }
        var out: [Edge] = []
        for (k, c) in count where c > 0 { for _ in 0..<c { out.append(Edge(k.x, k.y)) } }
        return out.sorted { ($0.a, $0.b) < ($1.a, $1.b) }
    }

    /// The host's boundary edges, then every other body's with its nodes moved into the combined numbering.
    static func combinedEdges(_ mesh: Mesh, _ neighbours: [Neighbour], ranges: [(part: Int, base: Int, count: Int)]) -> [Edge] {
        var edges = boundaryEdges(mesh)
        for (k, nb) in neighbours.enumerated() {
            let base = ranges[k + 1].base
            edges += boundaryEdges(nb.mesh).map { Edge($0.a + base, $0.b + base) }
        }
        return edges
    }

    /// Normal opening of a crack face (average of its two ends), never negative.
    static func opening(_ f: OpenCrackFace, _ x: [Point]) -> Double {
        let chord = x[f.left.b] - x[f.left.a]
        let l = simd_length(chord)
        guard l > 0 else { return 0 }
        let n = Point(chord.y, -chord.x) / l
        let ga = abs(simd_dot(x[f.right.a] - x[f.left.a], n)), gb = abs(simd_dot(x[f.right.b] - x[f.left.b], n))
        return 0.5 * (ga + gb)
    }

    /// Rebuild the grid for the current outline. With `remap`, move the gas onto the new cut cells conservatively.
    private mutating func rebuild(position: [Point], seams: [CrackSeam], remap: Bool) {
        let h = grid.h
        // Bridges over crack faces narrower than openCells (hysteresis: re-bridged only below rebridgeCells).
        var half: [SIMD2<Int>: Int] = [:]
        let boundarySet = Set(boundaryEdges.map { SIMD2($0.a, $0.b) })
        for e in boundaryEdges { half[SIMD2(e.a, e.b), default: 0] += 1 }
        var bridgeSeams: [OpenCrackFace] = []
        var openings: [Double] = []
        var intact = Set<Int>()   // bridged faces still held by their cohesive bond (not fully opened)
        var open: [(face: OpenCrackFace, width: Double)] = []
        for s in seams {
            let f = s.face
            let key = SIMD2(f.corners.a, f.corners.b)
            let w = Self.opening(f, position)
            if unbridged.contains(key) {
                if w < Self.rebridgeCells * h { unbridged.remove(key) } else { open.append((f, w)); continue }
            } else if w >= Self.openCells * h {
                unbridged.insert(key); open.append((f, w)); continue
            }
            // A gap whose two faces have slid past each other at one end has a gap quad that folds over itself. Narrower
            // than one grid cell it is bridged like any other narrow gap: the bridge only cancels the two faces' edges and
            // adds the two gap ends, so the outline stays closed, and the folded sliver is far below a cell (the grid's
            // winding count clamps it). Stage 6 left every folded gap to the grid, but in the granite block almost all of
            // them are hairline seams still held by their bond (median opening 0.02 µm, widest a few µm), and the grid
            // then put the full pocket pressure on both faces of cracks no gas could have entered. That, not real gas in
            // the cracks, is what shattered the block (research/gas-prototype/GRANITE.md). A folded gap a cell wide or
            // more is still left to the grid: bridging those (steel pipe, slid gaps up to several mm) crashed the pipe run.
            let pla = position[f.left.a], plb = position[f.left.b], pra = position[f.right.a], prb = position[f.right.b]
            func cross(_ o: Point, _ u: Point, _ v: Point) -> Double { let a = u - o, b = v - o; return a.x * b.y - a.y * b.x }
            if cross(pla, pra, prb) * cross(pla, prb, plb) < 0 {
                if w >= h { foldedFaces += 1; continue }
                foldedBridged += 1
            }
            if !s.failed { intact.insert(bridgeSeams.count) }
            bridgeSeams.append(f); openings.append(w)
        }
        bridgedFaces = bridgeSeams.count
        var bridgeEdges: [SIMD2<Int>: Int] = [:]   // added gap edge -> the bridged face it belongs to
        func add(_ a: Int, _ b: Int, _ face: Int) {
            guard a != b else { return }
            let rev = SIMD2(b, a)
            if let c = half[rev], c > 0 { half[rev] = c - 1 } else { half[SIMD2(a, b), default: 0] += 1; bridgeEdges[SIMD2(a, b)] = face }
        }
        for (k, f) in bridgeSeams.enumerated() {
            let la = f.left.a, lb = f.left.b, ra = f.right.a, rb = f.right.b
            // Orient the gap quad so that it cancels the faces' own boundary edges.
            let quad = boundarySet.contains(SIMD2(la, lb)) || boundarySet.contains(SIMD2(rb, ra)) ? [la, ra, rb, lb] : [lb, rb, ra, la]
            for t in [(quad[0], quad[1], quad[2]), (quad[0], quad[2], quad[3])] where t.0 != t.1 && t.1 != t.2 && t.0 != t.2 {
                add(t.0, t.1, k); add(t.1, t.2, k); add(t.2, t.0, k)
            }
        }
        var edges: [Edge] = []
        for (k, c) in half where c > 0 { for _ in 0..<c { edges.append(Edge(k.x, k.y)) } }
        edges.sort { ($0.a, $0.b) < ($1.a, $1.b) }
        // Orifices: chains of fully opened bridged faces (sharing nodes) with two or more mouths (gap ends facing gas).
        // A face still held by its bond stays bridged but passes no gas and joins no chain (as the lumped model: only
        // fully opened faces leak), so a sealed side branch does not shut the crack it branches off.
        orifices = []
        let leaking = bridgeSeams.indices.filter { !intact.contains($0) }
        if !leaking.isEmpty {
            var parent: [Int: Int] = [:]
            func root(_ x: Int) -> Int {
                if parent[x] == nil { parent[x] = x }
                var r = x
                while let p = parent[r], p != r { r = p }
                return r
            }
            var byNode: [Int: [Int]] = [:]
            for k in leaking {
                let f = bridgeSeams[k]
                let r = root(f.left.a)
                for v in [f.left.b, f.right.a, f.right.b] { let s = root(v); if s != r { parent[s] = r } }
                for v in Set([f.left.a, f.left.b, f.right.a, f.right.b]) { byNode[v, default: []].append(k) }
            }
            var chains: [Int: [Int]] = [:]
            for k in leaking { chains[root(bridgeSeams[k].left.a), default: []].append(k) }
            var mouths: [Int: [(mid: Point, normal: Point, face: Int)]] = [:]
            for e in edges {
                guard let k = bridgeEdges[SIMD2(e.a, e.b)], !intact.contains(k) else { continue }
                let pa = position[e.a], pb = position[e.b]
                let d = pb - pa
                let l = simd_length(d)
                guard l > 0 else { continue }
                // Gas lies on the right of a boundary edge.
                mouths[root(bridgeSeams[k].left.a), default: []].append((0.5 * (pa + pb), Point(d.y, -d.x) / l, k))
            }
            for (r, m) in mouths.sorted(by: { $0.key < $1.key }) where m.count >= 2 {
                let faces = chains[r]!
                var local: [Int: Int] = [:]
                for (i, k) in faces.enumerated() { local[k] = i }
                let neighbours = faces.map { k -> [Int] in
                    let f = bridgeSeams[k]
                    return Set([f.left.a, f.left.b, f.right.a, f.right.b].flatMap { byNode[$0] ?? [] }).compactMap { local[$0] }.filter { $0 != local[k]! }.sorted()
                }
                orifices.append(Orifice(widths: faces.map { openings[$0] }, neighbours: neighbours,
                                        mouths: m.map { ($0.mid, $0.normal, local[$0.face]!) }))
            }
        }
        if channelsOn { buildChannels(position: position, faces: bridgeSeams, openings: openings, intact: intact, edges: edges, bridgeEdges: bridgeEdges) }
        // Cracks the grid carries, by chain (faces sharing nodes), at their narrowest face, for the flow hold.
        held = []
        if !open.isEmpty {
            var parent: [Int: Int] = [:]
            func root(_ x: Int) -> Int {
                if parent[x] == nil { parent[x] = x }
                var r = x
                while let p = parent[r], p != r { r = p }
                return r
            }
            for o in open {
                let r = root(o.face.left.a)
                for v in [o.face.left.b, o.face.right.a, o.face.right.b] { let s = root(v); if s != r { parent[s] = r } }
            }
            var narrowest: [Int: (face: OpenCrackFace, width: Double)] = [:]
            for o in open {
                let r = root(o.face.left.a)
                if o.width < narrowest[r]?.width ?? .infinity { narrowest[r] = o }
            }
            for (_, o) in narrowest.sorted(by: { $0.key < $1.key }) where o.width < Self.holdCells * h {
                let f = o.face
                held.append(HeldCrack(p: 0.5 * (position[f.left.a] + position[f.left.b]),
                                      q: 0.5 * (position[f.right.a] + position[f.right.b]), width: o.width))
            }
        }
        // Old amounts for the remap.
        let n = grid.nx * grid.ny
        let oldK = grid.kappa, oldAx = grid.ax, oldAy = grid.ay
        GasClock.end(10)
        pieces = grid.buildGeometry(edges: edges, position: position)
        GasClock.end(9)
        guard remap else { grid.forced.removeAll(); grid.buildGroups(); return }
        var amt = [SIMD8<Double>](repeating: .zero, count: n)
        for k in 0..<n where oldK[k] > 0 {
            let w = oldK[k]
            amt[k] = SIMD8(w * grid.rho[k], w * grid.mx[k], w * grid.my[k], w * grid.en[k], w * grid.tr[k], 0, 0, 0)
        }
        grid.forced.removeAll()
        let area = h * h
        for k in 0..<n where oldK[k] > 0 && grid.kappa[k] == 0 {
            // Swallowed: hand everything to the fullest still-open cell it was joined to by open faces (up to 3 cells away).
            var frontier = [k], seen: Set<Int> = [k], best = -1
            for _ in 0..<3 where best < 0 {
                var next: [Int] = []
                var bk = 0.0
                for c in frontier {
                    for m in grid.connectedNeighbours(c, ax: oldAx, ay: oldAy, kappa: oldK) where !seen.contains(m) {
                        seen.insert(m); next.append(m)
                        if grid.kappa[m] > bk { bk = grid.kappa[m]; best = m }
                    }
                }
                frontier = next
            }
            if best >= 0 {
                amt[best] += amt[k]
                swallowed += 1
            } else {
                lostEnergy += amt[k][3] * area
                lostCells += 1
            }
            amt[k] = .zero
        }
        for k in 0..<n where grid.kappa[k] > 0 {
            let w = grid.kappa[k]
            if oldK[k] == 0 { grid.forced.insert(k); uncovered += 1 }
            let a = amt[k]
            grid.rho[k] = a[0] / w; grid.mx[k] = a[1] / w; grid.my[k] = a[2] / w; grid.en[k] = a[3] / w; grid.tr[k] = a[4] / w
        }
        grid.buildGroups()
        grid.equalizeGroups()
        grid.forced.removeAll()
        // A sliver opened by a crack with no gas next to it (sealed on all sides) starts filled with still outside air,
        // not vacuum (a vacuum front is fragile on a grid). The tiny energy this adds is booked against the lost
        // energy so the books stay closed.
        let airRho = outside / (gasR * 293.15)
        for k in 0..<n where grid.kappa[k] > 0 && !(grid.rho[k] > GasFlowGrid.rhoFloor) {
            let e = outside / (gamma - 1)
            lostEnergy -= grid.kappa[k] * area * (e - (grid.en[k].isFinite ? grid.en[k] : 0))
            grid.rho[k] = airRho; grid.mx[k] = 0; grid.my[k] = 0; grid.en[k] = e; grid.tr[k] = 0
            vacuumCells += 1
        }
        if channelsOn { handBackChannelGas() }
    }

    /// Connected gas regions (cells joined by open faces). Region id per cell, -1 for covered cells.
    static func regions(_ g: GasFlowGrid, extraLinks: [(Int, Int)] = []) -> [Int] {
        let n = g.nx * g.ny
        var id = [Int](repeating: -1, count: n)
        var links: [Int: [Int]] = [:]
        for (a, b) in extraLinks { links[a, default: []].append(b); links[b, default: []].append(a) }
        var next = 0
        // One stack for the whole grid and no per-cell neighbour list: this runs on every gas step until the wall
        // opens (research/perf-profile/GAS_SPEEDUP.md).
        var stack: [Int] = []
        stack.reserveCapacity(n)
        let linked = !links.isEmpty
        for s in 0..<n where g.kappa[s] > 0 && id[s] < 0 {
            stack.append(s)
            id[s] = next
            while let k = stack.popLast() {
                @inline(__always) func visit(_ m: Int) {
                    if g.kappa[m] > 0 && id[m] < 0 { id[m] = next; stack.append(m) }
                }
                let i = k % g.nx, j = k / g.nx
                if i < g.nx - 1 && g.ax[i + 1 + (g.nx + 1) * j] > 0 { visit(k + 1) }
                if i > 0 && g.ax[i + (g.nx + 1) * j] > 0 { visit(k - 1) }
                if j < g.ny - 1 && g.ay[i + g.nx * (j + 1)] > 0 { visit(k + g.nx) }
                if j > 0 && g.ay[i + g.nx * j] > 0 { visit(k - g.nx) }
                if linked, let extra = links[k] { for m in extra { visit(m) } }
            }
            next += 1
        }
        return id
    }

    static func inside(_ p: Point, _ poly: [Point]) -> Bool {
        var c = false
        var j = poly.count - 1
        for i in poly.indices {
            let a = poly[i], b = poly[j]
            if (a.y > p.y) != (b.y > p.y) && p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { c.toggle() }
            j = i
        }
        return c
    }

    // MARK: gas step

    /// Start a gas step: wall pressures from the piston problem, held forces, and how many solid steps it spans.
    private mutating func startMacro(position: [Point], velocity: [Point], dt: Double?) {
        let n = grid.nx * grid.ny
        var nsum = [Point](repeating: .zero, count: n)
        var wvn = [Double](repeating: 0, count: n), ln = wvn
        for p in pieces {
            let v = (1 - p.tMid) * velocity[p.a] + p.tMid * velocity[p.b]
            nsum[p.cell] += p.len * p.normal
            wvn[p.cell] += simd_dot(v, p.normal) * p.len
            ln[p.cell] += p.len
        }
        var cellP = [Double](repeating: 0, count: n)
        for k in 0..<n where ln[k] > 0 {
            // A crumb of gas sealed between pieces pushes no harder than the outside air (see GasFlowGrid.sliver).
            if grid.sliver[k] { cellP[k] = outside; continue }
            let r = grid.rho[k], u = Point(grid.mx[k], grid.my[k]) / r
            let pr = max(grid.pressure(k), GasFlowGrid.pFloor)
            let nl = simd_length(nsum[k])
            if nl < 1e-9 * ln[k] { cellP[k] = pr; continue }
            let e = nsum[k] / nl
            cellP[k] = GasFlowGrid.pistonPressure(rho: r, u: simd_dot(u, e), p: pr, wallU: wvn[k] / ln[k], gamma: gamma)
        }
        // The gas side: each piece's full pressure force, for its work on the gas; none on a sealed crumb, which the wall
        // then neither pushes nor squeezes (its pieces also stay out of the outside-air work, so the books close).
        pieceSealed = pieces.map { grid.sliver[$0.cell] }
        pieceForce = pieces.indices.map { pieceSealed[$0] ? 0 : cellP[pieces[$0].cell] * pieces[$0].len }
        var force: [Int: Point] = [:]
        for p in pieces {
            let f = (cellP[p.cell] - outside) * p.len * p.normal
            force[p.a, default: .zero] += (1 - p.tMid) * f
            force[p.b, default: .zero] += p.tMid * f
        }
        channelHeld = []
        if channelsOn { holdChannelForces(position: position, force: &force) }
        heldNodes = force.keys.sorted()
        heldForce = heldNodes.map { force[$0]! }
        x0 = position
        macroSteps = 0
        elapsed = 0
        energyAtStart = storedEnergy
        if let dt {
            var vmax = 1e-300
            for i in heldNodes { vmax = max(vmax, simd_length(velocity[i])) }
            let byGas = grid.maxStableDt() / dt
            let byWall = 0.25 * grid.h / (vmax * dt)
            macroLength = max(1, min(10_000, Int(min(byGas, byWall))))
        } else {
            macroLength = 1
        }
    }

    /// Add the held wall forces to `force` (nodes of the current mesh).
    func applyForces(to force: inout [Point]) {
        // The host's nodes are the first range; with no other body every held node is the host's.
        guard ranges.count > 1 else {
            for (k, i) in heldNodes.enumerated() { force[i] += heldForce[k] }
            return
        }
        let hostCount = ranges[0].count
        for (k, i) in heldNodes.enumerated() where i < hostCount { force[i] += heldForce[k] }
    }

    /// The held forces on the `index`-th other body (0 for the first after the host), in that body's own node numbers.
    func applyForces(toNeighbour index: Int, _ force: inout [Point]) {
        let r = ranges[index + 1]
        for (k, i) in heldNodes.enumerated() where i >= r.base && i < r.base + r.count { force[i - r.base] += heldForce[k] }
    }

    /// One solid step. `position` is the new solid position (after a crack split, in the new mesh's node numbering, with
    /// `sources` mapping each new node to the node it came from). Ends the gas step when it is due, then adds the held
    /// forces for the new position to `force`. Returns false if the gas failed.
    mutating func advance(position hostPosition: [Point], mesh: Mesh, meshVersion hostVersion: Int, seams: [CrackSeam], sources hostSources: [Int]?,
                          neighbours: [Neighbour] = [], time: Double, dt: Double, force: inout [Point]) -> Bool {
        GasClock.start()
        let position: [Point], sources: [Int]?, meshVersion: Int
        if neighbours.isEmpty {
            position = hostPosition; sources = hostSources; meshVersion = hostVersion
        } else {
            position = hostPosition + neighbours.flatMap(\.position)
            meshVersion = hostVersion + neighbours.reduce(0) { $0 + $1.meshVersion }
            if hostSources == nil && neighbours.allSatisfy({ $0.sources == nil }) {
                sources = nil
            } else {
                // Each new node's old number in the combined numbering of the step before.
                var s: [Int] = []
                s.reserveCapacity(position.count)
                s += (hostSources ?? Array(0..<hostPosition.count)).map { $0 + ranges[0].base }
                for (k, nb) in neighbours.enumerated() { s += (nb.sources ?? Array(0..<nb.position.count)).map { $0 + ranges[k + 1].base } }
                sources = s
            }
        }
        if macroSteps == 0 { startTime = time }
        macroSteps += 1
        elapsed += dt
        // Where each held node is now (an old node that split is where its first daughter is).
        var now: [Int: Point] = [:]
        if let sources {
            for (k, s) in sources.enumerated() where now[s] == nil { now[s] = position[k] }
        }
        func at(_ i: Int) -> Point { sources == nil ? position[i] : (now[i] ?? x0[i]) }
        var moved = 0.0
        var pending = 0.0
        for (k, i) in heldNodes.enumerated() {
            let d = at(i) - x0[i]
            moved = max(moved, simd_length_squared(d))
            pending += simd_dot(heldForce[k], d)
        }
        let due = macroSteps >= macroLength || sources != nil || meshVersion != boundaryVersion
            || moved > 0.25 * grid.h * grid.h
        guard due else {
            storedEnergy = energyAtStart - pending
            applyForces(to: &force)
            GasClock.end(0)
            return true
        }
        // Finish the gas step over the elapsed time.
        let area = grid.h * grid.h
        let T = elapsed
        let disp: [Point] = pieces.map { p in (1 - p.tMid) * (at(p.a) - x0[p.a]) + p.tMid * (at(p.b) - x0[p.b]) }
        let holds = beginHolds(T)
        var e = 0.0
        var count = 0
        GasClock.end(1)
        while e < T * (1 - 1e-12) {
            let d = min(grid.maxStableDt(), T - e)
            guard d.isFinite, d > 0, count < 2000 else { return false }
            GasClock.end(2)
            grid.fluxStep(d)
            let share = d / T
            for (q, p) in pieces.enumerated() {
                let f = pieceForce[q]
                grid.xm[p.cell] -= f * p.normal.x * d / area
                grid.xn[p.cell] -= f * p.normal.y * d / area
                grid.xe[p.cell] -= f * simd_dot(p.normal, disp[q]) * share / area
            }
            GasClock.end(6)
            grid.finish()
            GasClock.end(7)
            e += d
            count += 1
        }
        finishHolds(holds)
        substeps += count
        gasSteps += 1
        for (q, p) in pieces.enumerated() where !pieceSealed[q] { swept += p.len * simd_dot(p.normal, disp[q]) }
        if channelsOn {
            // Crack gas loses the work its held force did on the faces (full pressure; the outside air's share goes to
            // `swept`, as for the grid's wall pieces).
            for c in channelHeld {
                let ra: Point = at(c.right.0) - x0[c.right.0], rb: Point = at(c.right.1) - x0[c.right.1]
                let la: Point = at(c.left.0) - x0[c.left.0], lb: Point = at(c.left.1) - x0[c.left.1]
                let d: Point = 0.5 * (ra + rb) - 0.5 * (la + lb)
                let dv = c.length * simd_dot(c.dir, d)
                guard var gas = channelGas[c.key] else { continue }
                gas.energy -= c.pressure * dv
                if gas.energy < 0 { channelClamp -= gas.energy; lostEnergy += gas.energy; gas.energy = 0 }
                channelGas[c.key] = gas
                swept += dv
            }
            flowThroughChannels(T)
        } else {
            flowThroughCracks(T)
        }
        addRelease(time: startTime, dt: T)
        // New outline (a crack split changes the mesh and its numbering).
        if meshVersion != boundaryVersion {
            boundaryVersion = meshVersion
            var next = ranges
            next[0].count = hostPosition.count
            if !neighbours.isEmpty {
                var base = hostPosition.count
                for (k, nb) in neighbours.enumerated() { next[k + 1] = (nb.part, base, nb.position.count); base += nb.position.count }
            }
            boundaryEdges = Self.combinedEdges(mesh, neighbours, ranges: next)
            pendingRanges = next
        }
        GasClock.end(8)
        rebuild(position: position, seams: seams, remap: true)
        GasClock.end(10)
        if grid.hasNaN() { return false }
        if breachTime == nil { checkBreach(time: time + dt) }
        if wallTornTime == nil, !PocketBoundary.ringCloses(walls.currentSides(mesh), position: position) { wallTornTime = time + dt }
        // Lost cells and what left the grid are already out of the grid's energy; they are booked as vented.
        storedEnergy = grid.totals().energy + outside * swept - ledgerOffset + channelEnergy
        GasClock.end(12)
        // Wall speed over the step just finished.
        var velocity = [Point](repeating: .zero, count: position.count)
        if let sources {
            for k in position.indices where sources[k] < x0.count { velocity[k] = (position[k] - x0[sources[k]]) / T }
        } else {
            for k in position.indices { velocity[k] = (position[k] - x0[k]) / T }
        }
        if let next = pendingRanges { ranges = next; pendingRanges = nil }
        startMacro(position: position, velocity: velocity, dt: dt)
        applyForces(to: &force)
        GasClock.end(11)
        return storedEnergy.isFinite
    }

    // MARK: Holding the grid's flow through a crack to the papers' value (PR 131's hold, Joseph's "Build the fix")

    /// The two sides of a held crack: open cells in the gap (within half its width of the line between its two faces,
    /// and within max(2 cells, width) of the middle), before (`a`) and after (`b`) that line along the crack.
    private func crackSides(_ c: HeldCrack) -> (a: [Int], b: [Int], mid: Point, along: Point)? {
        let d0 = c.q - c.p
        let l = simd_length(d0)
        guard l > 0, l.isFinite else { return nil }
        let d = d0 / l, along = Point(-d.y, d.x), mid = 0.5 * (c.p + c.q)
        let h = grid.h, r = max(2 * h, c.width)
        let fx = (mid.x - grid.origin.x) / h, fy = (mid.y - grid.origin.y) / h, fr = r / h
        guard fx + fr >= 0, fy + fr >= 0, fx - fr < Double(grid.nx), fy - fr < Double(grid.ny) else { return nil }
        let i0 = max(0, Int(floor(fx - fr))), i1 = min(grid.nx - 1, Int(floor(fx + fr)))
        let j0 = max(0, Int(floor(fy - fr))), j1 = min(grid.ny - 1, Int(floor(fy + fr)))
        var a: [Int] = [], b: [Int] = []
        for j in j0...j1 { for i in i0...i1 {
            let k = i + grid.nx * j
            guard grid.kappa[k] > 0 else { continue }
            let v = grid.centre(k) - mid
            guard simd_length(v) <= r, abs(simd_dot(v, d)) <= 0.5 * c.width else { continue }
            if simd_dot(v, along) < 0 { a.append(k) } else { b.append(k) }
        } }
        guard !a.isEmpty, !b.isEmpty else { return nil }
        return (a, b, mid, along)
    }

    /// Mass-weighted mean state of some cells: mass, volume, density, velocity, pressure, tracer share.
    private func meanState(_ cells: [Int]) -> (m: Double, vol: Double, rho: Double, u: Point, p: Double, share: Double) {
        let area = grid.h * grid.h
        var m = 0.0, mom = Point.zero, e = 0.0, vol = 0.0, t = 0.0
        for k in cells {
            let w = grid.kappa[k] * area
            m += w * grid.rho[k]; mom += w * Point(grid.mx[k], grid.my[k]); e += w * grid.en[k]; vol += w; t += w * grid.tr[k]
        }
        guard m > 0, vol > 0 else { return (0, vol, 0, .zero, 0, 0) }
        let rho = m / vol, u = mom / m
        let p = max((gamma - 1) * (e / vol - 0.5 * rho * simd_length_squared(u)), GasFlowGrid.pFloor)
        return (m, vol, rho, u, p, t / m)
    }

    /// Orifice formula through a gap of the given width (per metre of depth) from the upstream state to the downstream
    /// static pressure, with the papers' coefficient. Returns the mass flow, coefficient, jet speed and stagnation
    /// enthalpy, or nil if there is no flow that way.
    private func orifice(width: Double, up: (rho: Double, u: Point, p: Double), downPressure: Double)
        -> (mdot: Double, cd: Double, speed: Double, h0: Double)? {
        let g = gamma
        let m2 = simd_length_squared(up.u) * up.rho / (g * up.p)
        let f = 1 + 0.5 * (g - 1) * m2
        let p0 = up.p * pow(f, g / (g - 1)), rho0 = up.rho * pow(f, 1 / (g - 1))
        let ratio = downPressure / p0
        guard ratio < 1, p0 > 0, rho0 > 0 else { return nil }
        let critical = pow(2 / (g + 1), g / (g - 1))
        let psi = ratio <= critical
            ? (g * pow(2 / (g + 1), (g + 1) / (g - 1))).squareRoot()
            : (2 * g / (g - 1) * (pow(ratio, 2 / g) - pow(ratio, (g + 1) / g))).squareRoot()
        let cd = GasFlow.dischargeCoefficient(pressureRatio: ratio, gamma: g)
        let speed = ratio <= critical
            ? (2 * g / (g + 1) * p0 / rho0).squareRoot()
            : (2 * g / (g - 1) * p0 / rho0 * (1 - pow(ratio, (g - 1) / g))).squareRoot()
        return (cd * width * (p0 * rho0).squareRoot() * psi, cd, speed, g / (g - 1) * p0 / rho0)
    }

    private func stagnationPressure(_ s: (m: Double, vol: Double, rho: Double, u: Point, p: Double, share: Double)) -> Double {
        let g = gamma
        let m2 = simd_length_squared(s.u) * s.rho / (g * s.p)
        return s.p * pow(1 + 0.5 * (g - 1) * m2, g / (g - 1))
    }

    /// Move up to `dm` of gas from `donors` to `receivers`. Each donor gives the same share of its gas, carrying its
    /// own total enthalpy, so mass, energy and tracer are moved exactly; receivers take it by volume. `jet`, if given,
    /// adds the momentum dm x speed along that direction (the jet leaving the gap). At most a fifth of the donors' gas
    /// moves in one go. Returns the mass moved.
    @discardableResult
    private mutating func moveGas(_ dm: Double, from donors: [Int], to receivers: [Int], jet: Point?) -> Double {
        let area = grid.h * grid.h
        let donorMass = donors.reduce(0.0) { $0 + grid.kappa[$1] * area * grid.rho[$1] }
        let rvol = receivers.reduce(0.0) { $0 + grid.kappa[$1] * area }
        guard dm > 0, donorMass > 0, rvol > 0 else { return 0 }
        let moved = min(dm, 0.2 * donorMass)
        let frac = moved / donorMass
        var outE = 0.0, outT = 0.0
        for k in donors {
            let w = grid.kappa[k] * area
            let p = grid.pressure(k)
            outE += frac * (grid.en[k] + p) * w
            outT += frac * grid.tr[k] * w
            grid.en[k] -= frac * (grid.en[k] + p)
            grid.rho[k] *= 1 - frac; grid.mx[k] *= 1 - frac; grid.my[k] *= 1 - frac; grid.tr[k] *= 1 - frac
        }
        for k in receivers {
            grid.rho[k] += moved / rvol; grid.tr[k] += outT / rvol; grid.en[k] += outE / rvol
            if let jet { grid.mx[k] += moved * jet.x / rvol; grid.my[k] += moved * jet.y / rvol }
        }
        return moved
    }

    struct HoldStart {
        let crack: HeldCrack
        let a: [Int], b: [Int]
        let slot: Int
        let target: Double       // orifice-formula mass for this gas step, signed along the crack (a to b positive)
        let speed: Double
        let along: Point
        let blend: Double        // share left to the grid's own flow (0 = fully held, 1 = grid)
    }

    /// Before the gas step: for each held crack, the orifice target for the step (upstream stagnation state from the
    /// pocket gas on the upstream side, as PR 131 takes it from the whole vessel, since on the grid the gas at the
    /// mouth is already speeding up into the crack), and the grid faces across the crack whose flow is summed.
    private mutating func beginHolds(_ T: Double) -> [HoldStart] {
        grid.watchX = []; grid.watchY = []; grid.watchedFlow = []
        guard !held.isEmpty else { return [] }
        let h = grid.h, nx = grid.nx, ny = grid.ny
        var out: [HoldStart] = []
        for c in held {
            let n = c.width / h
            let blend = min(1, max(0, (n - Self.blendFromCells) / (Self.holdCells - Self.blendFromCells)))
            guard blend < 1, let sides = crackSides(c) else { continue }
            let sa = meanState(sides.a), sb = meanState(sides.b)
            guard sa.m > 0, sb.m > 0 else { continue }
            let forward = stagnationPressure(sa) >= stagnationPressure(sb)
            let upSide = forward ? sides.a : sides.b
            let upMean = forward ? sa : sb
            // The vessel: pocket gas on the upstream side of the crack, when the upstream mouth holds pocket gas.
            var vessel = upSide
            if upMean.share > 0.5 {
                let sgn = forward ? -1.0 : 1.0
                let cells = (0..<(nx * ny)).filter { k in
                    grid.kappa[k] > 0 && grid.tr[k] > 0.5 * grid.rho[k] && sgn * simd_dot(grid.centre(k) - sides.mid, sides.along) > 0
                }
                if !cells.isEmpty { vessel = cells }
            }
            let v = meanState(vessel)
            guard v.m > 0, let q = orifice(width: c.width, up: (v.rho, v.u, v.p), downPressure: (forward ? sb : sa).p) else { continue }
            // Faces between an a-cell and a b-cell: together they cross the gap from wall to wall.
            let slot = grid.watchedFlow.count
            grid.watchedFlow.append(0)
            let inA = Set(sides.a), inB = Set(sides.b)
            for k in sides.a + sides.b {
                let i = k % nx, j = k / nx
                if i + 1 < nx {
                    let r = k + 1
                    if inA.contains(k) && inB.contains(r) { grid.watchX.append((i + 1 + (nx + 1) * j, slot, 1)) }
                    if inB.contains(k) && inA.contains(r) { grid.watchX.append((i + 1 + (nx + 1) * j, slot, -1)) }
                }
                if j + 1 < ny {
                    let u = k + nx
                    if inA.contains(k) && inB.contains(u) { grid.watchY.append((i + nx * (j + 1), slot, 1)) }
                    if inB.contains(k) && inA.contains(u) { grid.watchY.append((i + nx * (j + 1), slot, -1)) }
                }
            }
            out.append(HoldStart(crack: c, a: sides.a, b: sides.b, slot: slot, target: (forward ? 1 : -1) * q.mdot * T,
                                 speed: q.speed, along: sides.along, blend: blend))
        }
        return out
    }

    /// After the gas step: move the difference between what the grid passed and the target back across the crack
    /// (scaled by 1 - blend). Gas pushed the way the flow goes leaves at the jet speed; gas sent back gets no new momentum.
    private mutating func finishHolds(_ holds: [HoldStart]) {
        defer { grid.watchX = []; grid.watchY = []; grid.watchedFlow = [] }
        guard !holds.isEmpty else { return }
        for hs in holds {
            let gridFlow = grid.watchedFlow[hs.slot]
            let want = (1 - hs.blend) * (gridFlow - hs.target)   // > 0: too much went a to b; move it back
            var corr = 0.0
            if want != 0 {
                let back = want > 0
                let forward = hs.target >= 0
                let downstream = back != forward
                let jet = downstream ? (forward ? 1.0 : -1.0) * hs.speed * hs.along : nil
                let moved = moveGas(abs(want), from: back ? hs.b : hs.a, to: back ? hs.a : hs.b, jet: jet)
                if moved < abs(want) * (1 - 1e-12) { holdLimitHits += 1 }
                corr = back ? moved : -moved
            }
            holdSteps += 1
            holdTarget += hs.target; holdGrid += gridFlow; holdNet += gridFlow - corr
        }
        grid.repairPositivity()
        grid.equalizeGroups()
    }

    /// Gas through bridged cracks by the orifice formula with the papers' discharge coefficient.
    private mutating func flowThroughCracks(_ T: Double) {
        peakThroat = nil
        for o in orifices {
            // Gas next to each mouth: open cells within max(2 cells, the widest gap) of it, on the gas side (as PR 131's
            // stencils, which grow with the gap).
            let r = max(2 * grid.h, o.widths.max() ?? 0)
            var stencils: [[Int]] = []
            for m in o.mouths {
                var cells: [Int] = []
                // A mouth off the grid (a piece carried it away) has no gas next to it.
                let fx = (m.mid.x - grid.origin.x) / grid.h, fy = (m.mid.y - grid.origin.y) / grid.h, fr = r / grid.h
                if fx.isFinite, fy.isFinite, fx + fr >= 0, fy + fr >= 0, fx - fr < Double(grid.nx), fy - fr < Double(grid.ny) {
                    let i0 = max(0, Int(floor(fx - fr))), i1 = min(grid.nx - 1, Int(floor(fx + fr)))
                    let j0 = max(0, Int(floor(fy - fr))), j1 = min(grid.ny - 1, Int(floor(fy + fr)))
                    for j in j0...j1 { for i in i0...i1 {
                        let k = i + grid.nx * j
                        guard grid.kappa[k] > 0 else { continue }
                        let c = grid.centre(k) - m.mid
                        if simd_length(c) <= r, simd_dot(c, m.normal) > 0 { cells.append(k) }
                    } }
                }
                stencils.append(cells)
            }
            let states = stencils.map { meanState($0) }
            guard let up = states.indices.filter({ states[$0].m > 0 }).max(by: { stagnationPressure(states[$0]) < stagnationPressure(states[$1]) }),
                  let down = states.indices.filter({ states[$0].m > 0 && $0 != up }).min(by: { states[$0].p < states[$1].p }),
                  case let throat = o.throat(o.mouths[up].face, o.mouths[down].face), throat > 0,
                  let q = orifice(width: throat, up: (states[up].rho, states[up].u, states[up].p), downPressure: states[down].p)
            else { continue }
            let moved = moveGas(q.mdot * T, from: stencils[up], to: stencils[down], jet: q.speed * o.mouths[down].normal)
            guard moved > 0 else { continue }
            peakThroat = max(peakThroat ?? 0, throat)
            orificeMass += moved
        }
        grid.repairPositivity()
        grid.equalizeGroups()
    }

    /// Simplified release (as the lumped model): the gas share goes into the pocket gas, with the gas the fill makes.
    private mutating func addRelease(time: Double, dt: Double) {
        let delivered = base.releaseDuring(time, dt)
        guard delivered > 0 else { return }
        let share = settings.release?.gasShare ?? 0
        released += delivered
        releasedToGas += share * delivered
        base.released = released
        base.releasedToGas = releasedToGas
        let massAdded = base.fillEnergy > 0 ? base.fillGas * delivered / base.fillEnergy * settings.molarMass : 0
        var cells = (0..<(grid.nx * grid.ny)).filter { grid.kappa[$0] > 0 && grid.tr[$0] > 0.5 * grid.rho[$0] }
        if cells.isEmpty, let best = (0..<(grid.nx * grid.ny)).filter({ grid.kappa[$0] > 0 }).max(by: { grid.tr[$0] / grid.rho[$0] < grid.tr[$1] / grid.rho[$1] }) {
            cells = [best]
        }
        let vol = cells.reduce(0.0) { $0 + grid.kappa[$1] } * grid.h * grid.h
        for k in cells {
            grid.en[k] += share * delivered / vol
            grid.rho[k] += massAdded / vol
            grid.tr[k] += massAdded / vol
        }
        grid.equalizeGroups()
    }

    /// Breached once the pocket gas region reaches the grid's outer edge (through open cells or a crack orifice).
    private mutating func checkBreach(time: Double) {
        var links: [(Int, Int)] = []
        for o in orifices {
            let cells = o.mouths.map { m in grid.cellAt(m.mid + 0.75 * grid.h * m.normal).flatMap { grid.kappa[$0] > 0 ? $0 : nil } }
            guard let first = cells.indices.first(where: { cells[$0] != nil }) else { continue }
            for i in cells.indices where i != first {
                if let c = cells[i], o.throat(o.mouths[first].face, o.mouths[i].face) > 0 { links.append((cells[first]!, c)) }
            }
        }
        let id = Self.regions(grid, extraLinks: links)
        let nx = grid.nx, ny = grid.ny
        var pocket = [Bool](repeating: false, count: nx * ny)   // by region number
        for k in 0..<(nx * ny) where grid.kappa[k] > 0 && grid.tr[k] > 0.5 * grid.rho[k] { pocket[id[k]] = true }
        for k in 0..<(nx * ny) where grid.kappa[k] > 0 && pocket[id[k]] {
            if k % nx == 0 || k % nx == nx - 1 || k / nx == 0 || k / nx == ny - 1 {
                breachTime = time
                breachPressure = pocketPressure().mean
                return
            }
        }
    }

    // MARK: Gas in thin cracks (`GasFlow.crackChannels`, off by default)

    /// Crack gas energy (J/m), part of the stored energy.
    var channelEnergy: Double { channelGas.values.reduce(0) { $0 + $1.energy } }

    /// Lines of fully broken bridged faces (faces sharing a node are neighbours), their mouths, and the gas kept for each
    /// face. A face that is no longer one of them hands its gas back to the grid after the rebuild.
    private mutating func buildChannels(position: [Point], faces: [OpenCrackFace], openings: [Double], intact: Set<Int>,
                                        edges: [Edge], bridgeEdges: [SIMD2<Int>: Int]) {
        channelLines = []
        channelLive = []
        let leaking = faces.indices.filter { !intact.contains($0) }
        guard !leaking.isEmpty else { return }
        var parent: [Int: Int] = [:]
        func root(_ x: Int) -> Int {
            if parent[x] == nil { parent[x] = x }
            var r = x
            while let p = parent[r], p != r { r = p }
            return r
        }
        var byNode: [Int: [Int]] = [:]
        for k in leaking {
            let f = faces[k]
            let r = root(f.left.a)
            for v in [f.left.b, f.right.a, f.right.b] { let s = root(v); if s != r { parent[s] = r } }
            for v in Set([f.left.a, f.left.b, f.right.a, f.right.b]) { byNode[v, default: []].append(k) }
        }
        var groups: [Int: [Int]] = [:]
        for k in leaking { groups[root(faces[k].left.a), default: []].append(k) }
        var mouths: [Int: [(mid: Point, normal: Point, face: Int)]] = [:]
        for e in edges {
            guard let k = bridgeEdges[SIMD2(e.a, e.b)], !intact.contains(k) else { continue }
            let pa = position[e.a], pb = position[e.b]
            let d = pb - pa
            let l = simd_length(d)
            guard l > 0 else { continue }
            mouths[root(faces[k].left.a), default: []].append((0.5 * (pa + pb), Point(d.y, -d.x) / l, k))
        }
        for (r, list) in groups.sorted(by: { $0.key < $1.key }) {
            var local: [Int: Int] = [:]
            for (i, k) in list.enumerated() { local[k] = i }
            var keys: [SIMD2<Int>] = [], mids: [Point] = [], nodes: [(Int, Int, Int, Int)] = []
            for k in list {
                let f = faces[k]
                let key = SIMD2(f.corners.a, f.corners.b)
                let length = 0.5 * (simd_distance(position[f.left.a], position[f.left.b]) + simd_distance(position[f.right.a], position[f.right.b]))
                var gas = channelGas[key] ?? CrackChannel.Face(length: length, width: openings[k])
                gas.length = length
                gas.width = openings[k]
                channelGas[key] = gas
                let mid = 0.25 * (position[f.left.a] + position[f.left.b] + position[f.right.a] + position[f.right.b])
                channelMid[key] = mid
                channelLive.insert(key)
                keys.append(key); mids.append(mid); nodes.append((f.left.a, f.left.b, f.right.a, f.right.b))
            }
            var links: [CrackChannel.Link] = []
            var seen = Set<SIMD2<Int>>()
            for (i, k) in list.enumerated() {
                let f = faces[k]
                for v in Set([f.left.a, f.left.b, f.right.a, f.right.b]) {
                    for m in byNode[v] ?? [] {
                        guard let j = local[m], j > i, seen.insert(SIMD2(i, j)).inserted else { continue }
                        links.append(CrackChannel.Link(a: i, b: j, distance: max(simd_distance(mids[i], mids[j]), 1e-12)))
                    }
                }
            }
            let ms = (mouths[r] ?? []).map { (mid: $0.mid, normal: $0.normal, face: local[$0.face]!, width: openings[$0.face]) }
            channelLines.append(ChannelLine(keys: keys, links: links, mouths: ms, nodes: nodes))
        }
    }

    /// Gas kept for faces that are no longer thin broken faces (opened wide enough for the grid, bonded again, or gone)
    /// goes to the open cells round where the face was; with none there it counts as vented.
    private mutating func handBackChannelGas() {
        for key in channelGas.keys.sorted(by: { ($0.x, $0.y) < ($1.x, $1.y) }) where !channelLive.contains(key) {
            let gas = channelGas.removeValue(forKey: key)!
            let mid = channelMid.removeValue(forKey: key)
            guard gas.mass > 0 || gas.energy > 0 else { continue }
            let cells = mid.map { mouthCells($0, normal: nil, radius: max(2 * grid.h, gas.width)) } ?? []
            if giveGas(gas.mass, gas.energy, gas.tracer, to: cells) {
                channelHandedBack += gas.mass
            } else {
                lostEnergy += gas.energy
                channelLost += gas.mass
            }
        }
    }

    /// Hold each wet crack face's gas force (gauge, on its wetted length) on its four nodes for this gas step.
    private mutating func holdChannelForces(position: [Point], force: inout [Int: Point]) {
        for line in channelLines {
            for (i, key) in line.keys.enumerated() {
                guard let gas = channelGas[key], !gas.shut, gas.wet > 0, gas.mass > 0, gas.volume > 0 else { continue }
                let p = (gamma - 1) * gas.energy / gas.volume
                let (la, lb, ra, rb) = line.nodes[i]
                let chord = position[lb] - position[la]
                let l = simd_length(chord)
                guard l > 0, p.isFinite else { continue }
                var n = Point(chord.y, -chord.x) / l
                let gap = 0.5 * (position[ra] + position[rb]) - 0.5 * (position[la] + position[lb])
                if simd_dot(gap, n) < 0 { n = -n }
                let len = gas.wet * gas.length
                let f = 0.5 * (p - outside) * len * n
                force[ra, default: .zero] += f; force[rb, default: .zero] += f
                force[la, default: .zero] -= f; force[lb, default: .zero] -= f
                channelHeld.append(ChannelHold(key: key, left: (la, lb), right: (ra, rb), dir: n, pressure: p, length: len))
            }
        }
    }

    /// Open cells within `radius` of a point (on the gas side of `normal`, if given).
    private func mouthCells(_ mid: Point, normal: Point?, radius r: Double) -> [Int] {
        var cells: [Int] = []
        let fx = (mid.x - grid.origin.x) / grid.h, fy = (mid.y - grid.origin.y) / grid.h, fr = r / grid.h
        guard fx.isFinite, fy.isFinite, fx + fr >= 0, fy + fr >= 0, fx - fr < Double(grid.nx), fy - fr < Double(grid.ny) else { return [] }
        let i0 = max(0, Int(floor(fx - fr))), i1 = min(grid.nx - 1, Int(floor(fx + fr)))
        let j0 = max(0, Int(floor(fy - fr))), j1 = min(grid.ny - 1, Int(floor(fy + fr)))
        for j in j0...j1 { for i in i0...i1 {
            let k = i + grid.nx * j
            guard grid.kappa[k] > 0 else { continue }
            let c = grid.centre(k) - mid
            if simd_length(c) <= r, normal.map({ simd_dot(c, $0) > 0 }) ?? true { cells.append(k) }
        } }
        return cells
    }

    /// Take up to `dm` of gas from some cells (each gives the same share, with its own total enthalpy). Returns what was
    /// taken: mass, energy and tracer.
    private mutating func takeGas(_ dm: Double, from donors: [Int]) -> (mass: Double, energy: Double, tracer: Double) {
        let area = grid.h * grid.h
        let donorMass = donors.reduce(0.0) { $0 + grid.kappa[$1] * area * grid.rho[$1] }
        guard dm > 0, donorMass > 0 else { return (0, 0, 0) }
        let moved = min(dm, 0.9 * donorMass)
        let frac = moved / donorMass
        var outE = 0.0, outT = 0.0
        for k in donors {
            let w = grid.kappa[k] * area
            let p = grid.pressure(k)
            outE += frac * (grid.en[k] + p) * w
            outT += frac * grid.tr[k] * w
            grid.en[k] -= frac * (grid.en[k] + p)
            grid.rho[k] *= 1 - frac; grid.mx[k] *= 1 - frac; grid.my[k] *= 1 - frac; grid.tr[k] *= 1 - frac
        }
        return (moved, outE, outT)
    }

    /// Add gas to some cells by volume. False if there is no open cell.
    @discardableResult
    private mutating func giveGas(_ dm: Double, _ de: Double, _ dtr: Double, to receivers: [Int]) -> Bool {
        let area = grid.h * grid.h
        let rvol = receivers.reduce(0.0) { $0 + grid.kappa[$1] * area }
        guard rvol > 0 else { return false }
        for k in receivers { grid.rho[k] += dm / rvol; grid.en[k] += de / rvol; grid.tr[k] += dtr / rvol }
        return true
    }

    /// Gas along each thin crack and through its mouths (`CrackChannel.advance`), over one gas step.
    private mutating func flowThroughChannels(_ T: Double) {
        peakThroat = nil
        let fixed = flow.crackViscosity
        for line in channelLines {
            var faces = line.keys.map { channelGas[$0]! }
            let r = max(2 * grid.h, line.mouths.map { $0.width }.max() ?? 0)
            let stencils = line.mouths.map { mouthCells($0.mid, normal: $0.normal, radius: r) }
            let g = gamma
            let stats = CrackChannel.advance(&faces, links: line.links, mouths: line.mouths.map { $0.face }, time: T, gamma: g, gasR: gasR,
                                             viscosity: { fixed ?? CrackChannel.viscosity($0) },
                                             gas: { k in
                                                 let s = meanState(stencils[k])
                                                 guard s.m > 0 else { return nil }
                                                 return CrackChannel.MouthGas(pressure: s.p, density: s.rho, speed: simd_length(s.u),
                                                                              enthalpy: g / (g - 1) * s.p / s.rho + 0.5 * simd_length_squared(s.u), mass: s.m)
                                             },
                                             take: { k, m in takeGas(m, from: stencils[k]) },
                                             give: { k, m, e, tr in if !giveGas(m, e, tr, to: stencils[k]) { lostEnergy += e; channelLost += m } })
            for (i, key) in line.keys.enumerated() { channelGas[key] = faces[i] }
            channelSubsteps += stats.substeps
            channelHalvings += stats.halvings
            channelMassIn += stats.massIn
            channelMassOut += stats.massOut
            channelClamp += stats.clampEnergy
            lostEnergy -= stats.clampEnergy
            if stats.massOut > 0 || stats.massIn > 0 {
                for m in line.mouths { peakThroat = max(peakThroat ?? 0, m.width) }
            }
        }
        grid.repairPositivity()
        grid.equalizeGroups()
    }

    // MARK: readings

    /// Volume-weighted pressure over the pocket gas (cells where most of the gas started in the pocket). Sealed crumbs
    /// are left out: they push on nothing, and a squeezed crumb's pressure would swamp the spread.
    func pocketPressure() -> (mean: Double, low: Double, high: Double, volume: Double, temperature: Double) {
        var pv = 0.0, v = 0.0, lo = Double.infinity, hi = -Double.infinity, mt = 0.0, m = 0.0
        let crumbs = grid.sliver.count == grid.nx * grid.ny
        for k in 0..<(grid.nx * grid.ny) where grid.kappa[k] > 0 && grid.tr[k] > 0.5 * grid.rho[k] && !(crumbs && grid.sliver[k]) {
            let w = grid.kappa[k], p = grid.pressure(k)
            pv += w * p; v += w; lo = min(lo, p); hi = max(hi, p)
            mt += w * grid.rho[k] * p / (grid.rho[k] * gasR); m += w * grid.rho[k]
        }
        let a = grid.h * grid.h
        guard v > 0 else { return (outside, outside, outside, 0, 293.15) }
        return (pv / v, lo, hi, v * a, mt / m)
    }

    func reading(time: Double) -> GasPocketReading {
        let p = pocketPressure()
        let amount = grid.totals().tracer / settings.molarMass
        var r = GasPocketReading(part: part, volume: p.volume, pressure: p.mean, temperature: p.temperature, amount: amount,
                                 startVolume: startVolume, startPressure: startPressure, gamma: gamma,
                                 released: released, releasedToGas: releasedToGas, releasedAsHeat: released - releasedToGas,
                                 releaseStart: base.releaseStart, breachTime: breachTime, vented: vented, breachPressure: breachPressure,
                                 crackVolume: 0, ventWidth: peakThroat, peakNonUniformity: 0)
        r.isFlowModel = true
        r.pressureSpread = p.mean > 0 && p.high.isFinite ? (p.high - p.low) / p.mean : 0
        r.gridCells = grid.nx * grid.ny
        r.cellSize = grid.h
        r.flowNotes = notes
        r.wallTornTime = wallTornTime
        if wallTornTime != nil && breachTime == nil {
            r.flowNotes.append("The pocket wall has torn, but no crack reaches the outside yet. The gas fills the crack; none has escaped.")
        }
        return r
    }

    /// Diagnostics for the checks.
    var diagnostics: String {
        String(format: "grid %dx%d, cell %.3f mm, %d gas steps (%d sub-steps), %d bridged crack faces now (folded gaps left to the grid %d times, hairline folded gaps bridged %d times), %.3g kg/m through crack gaps, swallowed %d, uncovered %d (%d sealed, started as outside air), lost %d cells (%.3g J/m), slope fallbacks %d, floor clamps %d (%.3g J/m), outline mismatches %d, wall first torn %@, held crack flow %d steps (target %.3g, grid %.3g, net %.3g kg/m, %d at limit)",
               grid.nx, grid.ny, grid.h * 1000, gasSteps, substeps, bridgedFaces, foldedFaces, foldedBridged, orificeMass, swallowed, uncovered, vacuumCells, lostCells,
               lostEnergy, grid.slopeFallbacks, grid.floorClamps, grid.floorEnergy, grid.geomMismatch,
               wallTornTime.map { String(format: "at %.1f µs", $0 * 1e6) } ?? "never",
               holdSteps, holdTarget, holdGrid, holdNet, holdLimitHits)
            + (channelsOn ? channelDiagnostics : "")
    }

    private var channelDiagnostics: String {
        let wet = channelGas.values.filter { $0.mass > 0 }
        let widest = wet.map(\.width).max() ?? 0
        return String(format: "; gas in thin cracks: %d faces in %d cracks now, %d holding gas (widest %.1f µm, %.3g J/m), %d sub-steps (%d halvings), %.3g kg/m in and %.3g out at mouths, %.3g kg/m handed back to the grid, %.3g lost, energy floor %.3g J/m",
                      channelGas.count, channelLines.count, wet.count, 1e6 * widest, channelEnergy, channelSubsteps, channelHalvings,
                      channelMassIn, channelMassOut, channelHandedBack, channelLost, channelClamp)
    }
}
