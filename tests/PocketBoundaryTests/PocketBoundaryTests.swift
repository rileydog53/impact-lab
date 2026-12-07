import Darwin
import Testing
import simd
@testable import ImpactPhysics

struct PocketBoundaryTests {
    // CCW outer square, clockwise hole; the top two triangles form a removable flat panel.
    private let corners = [Point(-1,-1), Point(1,-1), Point(1,1), Point(-1,1),
                           Point(-2,-2), Point(2,-2), Point(2,2), Point(-2,2)]
    private func fixture(panelSplit: Bool = false, renumber: Bool = false) -> Mesh {
        var points = corners
        var triangles: [(Int, Int, Int)] = []
        for i in 0..<4 {
            let j = (i + 1) % 4
            var cell = [i+4, j+4, j, i]
            if panelSplit && i == 2 {
                cell = cell.map { node in points.append(corners[node]); return points.count - 1 }
            }
            triangles += [(cell[0], cell[1], cell[2]), (cell[0], cell[2], cell[3])]
        }
        if renumber {
            points.append(corners[0])
            triangles = triangles.map { ($0 == 0 ? 8 : $0, $1 == 0 ? 8 : $1, $2 == 0 ? 8 : $2) }
        }
        let boundary = (0..<4).flatMap { i in [Edge(i+4, (i+1)%4+4), Edge((i+1)%4, i)] }
        return Mesh(reference: points, triangles: triangles, boundary: boundary)
    }
    private func pocket() throws -> GasPocketState {
        let mesh = fixture()
        var settings = GasPocket()
        settings.ventModel = .opening
        settings.pressure = 2 * settings.outsidePressure
        return try GasPocketState(part: 0, settings: settings, mesh: mesh,
                                  reference: Array(corners.prefix(4)), position: corners)
    }
    // Default timed vent: one opened face straight from the pocket wall to the outside breaches at once, in either
    // corner order (element 0 is nodes 4, 5, 1, so corners 1 and 2 are outside node 5 and wall node 1).
    @Test func testTimedVentSingleThroughFaceBreaches() throws {
        var settings = GasPocket()
        settings.pressure = 2 * settings.outsidePressure
        for face in [Edge(1, 2), Edge(2, 1)] {
            var gas = try GasPocketState(part: 0, settings: settings, mesh: fixture(),
                                         reference: Array(corners.prefix(4)), position: corners)
            #expect(gas.checkBreach(failedFaces: [face], time: 1e-6))
            #expect(gas.breachTime == 1e-6)
        }
    }
    @Test func testRigidMotionAndDryDaughter() throws {
        var gas = try pocket()
        let mesh = fixture(renumber: true)
        var x = mesh.reference.map { Point(7 + cos(0.7)*$0.x - sin(0.7)*$0.y, -3 + sin(0.7)*$0.x + cos(0.7)*$0.y) }
        x[0] = Point(90, -70) // dry copy keeps the old ID
        try gas.boundary?.resolve(mesh: mesh, pieces: nil, count: 1, previous: x, position: x, breached: false, permitsPort: true)
        var force = Array(repeating: Point.zero, count: x.count)
        let accepted = gas.advance(position: x, time: 0, dt: 1e-6, force: &force)
        #expect(accepted)
        #expect(abs(gas.volume - 4) <= 64 * Double.ulpOfOne)
        #expect(abs(gas.pressure / gas.settings.pressure - 1) <= 64 * Double.ulpOfOne)
        #expect(force[0] == .zero)
        #expect(simd_length(force[8]) > 0)
        #expect(simd_length(force.reduce(.zero, +)) / gas.pressure < 64 * Double.ulpOfOne)
        let torque = zip(x, force).reduce(0) { $0 + cross2D($1.0, $1.1) }
        #expect(abs(torque) / gas.pressure < 256 * Double.ulpOfOne)
    }

