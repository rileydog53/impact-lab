import Foundation
import simd

public struct MaterialFractureSettings: Codable, Equatable, Sendable {
    public enum MeshPattern: String, CaseIterable, Codable, Sendable {
        case aligned = "Aligned"
        case staggered = "Staggered"
    }

    /// Legacy range, as a fraction of Young's modulus.
    public static let strengthRange = 0.005...0.08
    /// Legacy range for energy, used while strength is a fraction of E.
    public static let energyRange = 0.5...50.0
    /// Absolute cohesive strength in pascals, used when `strength` is set.
    public static let absoluteStrengthRange = 1e4...4e9
    /// Fracture energy in J/m² when `strength` is set (metal values are far above the legacy cap).
    public static let absoluteEnergyRange = 0.5...1e6

    /// Legacy strength as a fraction of E. Ignored whenever `strength` is set.
    public var strengthFraction = 0.030
    /// Cohesive strength in Pa. nil keeps the legacy fraction-of-E behaviour bit for bit.
    public var strength: Double?
    public var energy = 7.0
    /// Where `energy` came from when it is an estimate rather than a typed value.
    public var energySource: FractureEstimateSource?
    public var meshPattern: MeshPattern?
    public var pattern: MeshPattern { meshPattern ?? .aligned }

    public init() {}

    private enum CodingKeys: String, CodingKey { case strengthFraction, strength, energy, energySource, meshPattern }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        strengthFraction = try c.decodeIfPresent(Double.self, forKey: .strengthFraction) ?? 0.030
        strength = try c.decodeIfPresent(Double.self, forKey: .strength)
        energy = try c.decode(Double.self, forKey: .energy)
        energySource = try c.decodeIfPresent(FractureEstimateSource.self, forKey: .energySource)
        meshPattern = try c.decodeIfPresent(MeshPattern.self, forKey: .meshPattern)
    }

    /// A strength in Pa is saved without the (then ignored) fraction of E, so a saved scene reopens through the
    /// scene reader, which refuses a file that gives both.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let strength { try c.encode(strength, forKey: .strength) } else { try c.encode(strengthFraction, forKey: .strengthFraction) }
        try c.encode(energy, forKey: .energy)
        try c.encodeIfPresent(energySource, forKey: .energySource)
        try c.encodeIfPresent(meshPattern, forKey: .meshPattern)
    }

    public func resolvedStrength(young: Double) -> Double { strength ?? young * strengthFraction }
    public var usesAbsoluteStrength: Bool { strength != nil }
    public var activeEnergyRange: ClosedRange<Double> { usesAbsoluteStrength ? Self.absoluteEnergyRange : Self.energyRange }

    var isValid: Bool {
        (strength.map { Self.absoluteStrengthRange.contains($0) } ?? Self.strengthRange.contains(strengthFraction))
            && activeEnergyRange.contains(energy)
    }
}

public struct AssemblyPart: Codable, Equatable, Identifiable, Sendable {
    public struct Notch: Codable, Equatable, Sendable {
        public var centerFraction = 0.0
        public var widthFraction = 0.20
        public var depthFraction = 0.20

        public init() {}

        var isValid: Bool {
            (-0.30...0.30).contains(centerFraction) && (0.12...0.36).contains(widthFraction)
                && (0.02...0.45).contains(depthFraction)
        }
    }

    /// Extra layers of the same block. Every layer has its own material and, optionally, its own
    /// plasticity. When the body has fracture on, every layer has its own crack strength and
    /// toughness and every bond between neighbouring layers has its own (usually weaker) strength
    /// and toughness, so the layers can crack internally and delaminate along the bond.
    /// All the per-layer settings are optional on disk: nil reproduces a scene saved before they existed.
    public struct BondedLayer: Codable, Equatable, Sendable {
        public struct ThirdLayer: Codable, Equatable, Sendable {
            public var interfaceFraction: Double
            public var material: Material
            /// nil or Elastic keeps the layer elastic.
            public var plasticity: ImpactPlasticity?
            /// Crack strength and toughness inside this layer. nil: this layer does not crack.
            public var fracture: MaterialFractureSettings?
            /// Strength and toughness of the bond between the second and this third layer. nil: the bond does not fail.
            public var bond: MaterialFractureSettings?

            public init(interfaceFraction: Double = 0.75, material: Material = Material()) {
                self.interfaceFraction = interfaceFraction
                self.material = material
            }
        }

        public static let minimumFraction = 0.10
        public var interfaceFraction = 0.5
        public var material = Material(young: 2e6, density: 2000)
        public var third: ThirdLayer?
        /// Plasticity of the second layer. nil or Elastic keeps the layer elastic.
        public var plasticity: ImpactPlasticity?
        /// Crack strength and toughness inside the second layer. nil: this layer does not crack.
        public var fracture: MaterialFractureSettings?
        /// Strength and toughness of the bond between the first and second layer. nil: the bond does not fail.
        public var bond: MaterialFractureSettings?

        public init() {}

        var regions: [(fraction: Double, material: Material)] {
            var result = [(interfaceFraction, material)]
            if let third { result.append((third.interfaceFraction, third.material)) }
            return result
        }

        /// Plasticity of the second and third layers, in order.
        var layerPlasticity: [ImpactPlasticity?] { [plasticity] + (third.map { [$0.plasticity] } ?? []) }
        /// Crack settings of the second and third layers, in order.
        var layerFracture: [MaterialFractureSettings?] { [fracture] + (third.map { [$0.fracture] } ?? []) }
        /// Bond settings: first–second, then second–third.
        var bonds: [MaterialFractureSettings?] { [bond] + (third.map { [$0.bond] } ?? []) }
        var hasPlasticity: Bool { layerPlasticity.contains { $0?.response == .elastoplastic } }
        var hasFractureSettings: Bool { (layerFracture + bonds).contains { $0 != nil } }

