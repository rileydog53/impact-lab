import XCTest
import simd
@testable import ImpactPhysics

final class PocketBoundaryTests: XCTestCase {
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
    func testRigidMotionAndDryDaughter() throws {
        var gas = try pocket()
        let mesh = fixture(renumber: true)
        var x = mesh.reference.map { Point(7 + cos(0.7)*$0.x - sin(0.7)*$0.y, -3 + sin(0.7)*$0.x + cos(0.7)*$0.y) }
        x[0] = Point(90, -70) // dry copy keeps the old ID
        try gas.boundary?.resolve(mesh: mesh, pieces: nil, count: 1, previous: x, position: x, breached: false, permitsPort: true)
        var force = Array(repeating: Point.zero, count: x.count)
        XCTAssertTrue(gas.advance(position: x, time: 0, dt: 1e-6, force: &force))
        XCTAssertEqual(gas.volume, 4, accuracy: 64 * Double.ulpOfOne)
        XCTAssertEqual(gas.pressure / gas.settings.pressure, 1, accuracy: 64 * Double.ulpOfOne)
        XCTAssertEqual(force[0], .zero)
        XCTAssertGreaterThan(simd_length(force[8]), 0)
        XCTAssertLessThan(simd_length(force.reduce(.zero,+)) / gas.pressure, 64 * Double.ulpOfOne)
        let torque = zip(x, force).reduce(0) { $0 + cross2D($1.0, $1.1) }
        XCTAssertLessThan(abs(torque) / gas.pressure, 256 * Double.ulpOfOne)
    }

    func testMovingWallWorkOnEachLeg() throws {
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
                    XCTAssertTrue(gas.advance(position: x, time: 0, dt: 1e-6, force: &next))
                    for i in x.indices { work += simd_dot((f[i]+next[i])/2, x[i]-previous[i]) }
                    XCTAssertEqual(gas.pressure/gas.settings.pressure, pow(scale, -gas.settings.gamma), accuracy: 1e-12)
                    XCTAssertEqual(gas.amount, gas.startAmount)
                    worst = max(worst, abs(gas.storedEnergy - initial + work) / initial)
                    f = next
                    previous = x
                }
            }
            return worst
        }
        let coarse = try residual(steps: 16), fine = try residual(steps: 32)
        XCTAssertLessThan(fine, coarse / 3)
        XCTAssertLessThan(coarse, 0.02)
        print("Moving wall: worst leg work residual at 16 and 32 steps: \(coarse), \(fine)")
    }

    func testClearedStationaryPortAndExcludedPanel() throws {
        var gas = try pocket()
        let mesh = fixture(panelSplit: true)
        let labels = [0,0,0,0,4,4,0,0]
        let x = mesh.reference.enumerated().map { $0.offset >= 8 ? $0.element + Point(5,0) : $0.element }
        XCTAssertTrue(gas.checkBreach(failedFaces: [Edge(13,14)], time: 0))
        XCTAssertThrowsError(try gas.boundary?.resolve(mesh: mesh, pieces: labels, count: 2, previous: mesh.reference,
                                                      position: mesh.reference, breached: true, permitsPort: true))
        let initial = gas.storedEnergy, n0 = gas.amount, u0 = gas.internalEnergy
        var transported = 0.0, worst = 0.0
        for k in 0..<200 {
            try gas.boundary?.resolve(mesh: mesh, pieces: labels, count: 2, previous: k == 0 ? mesh.reference : x,
                                      position: x, breached: true, permitsPort: true)
            var f = Array(repeating: Point.zero, count: x.count)
            let n = gas.amount, t = gas.temperature
            XCTAssertTrue(gas.advance(position: x, time: Double(k)*1e-5, dt: 1e-5, force: &f))
            let cp = gas.settings.gamma * gas.cv
            transported += cp * (t + gas.temperature)/2 * (n - gas.amount)
            worst = max(worst, abs(gas.storedEnergy - initial + transported)/initial)
            XCTAssertEqual(gas.volume, 4)
            XCTAssertEqual(gas.ventWidth, 2)
            XCTAssertLessThanOrEqual(gas.amount, n)
            XCTAssertEqual(gas.internalEnergy/u0, pow(gas.amount/n0, gas.settings.gamma), accuracy: 1e-12)
            XCTAssertTrue(f[8...].allSatisfy { $0 == .zero })
            XCTAssertEqual(f[2].y, 0) // vertical sides have no vertical traction; no pressure on the open section
            XCTAssertEqual(f[3].y, 0)
        }
        var shifted = x
        shifted[2].y += 0.01
        XCTAssertThrowsError(try gas.boundary?.resolve(mesh: mesh, pieces: labels, count: 2, previous: x,
                                                      position: shifted, breached: true, permitsPort: true)) { error in
            XCTAssertTrue(String(describing: error).contains("endpoints moved"))
        }
        XCTAssertLessThan(gas.amount, n0)
        XCTAssertGreaterThan(gas.vented, 0)
        XCTAssertLessThan(worst, 0.02)
        XCTAssertEqual(gas.storedEnergy + gas.vented, initial, accuracy: 1e-12 * initial)
        print("Prescribed torn tank: independently integrated enthalpy residual \(worst); amount ratio \(gas.amount/n0)")
    }

    func testFoldAndUnownedLoopAreRejected() throws {
        var gas = try pocket()
        let mesh = fixture()
        var x = corners
        x[0] = Point(0,0); x[3] = Point(4,-2); x[2] = Point(0,-2); x[1] = Point(1,0)
        XCTAssertGreaterThan(gas.sign * GasPocketState.signedArea(gas.loop, x), 0.25 * gas.startVolume)
        XCTAssertThrowsError(try gas.boundary?.resolve(mesh: mesh, pieces: nil, count: 1, previous: corners,
                                                      position: x, breached: false, permitsPort: true)) { error in
            XCTAssertTrue(String(describing: error).contains("intersect"))
        }
        XCTAssertThrowsError(try gas.boundary?.resolve(mesh: mesh, pieces: [0,0,0,0,1,1,1,1], count: 2,
                                                      previous: corners, position: corners, breached: true, permitsPort: true))
    }
}
