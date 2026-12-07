import Testing
import simd
@testable import ImpactPhysics

/// Stage 6: the gas flow model on PR 136's fixtures. The grid model takes its walls from the current mesh, so the
/// same split-node cases must come out right without an outlet rule.
struct GasFlowWallTests {
    // Same fixture as PocketBoundaryTests: CCW outer square (side 4), clockwise hole (side 2); with `panelSplit` the
    // two top triangles get their own coincident copies of their corners (a torn-free, not yet moved panel).
    private let corners = [Point(-1, -1), Point(1, -1), Point(1, 1), Point(-1, 1),
                           Point(-2, -2), Point(2, -2), Point(2, 2), Point(-2, 2)]
    private func fixture(panelSplit: Bool) -> Mesh {
        var points = corners
        var triangles: [(Int, Int, Int)] = []
        var top: [Int] = []
        for i in 0..<4 {
            let j = (i + 1) % 4
            var cell = [i + 4, j + 4, j, i]
            if panelSplit && i == 2 {
                cell = cell.map { node in points.append(corners[node]); return points.count - 1 }
                top = cell
            }
            triangles += [(cell[0], cell[1], cell[2]), (cell[0], cell[2], cell[3])]
        }
        var boundary = (0..<4).flatMap { i in [Edge(i + 4, (i + 1) % 4 + 4), Edge((i + 1) % 4, i)] }
        if panelSplit {
            // Outer top edge and hole top edge now run through the panel's own nodes, plus the two split seams.
            boundary = boundary.map { e in
                if e.a == 6 && e.b == 7 { return Edge(top[0], top[1]) }
                if e.a == 3 && e.b == 2 { return Edge(top[2], top[3]) }
                return e
            }
            boundary += [Edge(6, 2), Edge(top[3], top[0]), Edge(3, 7), Edge(top[1], top[2])]
        }
        return Mesh(reference: points, triangles: triangles, boundary: boundary)
    }

    /// Sealed air at `pressure` in the unsplit square, then one solid step onto `mesh` (the split mesh, daughters
    /// at their parents' places), and the wall forces for the next gas step.
    private func forces(after mesh: Mesh, pressure: Double) throws -> [Point] {
        var settings = GasPocket()
        settings.pressure = pressure
        var grid = GasFlow()
        grid.cellSize = 0.1
        settings.flow = grid
        let start = fixture(panelSplit: false)
        let x0 = start.reference
        var gas = try GasFlowState(part: 0, settings: settings, mesh: start, hole: Array(corners.prefix(4)), position: x0,
                                   velocity: Array(repeating: .zero, count: x0.count), seams: [], meshVersion: 0)
        // New node k came from node sources[k]; the panel's own copies of 6, 7, 3 and 2 are 8 to 11.
        let sources = mesh.reference.indices.map { $0 < 8 ? $0 : [6, 7, 3, 2][$0 - 8] }
        var force = Array(repeating: Point.zero, count: mesh.reference.count)
        let same = mesh.reference.count == x0.count
        #expect(gas.advance(position: mesh.reference, mesh: mesh, meshVersion: same ? 0 : 1, seams: [],
                            sources: same ? nil : sources, time: 0, dt: 1e-7, force: &force))
        return force
    }

    @Test func testStillGasPushesEachWallSideOnItsOwnNodes() throws {
        for split in [false, true] {
            let mesh = fixture(panelSplit: split)
            let force = try forces(after: mesh, pressure: 3e5)
            // Uniform pressure on a closed square: no net force, outward push on every hole corner.
            let net = force.reduce(.zero, +)
            #expect(simd_length(net) < 1e-9 * 2e5 * 8)
            #expect(force[1].x > 0 && force[1].y < 0)
            if split {
                // Corner 2 keeps only the right wall's push (+x); its coincident daughter 11 on the panel only the top's (+y).
                #expect(force[2].x > 0 && abs(force[2].y) < 1e-9 * force[2].x)
                #expect(force[11].y > 0 && abs(force[11].x) < 1e-9 * force[11].y)
            } else {
                #expect(force[2].x > 0 && force[2].y > 0)
            }
        }
    }

    @Test func testRingClosesUntilASplitCornerMoves() throws {
        // Sides are bound to their triangles on the unsplit mesh, then read on the split one (PR 136's ownership).
        let walls = try PocketBoundary(loop: [0, 3, 2, 1], mesh: fixture(panelSplit: false), orientation: -1)
        let mesh = fixture(panelSplit: true)
        var x = mesh.reference
        #expect(PocketBoundary.ringCloses(walls.currentSides(mesh), position: x))
        x[11].y += 0.01
        #expect(!PocketBoundary.ringCloses(walls.currentSides(mesh), position: x))
    }

    @Test func testCrackThroatFollowsTheWidestRoute() {
        // Faces 0 - 1 - 3 and 0 - 2 - 3: gas from face 0 to face 3 goes the wide way (narrowest gap 2 mm, not 0.5 mm).
        let o = GasFlowState.Orifice(widths: [3e-3, 0.5e-3, 2e-3, 4e-3], neighbours: [[1, 2], [0, 3], [0, 3], [1, 2]], mouths: [])
        #expect(o.throat(0, 3) == 2e-3)
        #expect(o.throat(1, 1) == 0.5e-3)
        // A face that is not connected passes nothing.
        let apart = GasFlowState.Orifice(widths: [1e-3, 1e-3], neighbours: [[], []], mouths: [])
        #expect(apart.throat(0, 1) == 0)
    }

    @Test func testWatchedFacesCountTheGasThatCrosses() {
        // A 20 x 4 grid, high pressure on the left half: the mass summed over the faces between columns 9 and 10 must
        // equal what the right half gained (the grid's outer edge stays closed, so nothing else moves it).
        var g = GasFlowGrid(nx: 20, ny: 4, h: 1e-3, origin: .zero, gamma: 1.4)
        for k in 0..<80 where k % 20 < 10 { g.rho[k] = 5; g.en[k] = 5 / 0.4 }
        for j in 0..<4 { g.ax[(20 + 1) * j] = 0; g.ax[20 + (20 + 1) * j] = 0 }
        for i in 0..<20 { g.ay[i] = 0; g.ay[i + 20 * 4] = 0 }
        g.buildGroups()
        g.watchX = (0..<4).map { (10 + 21 * $0, 0, 1.0) }
        g.watchedFlow = [0]
        func right(_ g: GasFlowGrid) -> Double { (0..<80).filter { $0 % 20 >= 10 }.reduce(0.0) { $0 + g.rho[$1] } * 1e-6 }
        let before = right(g)
        for _ in 0..<20 { g.fluxStep(0.2 * g.maxStableDt()); g.finish() }
        #expect(g.watchedFlow[0] > 0)
        #expect(abs(g.watchedFlow[0] - (right(g) - before)) < 1e-12 * before)
    }

    @Test func testSealedCrumbIsMarked() {
        // One cell 10% open with every face shut: a crumb sealed off from the rest, which the wall must not squeeze.
        var g = GasFlowGrid(nx: 4, ny: 4, h: 1e-3, origin: .zero, gamma: 1.4)
        let k = 5
        g.kappa[k] = 0.1
        let i = k % 4, j = k / 4
        g.ax[i + 5 * j] = 0; g.ax[i + 1 + 5 * j] = 0; g.ay[i + 4 * j] = 0; g.ay[i + 4 * (j + 1)] = 0
        g.buildGroups()
        #expect(g.sliver[k])
        #expect(g.sliver.filter { $0 }.count == 1)
    }
}