        var isValid: Bool {
            let range = Self.minimumFraction...(1 - Self.minimumFraction)
            return regions.allSatisfy { fraction, material in
                range.contains(fraction) && material.isValidForAssembly
            } && (third.map { $0.interfaceFraction - interfaceFraction >= Self.minimumFraction - 1e-12 } ?? true)
                && layerPlasticity.allSatisfy { $0?.isValid ?? true }
                && zip(regions, layerFracture).allSatisfy { region, settings in
                    settings.map { $0.isValid && (region.material.provenance == nil || $0.usesAbsoluteStrength) } ?? true
                }
                && bonds.allSatisfy { settings in
                    settings.map { $0.isValid } ?? true
                }
        }
    }

    public enum Shape: String, CaseIterable, Codable, Sendable {
        case block = "Block"
        case enclosure = "Enclosure"
        case round = "Round body"
        /// Any polygon outline with holes, meshed by the general mesher (see `BodyOutline`).
        case outline = "Outline"
    }

    /// A kinematic boundary condition. Supported nodes never move.
    public enum Support: String, CaseIterable, Codable, Sendable {
        /// Every node is held: a rigid, immovable bench, floor or fixture.
        case fixed = "Fixed support"
        case clampLeft = "Clamp left edge"
        case clampRight = "Clamp right edge"
        case clampBottom = "Clamp bottom edge"
        case clampTop = "Clamp top edge"

        public var isFixture: Bool { self == .fixed }
    }

    /// A moving grip (a virtual test machine's crosshead): every node on one straight edge follows a prescribed
    /// rigid translation. The edge starts at rest and its velocity rises smoothly to `velocity` over `ramp`
    /// seconds (half a cosine), then stays constant. The force the grip exerts and the work it does are
    /// recorded. nil leaves the body exactly as before grips existed (test machine milestone, 2026-11-25).
    public struct Grip: Codable, Equatable, Sendable {
        public enum Edge: String, CaseIterable, Codable, Sendable {
            case left, right, bottom, top
            var support: Support {
                switch self {
                case .left: .clampLeft
                case .right: .clampRight
                case .bottom: .clampBottom
                case .top: .clampTop
                }
            }
            var opposite: Edge {
                switch self {
                case .left: .right
                case .right: .left
                case .bottom: .top
                case .top: .bottom
                }
            }
        }

        public var edge: Edge
        /// Crosshead velocity after the ramp, m/s, in the scene frame.
        public var velocity: Point
        /// Seconds over which the velocity rises from zero to `velocity`.
        public var ramp: Double

        public static let speedRange = 0.0...10.0
        public static let rampRange = 1e-7...10.0

        public init(edge: Edge, velocity: Point, ramp: Double) {
            self.edge = edge
            self.velocity = velocity
            self.ramp = ramp
        }

        var isValid: Bool {
            velocity.x.isFinite && velocity.y.isFinite && Self.speedRange.contains(simd_length(velocity))
                && Self.rampRange.contains(ramp)
        }

        /// Prescribed motion at time `t`: displacement from the start, velocity and acceleration.
        package func motion(at t: Double) -> (displacement: Point, velocity: Point, acceleration: Point) {
            guard t < ramp else { return ((t - ramp / 2) * velocity, velocity, .zero) }
            let phase = Double.pi * t / ramp
            return ((t / 2 - ramp / (2 * .pi) * sin(phase)) * velocity, (1 - cos(phase)) / 2 * velocity,
                    Double.pi / (2 * ramp) * sin(phase) * velocity)
        }
    }

    public static let velocityRange = -1000.0...1000.0
    /// The range every scene before 2026-11-24 was saved under (25 to 300 mm). Kept as a reference for the
    /// advisory notes; it no longer limits anything (Joseph's decision 2, Google Doc section 28).
    public static let sizeRange = 0.025...0.30
    /// Input bounds on a body's width and height. Not physics: they only keep values finite and the scene
    /// inside the range where millimetre display and double-precision contact tolerances stay meaningful.
    /// What a size costs to run is reported by the run-cost estimate and the advisory notes instead.
    public static let acceptedSizeRange = 0.0005...10.0
    public static let maximumSize = acceptedSizeRange.upperBound
    /// Legacy name kept for callers; a fixed support has the same accepted range as any body now.
    public static let fixtureWidthRange = acceptedSizeRange
    /// Body centre coordinates, in metres. An input bound, not physics.
    public static let centerRange = -10.0...10.0

    public var id = UUID()
    public var name: String
    public var shape: Shape
    public var center: Point
    public var size: Point
    public var wall: Double = 0.012
    public var angle = 0.0
    public var velocity = Point.zero
    public var material = Material()
    public var plasticity = ImpactPlasticity(response: .elastic)
    public var fracture: MaterialFractureSettings?
    public var refinement: AssemblyScene.Resolution?
    public var notch: Notch?
    public var bondedLayer: BondedLayer?
    /// nil keeps every node free, exactly as in scenes saved before supports existed.
    public var support: Support?
    /// More held edges beside `support` (which must then be a clamp, not a fixed support), so a body can be held on
    /// two, three or all four sides. nil for every body saved before 2026-12-09; the body is then held exactly as before.
    public var extraClamps: [Support]?
    /// nil for every body saved before grips existed.
    public var grip: Grip?
    /// The body's geometry when `shape` is `.outline`: outer boundary and holes in the body frame. Its bounding
    /// box is stretched to `size` and centred on `center`. nil for the legacy shapes.
    public var outline: BodyOutline?
    /// A sealed gas pocket in one of the outline's holes. nil (the default, and every scene saved before
    /// pockets existed) leaves the body exactly as before.
    public var gasPocket: GasPocket?
    /// This body is a charge made of an energetic fill that burns away into gas (J7). nil on every body saved before J7.
    public var charge: ChargeBody?
    /// Sliding friction of this body's surface, overriding the typical value for its material (0 = frictionless).
    /// Between two bodies that both set one, the pair uses √(a·b); one set value is used as is; nil on both keeps
    /// the typical value for the material pair (ContactFriction). nil in every scene saved before 2026-12-06.
    public var friction: Double?