    @Test func testCoincidentSplitAppliesEachSideToItsOwnDaughter() throws {
        var gas = try pocket()
        let mesh = fixture(panelSplit: true)
        let x = mesh.reference
        let labels = Array(repeating: 0, count: mesh.elements.count)
        try gas.boundary?.resolve(mesh: mesh, pieces: labels, count: 1, previous: x, position: x,
                                  breached: false, permitsPort: true)
        var force = Array(repeating: Point.zero, count: x.count)
        let accepted = gas.advance(position: x, time: 0, dt: 1e-6, force: &force)
        #expect(accepted)
        #expect(gas.volume == 4)
        // Original corner 2 receives the right wall. Its coincident daughter 11 receives the top wall.
        #expect(force[2].x > 0 && force[2].y == 0)
        #expect(force[11].x == 0 && force[11].y > 0)
        var opened = x
        opened[11].y += 0.01
        #expect(throws: PocketBoundary.Invalid.self) {
            try gas.boundary?.resolve(mesh: mesh, pieces: labels, count: 1, previous: x, position: opened,
                                      breached: false, permitsPort: true)
        }
    }

    @Test func testMovingWallWorkOnEachLeg() throws {
        func residual(steps: Int) throws -> Double {
            var gas = try pocket()
            let mesh = fixture()
            var previous = corners
            var f = Array(repeating: Point.zero, count: corners.count)
            gas.applyForces(position: previous, to: &f)
            var worst = 0.0
            for leg in 0..<2 {
                var work = 0.0
                let initial = gas.storedEnergy
                for k in 1...steps {
                    let u = Double(k) / Double(steps)
                    let scale = leg == 0 ? 1 - u/2 : (1 + u)/2
                    let x = corners.map { Point($0.x * scale, $0.y) }
                    try gas.boundary?.resolve(mesh: mesh, pieces: nil, count: 1, previous: previous, position: x,
                                              breached: false, permitsPort: true)
                    var next = Array(repeating: Point.zero, count: x.count)
                    let accepted = gas.advance(position: x, time: 0, dt: 1e-6, force: &next)
                    #expect(accepted)
                    for i in x.indices { work += simd_dot((f[i]+next[i])/2, x[i]-previous[i]) }
                    #expect(abs(gas.pressure / gas.settings.pressure - pow(scale, -gas.settings.gamma)) <= 1e-12)
                    #expect(gas.amount == gas.startAmount)
                    worst = max(worst, abs(gas.storedEnergy - initial + work) / initial)
                    f = next
                    previous = x
                }
            }
            return worst
        }
        let coarse = try residual(steps: 16), fine = try residual(steps: 32)
        #expect(fine < coarse / 3)
        #expect(coarse < 0.02)
        print("Moving wall: worst leg work residual at 16 and 32 steps: \(coarse), \(fine)")
    }

    @Test func testClearedStationaryPortAndExcludedPanel() throws {
        var gas = try pocket()
        let mesh = fixture(panelSplit: true)
        let labels = [0,0,0,0,4,4,0,0]
        var x = mesh.reference
        let accepted = gas.checkBreach(failedFaces: [Edge(13,14)], time: 0)
        try #require(accepted)
        #expect(throws: PocketBoundary.Invalid.self) { try gas.boundary?.resolve(mesh: mesh, pieces: labels, count: 2, previous: mesh.reference,
                                                      position: mesh.reference, breached: true, permitsPort: true) }
        let initial = gas.storedEnergy, n0 = gas.amount, u0 = gas.internalEnergy
        var transported = 0.0, worst = 0.0
        for k in 0..<200 {
            let previous = x
            let angle = Double(k) / 100
            for i in 8..<x.count {
                let r = mesh.reference[i]
                x[i] = Point(6 + cos(angle)*r.x - sin(angle)*r.y, 6 + sin(angle)*r.x + cos(angle)*r.y)
            }
            try gas.boundary?.resolve(mesh: mesh, pieces: labels, count: 2, previous: previous,
                                      position: x, breached: gas.breachTime != nil, permitsPort: true)
            var f = Array(repeating: Point.zero, count: x.count)
            let n = gas.amount, t = gas.temperature
            let accepted = gas.advance(position: x, time: Double(k)*1e-5, dt: 1e-5, force: &f)
            #expect(accepted)
            let cp = gas.settings.gamma * gas.cv
            transported += cp * (t + gas.temperature)/2 * (n - gas.amount)
            worst = max(worst, abs(gas.storedEnergy - initial + transported)/initial)
            #expect(gas.volume == 4)
            #expect(gas.ventWidth == 2)
            #expect(gas.amount <= n)
            #expect(abs(gas.internalEnergy / u0 - pow(gas.amount / n0, gas.settings.gamma)) <= 1e-12)
            #expect(f[8...].allSatisfy { $0 == .zero })
            #expect(f[2].y == 0) // vertical sides have no vertical traction; no pressure on the open section
            #expect(f[3].y == 0)
        }
        var shifted = x
        shifted[2].y += 0.01
        #expect(throws: PocketBoundary.Invalid.self) { try gas.boundary?.resolve(mesh: mesh, pieces: labels, count: 2, previous: x,
                                                      position: shifted, breached: true, permitsPort: true) }
        #expect(gas.amount < n0)
        #expect(gas.vented > 0)
        #expect(worst < 0.02)
        #expect(abs(gas.storedEnergy + gas.vented - initial) <= 1e-12 * initial)
        print("Prescribed torn tank: independently integrated enthalpy residual \(worst); amount ratio \(gas.amount/n0)")
    }

    @Test func testFoldAndUnownedLoopAreRejected() throws {
        var gas = try pocket()
        let mesh = fixture()
        var x = corners
        x[0] = Point(0,0); x[3] = Point(4,-2); x[2] = Point(0,-2); x[1] = Point(1,0)
        #expect(gas.sign * GasPocketState.signedArea(gas.loop, x) > 0.25 * gas.startVolume)
        #expect(throws: PocketBoundary.Invalid.self) { try gas.boundary?.resolve(mesh: mesh, pieces: nil, count: 1, previous: corners,
                                                      position: x, breached: false, permitsPort: true) }
        #expect(throws: PocketBoundary.Invalid.self) { try gas.boundary?.resolve(mesh: mesh, pieces: [0,0,0,0,1,1,1,1], count: 2,
                                                      previous: corners, position: corners, breached: true, permitsPort: true) }
    }
}