    public init(_ name: String, shape: Shape = .block, center: Point = .zero,
                size: Point = Point(0.06, 0.06)) {
        self.name = name
        self.shape = shape
        self.center = center
        self.size = size
    }

    public var widthRange: ClosedRange<Double> { support == .fixed ? Self.fixtureWidthRange : Self.sizeRange }

    /// Every held edge: the main clamp plus the extra ones, each once. Empty for free bodies and fixed supports.
    public var clampEdges: [Support] {
        guard let support, !support.isFixture else { return [] }
        var edges = [support]
        for extra in extraClamps ?? [] where !extra.isFixture && !edges.contains(extra) { edges.append(extra) }
        return edges
    }

    /// Why a support cannot be used with the body's other settings, or nil when it can.
    public var supportConflict: String? {
        if support == nil, !(extraClamps ?? []).isEmpty { return "Extra clamped edges need a clamped edge to start from; choose the first held edge too." }
        if support?.isFixture == true, !(extraClamps ?? []).isEmpty { return "A fixed support is held everywhere already; remove the extra clamped edges." }
        if (extraClamps ?? []).contains(where: \.isFixture) { return "Extra held edges must be clamped edges, not a fixed support." }
        guard let support else { return nil }
        if velocity != .zero { return "A supported body starts at rest; set its velocity to zero." }
        if support.isFixture {
            if fracture != nil { return "A fixed support is rigid and never deforms, so it cannot crack; remove fracture or clamp an edge instead." }
            if plasticity.response != .elastic || bondedLayer?.hasPlasticity == true {
                return "A fixed support is rigid, so plasticity has no effect; set the response to Elastic."
            }
        } else if shape == .round {
            return "Round bodies have no straight edge to clamp; use a block, enclosure or outline."
        }
        return nil
    }

    /// Why the grip cannot be used with the body's other settings, or nil when it can.
    public var gripConflict: String? {
        guard let grip else { return nil }
        if velocity != .zero { return "A gripped body starts at rest; set its velocity to zero (the grip sets the speed)." }
        if shape == .round { return "Round bodies have no straight edge to grip; use a block, enclosure or outline." }
        if support == .fixed { return "A fixed support never moves, so it cannot also be gripped." }
        if let support, support != grip.edge.opposite.support {
            return "Clamp the edge opposite the grip (\(grip.edge.opposite.rawValue)), so the two never share a node."
        }
        if clampEdges.contains(grip.edge.support) { return "The grip edge (\(grip.edge.rawValue)) cannot also be clamped, so the two never share a node." }
        if !grip.isValid { return "Grip speed must be at most 10 m/s and its ramp between 0.1 µs and 10 s." }
        return nil
    }

    /// Why the gas pocket cannot be used with the body's other settings, or nil when it can.
    public var gasPocketConflict: String? {
        guard let pocket = gasPocket, pocket.enabled else { return nil }
        if shape != .outline { return "A gas pocket needs a drawn outline body with a hole to hold the gas." }
        guard let outline, outline.holes.indices.contains(pocket.hole) else { return "The gas pocket names a hole the outline does not have." }
        if support?.isFixture == true { return "A fixed support never deforms, so a gas pocket in it has no effect." }
        if let fill = pocket.release?.fill, PocketFill(id: fill) == nil { return "The gas pocket fill \"\(fill)\" is not in the materials sheet." }
        if !pocket.isValid { return "Gas pocket settings are out of range." }
        return nil
    }

    var isValid: Bool { isValid(resolution: .standard) }

    /// `resolution` is the mesh this body is actually calculated on (its own override, else the assembly mesh).
    func isValid(resolution: AssemblyScene.Resolution) -> Bool {
        widthRange(resolution: resolution).contains(size.x) && sizeRange(resolution: resolution).contains(size.y)
            && supportConflict == nil && gripConflict == nil && gasPocketConflict == nil
            && Self.centerRange.contains(center.x) && Self.centerRange.contains(center.y)
            && (-360...360).contains(angle)
            && Self.velocityRange.contains(velocity.x) && Self.velocityRange.contains(velocity.y)
            && (shape != .enclosure || (0.4 * min(size.x, size.y) >= 0.005 && (0.005...0.4 * min(size.x, size.y)).contains(wall)))
            && material.isValidForAssembly
            && plasticity.isValid && (fracture.map { shape != .round && (shape != .outline || $0.meshPattern == nil) && (material.provenance == nil || $0.usesAbsoluteStrength) && $0.isValid } ?? true)
            && outlineIssues.isEmpty
            && !name.isEmpty && name.count <= 48
            && (notch.map { shape == .block && $0.isValid } ?? true)
            && (bondedLayer.map { shape == .block && $0.isValid && notch == nil
                && (fracture != nil || !$0.hasFractureSettings) } ?? true)
    }

    /// Largest cell count a thin block may grow to when the mesh makes its cells near-square (see `blockCellCounts`).
    public static let thinBlockCellCap = 6000
    /// A block cell longer than this many times its height (or the reverse) counts as a sliver.
    public static let sliverAspect = 2.0
    /// Cells across the short side below which a sliver counts as thin; and the length-to-height ratio past which a sliver counts however fine.
    public static let acrossForBending = 8
    public static let hardSliverAspect = 4.0

    /// Test hook for before/after reports only: when set, blocks are meshed with the earlier counts (no near-square rule).
    package nonisolated(unsafe) static var legacyBlockCells = false

    /// Cells along x and y of a block. The base rule is about 9 mm cells, at least 3 across (times the mesh
    /// refinement). That rule gives a thin plate very long flat cells: a 40 × 2 mm plate got cells 15 times longer
    /// than tall, which came out about 27 times too stiff in bending (research/thin-plate-elements, 2026-12-10).
    /// So when a thin block (fewer than `acrossForBending` cells across its short side) would get cells more than
    /// `sliverAspect` times longer than tall, or any block would get cells more than `hardSliverAspect` times, the long
    /// direction gets more cells until they are near square, at most `thinBlockCellCap` cells in all. Every other block
    /// keeps exactly the old counts. Counts only ever go up.
    func blockCellCounts(refinement: Int) -> (x: Int, y: Int) {
        let nx0 = max(3, Int((size.x / 0.009).rounded())) * refinement
        let ny0 = max(3, Int((size.y / 0.009).rounded())) * refinement
        guard size.x > 0, size.y > 0, !Self.legacyBlockCells else { return (nx0, ny0) }
        let hx = size.x / Double(nx0), hy = size.y / Double(ny0)
        var nx = nx0, ny = ny0
        // Thin = fewer than 8 cells across the short side (the "about 8 across" the bending note already uses), or a
        // really long sliver (more than 4 to 1). A body with 8 or more cells across and a mild sliver is left alone.
        let fewAcross = min(nx0, ny0) < Self.acrossForBending
        let aspect = max(hx / hy, hy / hx)
        guard (fewAcross && aspect > Self.sliverAspect) || aspect > Self.hardSliverAspect else { return (nx0, ny0) }
        if hx > hy {
            nx = max(nx0, min(Int((size.x / hy).rounded()), Self.thinBlockCellCap / ny0))
        } else {
            ny = max(ny0, min(Int((size.y / hx).rounded()), Self.thinBlockCellCap / nx0))
        }
        return (nx, ny)
    }

    /// Plain-words note when the cell cap stopped a thin block's cells from being near-square, else nil.
    func thinBlockCapNote(refinement: Int) -> String? {
        guard shape == .block else { return nil }
        let (nx, ny) = blockCellCounts(refinement: refinement)
        let base = (x: max(3, Int((size.x / 0.009).rounded())) * refinement, y: max(3, Int((size.y / 0.009).rounded())) * refinement)
        guard (nx, ny) != (base.x, base.y) else { return nil }
        let hx = size.x / Double(nx), hy = size.y / Double(ny)
        let aspect = max(hx / hy, hy / hx)
        guard aspect > Self.sliverAspect else { return nil }
        return String(format: "%@ is thin, and its mesh cells are still about %.0f times longer than they are thick (the mesh is capped at %d cells for a body to keep runs short). Long flat cells make bending come out too stiff. Not a limit: a finer mesh size for this body helps.",
                      name, aspect, Self.thinBlockCellCap)
    }

    func makeBody(refinement: Int, notchDepth: Double = 0) throws -> Body {
        try makeLayeredBody(refinement: refinement, notchDepth: notchDepth).body
    }

    /// The body plus, for a bonded-layer block, each element's layer (0 = this body's own material,
    /// 1 = second layer, 2 = third layer). Crack insertion never renumbers elements, so the list stays valid.
    func makeLayeredBody(refinement: Int, notchDepth: Double = 0) throws -> (body: Body, layers: [Int]?) {
        let mesh: Mesh
        var elementMaterials: [Material]?
        var layers: [Int]?
        switch shape {
        case .outline:
            mesh = try outlineMesh(resolution: AssemblyScene.Resolution(rawValue: refinement) ?? .standard)
        case .block:
            let columns = max(3, Int((size.x / 0.009).rounded()))
            let (nx, ny) = blockCellCounts(refinement: refinement)
            let staggered = fracture?.pattern == .staggered
            if notch != nil || bondedLayer != nil {
                (mesh, elementMaterials, layers) = partitionedBlock(rows: ny, refinement: refinement, staggered: staggered)
            } else {
                mesh = .rectangle(columns: nx, rows: ny, staggerDiagonals: staggered) { u, v in
                    var x = (u - 0.5) * size.x
                    if staggered && u > 0 && u < 1 && v > 0 && v < 1 {
                        let row = Int((v * Double(ny)).rounded())
                        x += (row.isMultiple(of: 2) ? 0.24 : -0.24) * size.x / Double(nx)
                    }
                    // Preserve the mesh used by the archived verification notch.
                    let rise = notchDepth * max(0, 1 - abs(x) * Double(columns) / size.x)
                    return Point(x, (v - 0.5) * size.y + rise * (1 - v))
                }
            }
        case .enclosure:
            mesh = .enclosure(size: size, wall: wall, refinement: refinement)
        case .round:
            mesh = .ellipse(size: size, refinement: refinement)
        }
        let radians = angle * .pi / 180
        let c = cos(radians), s = sin(radians)
        let position = mesh.reference.map { center + Point(c * $0.x - s * $0.y, s * $0.x + c * $0.y) }
        return (Body(mesh: mesh, material: material, position: position, velocity: velocity,
                     elementMaterials: elementMaterials), layers)
    }

    /// One J2 model per element for a bonded-layer block in which at least one layer is plastic,
    /// nil otherwise (then the body uses the single model of `plasticity`, as before).
    func elementPlasticity(layers: [Int]?) -> [J2Model?]? {
        guard let layer = bondedLayer, let layers, layer.hasPlasticity || plasticity.response == .elastoplastic else { return nil }
        let materials = [material] + layer.regions.map(\.material)
        let settings = [plasticity] + layer.layerPlasticity
        let models = zip(materials, settings).map { material, settings -> J2Model? in
            guard let settings, settings.response == .elastoplastic else { return nil }
            return settings.model(for: material)
        }
        return layers.map { models[$0] }
    }

    /// Crack and bond laws for a bonded-layer block with fracture on, nil otherwise.
    func fractureLayers(layers: [Int]?) -> MaterialFracture.Layers? {
        guard let layer = bondedLayer, let layers, let fracture else { return nil }
        return MaterialFracture.Layers(elementLayer: layers, materials: [material] + layer.regions.map(\.material),
                                       cracks: [fracture] + layer.layerFracture, bonds: layer.bonds)
    }

    /// Nodes on the clamped edge, found from the reference mesh in the body's own (unrotated) frame.
    func clampedNodes(_ body: Body, _ support: Support) -> [Int] {
        let tolerance = 1e-9 + 1e-6 * max(size.x, size.y)
        return body.mesh.reference.indices.filter { i in
            let p = body.mesh.reference[i]
            switch support {
            case .fixed: return true
            case .clampLeft: return p.x <= -size.x / 2 + tolerance
            case .clampRight: return p.x >= size.x / 2 - tolerance
            case .clampBottom: return p.y <= -size.y / 2 + tolerance
            case .clampTop: return p.y >= size.y / 2 - tolerance
            }
        }
    }

    /// Nodes on all of the given held edges, each once, in increasing order.
    func clampedNodes(_ body: Body, edges: [Support]) -> [Int] {
        Array(Set(edges.flatMap { clampedNodes(body, $0) })).sorted()
    }

    private func partitionedBlock(rows: Int, refinement: Int, staggered: Bool) -> (Mesh, [Material]?, [Int]?) {
        // Same near-square-cell rule as a plain block: more columns per 9 mm when the strip is thin.
        let stretch = Double(blockCellCounts(refinement: refinement).x) / Double(max(3, Int((size.x / 0.009).rounded())) * refinement)
        var cuts = [0.0, 1.0]
        let center = 0.5 + (notch?.centerFraction ?? 0)
        let halfWidth = (notch?.widthFraction ?? 0) / 2
        if let notch {
            cuts += [center - notch.widthFraction / 2, center, center + notch.widthFraction / 2]
        }
        let regions = bondedLayer?.regions ?? []
        cuts += regions.map(\.fraction)
        cuts.sort()
        var stations = [0.0]
        for (left, right) in zip(cuts, cuts.dropFirst()) {
            let count = max(1, Int(((right - left) * size.x * stretch / 0.009).rounded())) * refinement
            for i in 1..<count {
                stations.append(left + (right - left) * Double(i) / Double(count))
            }
            stations.append(right)
        }
        let columns = stations.count - 1
        let interfaces = regions.compactMap { stations.firstIndex(of: $0.fraction) }
        let mesh = Mesh.rectangle(columns: columns, rows: rows, interfaceColumn: interfaces.first,
                                  additionalInterfaceColumn: interfaces.dropFirst().first,
                                  staggerDiagonals: staggered) { u, v in
            let column = Int((u * Double(columns)).rounded())
            let row = Int((v * Double(rows)).rounded())
            var x = stations[column]
            if staggered && column > 0 && column < columns && row > 0 && row < rows {
                let direction = row.isMultiple(of: 2) ? 1 : -1
                // Keep the sloping notch cells aligned across rows.
                if stations[column + 1] <= center - halfWidth || stations[column - 1] >= center + halfWidth {
                    x += 0.24 * (stations[column + direction] - x)
                }
            }
            let rise = notch.map { size.y * $0.depthFraction * max(0, 1 - 2 * abs(x - center) / $0.widthFraction) } ?? 0
            return Point((x - 0.5) * size.x, (v - 0.5) * size.y + rise * (1 - v))
        }
        guard let first = interfaces.first else { return (mesh, nil, nil) }
        let layers = mesh.elements.indices.map { index in
            let column = (index / 2) % columns
            if column < first { return 0 }
            if let second = interfaces.dropFirst().first, column >= second { return 2 }
            return 1
        }
        let materials = layers.map { $0 == 0 ? material : regions[$0 - 1].material }
        return (mesh, materials, layers)
    }
}

public struct AssemblyConnection: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, CaseIterable, Codable, Sendable {
        case spring = "Spring"
        case cohesive = "Breakable"
    }

    public var id = UUID()
    public var first: UUID
    public var second: UUID
    public var firstAnchor: Point
    public var secondAnchor: Point
    public var kind: Kind = .spring
    public var stiffness = 12_000.0
    public var criticalExtension = 0.006
    public var span = 0.0
    /// Initial stretch in metres (positive pulls the bodies together, negative pushes them apart).
    /// nil or 0 is an unloaded spring whose rest length is the starting distance. Springs only.
    public var preload: Double?
    public static let preloadRange = -0.05...0.05

    public init(first: UUID, second: UUID, firstAnchor: Point = Point(1, 0), secondAnchor: Point = Point(-1, 0)) {
        self.first = first
        self.second = second
        self.firstAnchor = firstAnchor
        self.secondAnchor = secondAnchor
    }

    var isValid: Bool {
        (500...250_000).contains(stiffness) && (0.0005...0.04).contains(criticalExtension)
            && (0...1.9).contains(span) && first != second
            && [firstAnchor.x, firstAnchor.y, secondAnchor.x, secondAnchor.y].allSatisfy { (-1...1).contains($0) }
            && abs(firstAnchor.y) + span / 2 <= 1.000001 && abs(secondAnchor.y) + span / 2 <= 1.000001
            && (preload.map { Self.preloadRange.contains($0) && ($0 == 0 || kind == .spring) } ?? true)
    }
}

public struct AssemblyGroup: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var members: [UUID]

    public init(members: [UUID]) {
        id = UUID()
        self.members = members
    }
}

public struct AssemblyScene: Codable, Equatable, Sendable {
    public enum Resolution: Int, CaseIterable, Codable, Sendable {
        case standard = 1, fine, extraFine
        case x4, x5, x6, x7

        public var label: String {
            switch self {
            case .standard: "Standard (≈9 mm)"
            case .fine: "Fine (≈4.5 mm)"
            case .extraFine: "Extra fine (≈3 mm)"
            default: String(format: "×%d (≈%.2f mm)", rawValue, 9.0 / Double(rawValue))
            }
        }
    }
    public private(set) var assemblyVersion = 1
    public var parts: [AssemblyPart] = []
    public var connections: [AssemblyConnection] = []
    public static let durationRange = 0.0001...2.0
    public var duration = 0.12
    /// Downward gravitational acceleration in m/s² (acts along −y). nil keeps the gravity-free behaviour bit for bit.
    public var gravity: Double?
    public static let gravityRange = 0.0...50.0
    /// Artificial bulk viscosity (shock smoothing, see `BulkViscosity`). nil keeps it off, bit for bit as before.
    public var bulkViscosity: BulkViscosity?
    /// "Heat softening" (heating plan stage H3): bending for good warms the metal, hot metal is weaker, faster loading
    /// is stronger. nil (absent on disk) keeps it off, bit for bit as before; true switches it on. Copper only for now.
    public var heatSoftening: Bool?
    public var heatSofteningOn: Bool { heatSoftening == true }
    /// "Ductile tearing": metals that bend for good build up damage from plastic strain and tear when it reaches 1
    /// (see `DuctileDamage`). Needs heat softening, since the criterion uses the metal's temperature and strain rate.
    /// nil (absent on disk) keeps it off, bit for bit as before.
    public var ductileTearing: Bool?
    public var ductileTearingOn: Bool { ductileTearing == true && heatSofteningOn }
    /// Experimental: reduces stiffness in tearing metal elements before they split (`DuctileDamage.softeningOff = false`).
    /// ON by default since 2026-12-07 (Joseph: experimental features default on once they pass their checks;
    /// research/mesh-regularization/SOFTENING_TRIAL.md, follow-up 2026-12-07): nil (absent on disk) means on, false
    /// turns it off. It only acts where ductile tearing is on, so scenes without tearing are unchanged.
    public var damageSoftening: Bool?
    public var damageSofteningOn: Bool { damageSoftening ?? true }
    /// Experimental, OFF by default (2026-12-07, research/shear-tearing/SHEAR_TEARING.md): torn metal also loses strength
    /// and splits where it is sheared or mildly squeezed (triaxiality between the −1/3 cutoff and 0), not only where it
    /// is pulled. A torn triangle's face may then open under compression when the shear on it beats friction × the
    /// squeeze (a sliding crack). nil (absent on disk) keeps it off, bit for bit as before. Acts only where ductile
    /// tearing is on.
    public var shearTearing: Bool?
    public var shearTearingOn: Bool { shearTearing == true }
    /// Experimental: a crack face opens when the stress averaged over a fixed distance reaches the strength, instead of
    /// the stress at that face alone (`AveragedCracking`, Giry, Dufour and Mazars 2011). nil (absent on disk) keeps the
    /// default rule, bit for bit as before.
    public var averagedCracking: Bool?
    public var averagedCrackingOn: Bool { averagedCracking == true }

    /// Heat softening on by default for experiments built inside the app (Joseph, 2026-12-05). A scene that already
    /// states a setting, and every scene opened from a file, keeps it: only an unset value becomes on.
    public func withHeatDefault() -> Self {
        var copy = self
        if copy.heatSoftening == nil { copy.heatSoftening = true }
        return copy
    }
    public static let standardGravity = 9.80665
    public var monitor: UUID?
    public var relativeTo: UUID?
    public var gauges: [AssemblyGauge]?
    // Optional on disk so scenes from 0.6 retain their original meshes.
    public var meshResolution: Resolution?
    public var resolution: Resolution { meshResolution ?? .standard }
    public var sampleInterval: Double { min(SceneRun.sampleInterval, duration / 80) }
    // Workshop organization does not affect body indices or contact order.
    public var bodyOrder: [UUID]?
    public var groups: [AssemblyGroup]?

    /// An implementation bound, not physics (Joseph's decision 2 replaced the earlier 8-body cap with advice).
    /// Contact checks every pair of bodies, so cost grows with the square of the count; the run-cost
    /// estimate and an advisory note say so well before this bound.
    public static let maximumParts = 64
    /// The earlier cap, kept for the advisory note that mentions it.
    public static let advisoryParts = 8
    public static let maximumConnections = 12

    public init() {}

    public mutating func removePart(_ id: UUID) {
        parts.removeAll { $0.id == id }
        bodyOrder?.removeAll { $0 == id }
        removeFromGroups([id])
        connections.removeAll { $0.first == id || $0.second == id }
        gauges?.removeAll { $0.body == id }
        if monitor == id { monitor = nil }
        if relativeTo == id || relativeTo == (monitor ?? parts.first?.id) { relativeTo = nil }
    }

    public mutating func removeFromGroups(_ ids: Set<UUID>) {
        guard var updated = groups else { return }
        for i in updated.indices { updated[i].members.removeAll { ids.contains($0) } }
        updated.removeAll { $0.members.count < 2 }
        groups = updated.isEmpty ? nil : updated
    }

    public var orderedBodyIDs: [UUID] {
        let order = bodyOrder ?? []
        let listed = Set(order)
        return order + parts.map(\.id).filter { !listed.contains($0) }
    }

    func validate() throws {
        let ids = Set(parts.map(\.id))
        let groups = groups ?? []
        let members = groups.flatMap(\.members)
        let order = bodyOrder ?? []
        for part in parts where part.shape == .outline || part.outline != nil {
            if let issue = part.outlineIssues.first { throw AssemblyError.outline(part.name, issue) }
        }
        guard assemblyVersion == 1, parts.count <= Self.maximumParts, connections.count <= Self.maximumConnections,
              ids.count == parts.count, Set(connections.map(\.id)).count == connections.count,
              Set(order).count == order.count, order.allSatisfy(ids.contains),
              Set(groups.map(\.id)).count == groups.count, groups.allSatisfy({ $0.members.count >= 2 }),
              Set(members).count == members.count, members.allSatisfy(ids.contains),
              Self.durationRange.contains(duration), gravity.map(Self.gravityRange.contains) ?? true,
              bulkViscosity?.isValid ?? true,
              parts.isEmpty || parts.contains(where: { $0.support?.isFixture != true }), monitor.map(ids.contains) ?? true,
              relativeTo.map({ ids.contains($0) && $0 != (monitor ?? parts.first?.id) }) ?? true,
              (gauges?.count ?? 0) <= AssemblyGauge.limit,
              Set(gauges?.map(\.id) ?? []).count == (gauges?.count ?? 0),
              gauges?.allSatisfy({ $0.isValid && ids.contains($0.body) }) ?? true,
              parts.allSatisfy({ $0.isValid(resolution: $0.refinement ?? resolution) }), connections.allSatisfy({ $0.isValid && ids.contains($0.first) && ids.contains($0.second) })
        else {
            let issues = settingIssues()
            throw issues.isEmpty ? AssemblyError.invalidSettings : AssemblyError.settings(issues)
        }
    }

    public func save(to url: URL) throws {
        _ = try AssemblySimulation(self)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    public static func open(_ url: URL) throws -> Self {
        try document(try Data(contentsOf: url, options: .mappedIfSafe))
    }
}

enum AssemblyError: LocalizedError {
    case invalidSettings
    /// Settings outside their ranges, each named with its value and the allowed range.
    case settings([SettingIssue])
    case overlap(String, String)
    case coincidentAnchors(Int)
    case gaugeOutsideMaterial(String)
    case preloadTooLarge(Int)
    case bodyTooSmall(String, minimum: Double, mesh: String)
    case outline(String, String)
    case clampTooFew(String)
    /// The gas flow model (experimental second gas model) cannot start.
    case gasFlow(String, String)

    var errorDescription: String? {
        switch self {
        case .invalidSettings: "Assembly settings are outside the supported ranges."
        case .settings(let issues):
            "These settings are outside what the app accepts:\n" + issues.prefix(8).map { "• " + $0.text }.joined(separator: "\n")
                + (issues.count > 8 ? "\n…and \(issues.count - 8) more." : "")
        case .overlap(let a, let b): "\(a) and \(b) overlap or touch at the start. Leave a small clearance."
        case .coincidentAnchors(let index): "Connection \(index + 1) needs at least 0.5 mm between its start anchors."
        case .gaugeOutsideMaterial(let name): "\(name) must be inside its body's reference material."
        case .bodyTooSmall(let name, let minimum, let mesh): "\(name) is smaller than \(String(format: "%g", minimum)) mm, the smallest body the \(mesh) mesh can resolve. Make it larger or choose a finer mesh."
        case .outline(let name, let reason): "\(name): the outline cannot be meshed, because \(reason)"
        case .gasFlow(let name, let reason): "\(name): the gas flow model cannot start, because \(reason)"
        case .clampTooFew(let name): "\(name): the clamped edge touches fewer than two mesh nodes. An outline is clamped along the side of its bounding box; give it a straight edge there, or use a fixed support."
        case .preloadTooLarge(let index): "Connection \(index + 1): the preload compression is longer than the spring itself. The rest length must stay above 0.5 mm."
        }
    }
}

extension Mesh {
    static func ellipse(size: Point, refinement: Int) -> Mesh {
        let rings = max(3, Int((max(size.x, size.y) / 0.018).rounded())) * refinement
        let sectors = 8
        var points: [Point] = [.zero]
        var triangles: [(Int, Int, Int)] = []
        var boundary: [Edge] = []

        for ring in 1...rings {
            let start = points.count
            let previous = start - sectors * (ring - 1)
            let count = sectors * ring
            let radius = size * (0.5 * Double(ring) / Double(rings))
            for i in 0..<count {
                let theta = 2 * Double.pi * Double(i) / Double(count)
                points.append(radius * Point(cos(theta), sin(theta)))
            }
            for sector in 0..<sectors {
                for i in 0..<ring {
                    let outer = sector * ring + i
                    let a = start + outer
                    let b = start + (outer + 1) % count
                    let inner = ring == 1 ? 0
                        : previous + (sector * (ring - 1) + i) % (sectors * (ring - 1))
                    triangles.append((inner, a, b))
                    if i < ring - 1 {
                        let next = previous + (sector * (ring - 1) + i + 1) % (sectors * (ring - 1))
                        triangles.append((inner, b, next))
                    }
                    if ring == rings { boundary.append(Edge(a, b)) }
                }
            }
        }
        return Mesh(reference: points, triangles: triangles, boundary: boundary)
    }

    static func enclosure(size: Point, wall: Double, refinement: Int) -> Mesh {
        let layers = 2 * refinement
        func coordinates(_ width: Double) -> [Double] {
            let interior = max(3, Int(((width - 2 * wall) / 0.009).rounded())) * refinement
            let edge = width / 2
            let left = (0..<layers).map { -edge + wall * Double($0) / Double(layers) }
            let innerEdge = wall - edge
            let interiorStep = (width - 2 * wall) / Double(interior)
            let center = (0...interior).map { innerEdge + interiorStep * Double($0) }
            let right = (1...layers).map { edge - wall + wall * Double($0) / Double(layers) }
            return left + center + right
        }
        let x = coordinates(size.x), y = coordinates(size.y)
        let nx = x.count - 1, ny = y.count - 1
        func solid(_ i: Int, _ j: Int) -> Bool {
            guard (0..<nx).contains(i), (0..<ny).contains(j) else { return false }
            return i < layers || i >= nx - layers || j < layers || j >= ny - layers
        }
        var points: [Point] = []
        var indices: [Int: Int] = [:]
        var triangles: [(Int, Int, Int)] = []
        var edges: [Edge] = []
        func node(_ i: Int, _ j: Int) -> Int {
            let key = i + j * x.count
            if let existing = indices[key] { return existing }
            let index = points.count
            points.append(Point(x[i], y[j]))
            indices[key] = index
            return index
        }
        for j in 0..<ny {
            for i in 0..<nx where solid(i, j) {
                let a = node(i, j), b = node(i + 1, j), c = node(i + 1, j + 1), d = node(i, j + 1)
                if (i + j).isMultiple(of: 2) {
                    triangles.append(contentsOf: [(a, b, c), (a, c, d)])
                } else {
                    triangles.append(contentsOf: [(a, b, d), (b, c, d)])
                }
                if !solid(i, j - 1) { edges.append(Edge(a, b)) }
                if !solid(i + 1, j) { edges.append(Edge(b, c)) }
                if !solid(i, j + 1) { edges.append(Edge(c, d)) }
                if !solid(i - 1, j) { edges.append(Edge(d, a)) }
            }
        }
        return Mesh(reference: points, triangles: triangles, boundary: edges)
    }
}

extension AssemblyPart {
    /// Starting crack settings for a material: the profile's sourced estimate for a reference metal
    /// (nil when it has none), otherwise the illustrative default.
    public static func defaultLayerFracture(for material: Material) -> MaterialFractureSettings? {
        guard let provenance = material.provenance else { return customStartingFracture(young: material.young) }
        return MaterialProfile.libraryProfile(for: provenance).map(startingFracture)
    }

    /// A starting bond: half the strength and half the toughness of the weaker neighbouring layer,
    /// in pascals. Illustrative, not a measured adhesive or interface value.
    static func defaultBond(between a: (Material, MaterialFractureSettings?), _ b: (Material, MaterialFractureSettings?)) -> MaterialFractureSettings? {
        let sides = [a, b].compactMap { material, settings in
            settings.map { (strength: $0.resolvedStrength(young: material.young), energy: $0.energy) }
        }
        guard !sides.isEmpty else { return nil }
        var bond = MaterialFractureSettings()
        bond.strength = max(MaterialFractureSettings.absoluteStrengthRange.lowerBound, 0.5 * sides.map(\.strength).min()!)
        bond.energy = max(MaterialFractureSettings.absoluteEnergyRange.lowerBound, 0.5 * sides.map(\.energy).min()!)
        return bond
    }

    /// The starting bond offered for bond `index` (0: first–second layer, 1: second–third).
    public func suggestedBond(_ index: Int) -> MaterialFractureSettings? {
        guard let layer = bondedLayer else { return nil }
        let sides: [(Material, MaterialFractureSettings?)] = [(material, fracture), (layer.material, layer.fracture)]
            + (layer.third.map { [($0.material, $0.fracture)] } ?? [])
        guard sides.indices.contains(index + 1) else { return nil }
        return Self.defaultBond(between: sides[index], sides[index + 1])
            ?? MaterialFractureSettings()
    }

    /// Keeps layer crack and bond settings consistent with the body: none while fracture is off,
    /// defaults for any layer or bond that has none when `fillMissing`, and a sourced estimate in
    /// place of a fraction-of-E strength on a reference metal layer.
    public mutating func alignLayerFracture(fillMissing: Bool = false) {
        guard var layer = bondedLayer else { return }
        guard fracture != nil else {
            layer.fracture = nil
            layer.bond = nil
            layer.third?.fracture = nil
            layer.third?.bond = nil
            bondedLayer = layer
            return
        }
        func align(_ settings: MaterialFractureSettings?, _ material: Material) -> MaterialFractureSettings? {
            guard let settings else { return fillMissing ? Self.defaultLayerFracture(for: material) : nil }
            if material.provenance != nil && !settings.usesAbsoluteStrength { return Self.defaultLayerFracture(for: material) }
            return settings
        }
        layer.fracture = align(layer.fracture, layer.material)
        if fillMissing && layer.bond == nil {
            layer.bond = Self.defaultBond(between: (material, fracture), (layer.material, layer.fracture))
        }
        if var third = layer.third {
            third.fracture = align(third.fracture, third.material)
            if fillMissing && third.bond == nil {
                third.bond = Self.defaultBond(between: (layer.material, layer.fracture), (third.material, third.fracture))
            }
            layer.third = third
        }
        bondedLayer = layer
    }
}
