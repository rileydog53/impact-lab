import Foundation
import ImpactPhysics
import simd

private func makeGridMesh(
    width: Double,
    height: Double,
    nx: Int,
    ny: Int,
    flipDiagonal: Bool
) -> [[SIMD2<Double>]] {
    let dx = width / Double(nx)
    let dy = height / Double(ny)
    var triangles: [[SIMD2<Double>]] = []
    triangles.reserveCapacity(2 * nx * ny)

    for iy in 0..<ny {
        for ix in 0..<nx {
            let x0 = Double(ix) * dx
            let x1 = Double(ix + 1) * dx
            let y0 = Double(iy) * dy
            let y1 = Double(iy + 1) * dy
            let p00 = SIMD2<Double>(x0, y0)
            let p10 = SIMD2<Double>(x1, y0)
            let p11 = SIMD2<Double>(x1, y1)
            let p01 = SIMD2<Double>(x0, y1)
            if flipDiagonal {
                triangles.append([p00, p10, p01])
                triangles.append([p10, p11, p01])
            } else {
                triangles.append([p00, p10, p11])
                triangles.append([p00, p11, p01])
            }
        }
    }
    return triangles
}

private func totalRemainingArea(_ front: BurnFront, at time: Double) -> Double {
    var total = 0.0
    for i in 0..<front.triangleCount {
        total += front.originalArea(triangle: i) * front.remainingFraction(triangle: i, at: time)
    }
    return total
}

func burnFrontCheck() throws {
    // (1) Uniform strip, flat sweep at two mesh orientations: summed removed area equals swept area to 1e-12.
    do {
        let width = 2.0
        let height = 0.5
        let stripArea = width * height
        let speed = 1.5
        let sampleTimes = [-0.1, 0.0, 0.25, 0.5, 1.0, 1.3333333333333333, 1.6]

        var maxErrA = 0.0
        var maxErrB = 0.0
        let meshA = makeGridMesh(width: width, height: height, nx: 20, ny: 5, flipDiagonal: false)
        let meshB = makeGridMesh(width: width, height: height, nx: 20, ny: 5, flipDiagonal: true)
        let frontA = BurnFront(triangles: meshA, mode: .sweep(origin: .zero, direction: SIMD2(1, 0), speed: speed))
        let frontB = BurnFront(triangles: meshB, mode: .sweep(origin: .zero, direction: SIMD2(1, 0), speed: speed))

        for t in sampleTimes {
            let sweptWidth = min(width, max(0.0, speed * t))
            let expectedRemoved = sweptWidth * height
            let removedA = stripArea - totalRemainingArea(frontA, at: t)
            let removedB = stripArea - totalRemainingArea(frontB, at: t)
            maxErrA = max(maxErrA, abs(removedA - expectedRemoved))
            maxErrB = max(maxErrB, abs(removedB - expectedRemoved))
        }
        print(String(format: "BurnFront (1) strip sweep: max removed-area error A=%.2e, B=%.2e", maxErrA, maxErrB))
        require(maxErrA < 1e-12 && maxErrB < 1e-12, "Strip sweep removed area error exceeded 1e-12")
    }

    // (2) Front passing exactly through a vertex gives no jump and no invalid polygon.
    do {
        // Diamond/square with interior vertex at (0.5, 0.5)
        let p0 = SIMD2<Double>(0.0, 0.0)
        let p1 = SIMD2<Double>(1.0, 0.0)
        let p2 = SIMD2<Double>(1.0, 1.0)
        let p3 = SIMD2<Double>(0.0, 1.0)
        let center = SIMD2<Double>(0.5, 0.5)
        let triangles = [
            [p0, p1, center],
            [p1, p2, center],
            [p2, p3, center],
            [p3, p0, center],
        ]
        let front = BurnFront(triangles: triangles, mode: .sweep(origin: .zero, direction: SIMD2(1, 0), speed: 1.0))
        let eps = 1e-9
        let fBefore = (0..<4).map { front.remainingFraction(triangle: $0, at: 0.5 - eps) }
        let fExact = (0..<4).map { front.remainingFraction(triangle: $0, at: 0.5) }
        let fAfter = (0..<4).map { front.remainingFraction(triangle: $0, at: 0.5 + eps) }

        var maxJump = 0.0
        for i in 0..<4 {
            require(fExact[i].isFinite && fExact[i] >= 0.0 && fExact[i] <= 1.0, "Invalid fraction at exact vertex")
            require(fBefore[i] >= fExact[i] && fExact[i] >= fAfter[i], "Non-monotonic across exact vertex")
            maxJump = max(maxJump, abs(fBefore[i] - fExact[i]), abs(fExact[i] - fAfter[i]))
        }
        let exactTotal = totalRemainingArea(front, at: 0.5)
        let areaErr = abs(exactTotal - 0.5)
        print(String(format: "BurnFront (2) exact vertex: totalArea(0.5)=%.12f (err=%.2e), maxJump(±1e-9)=%.2e",
                     exactTotal, areaErr, maxJump))
        require(areaErr < 1e-12, "Exact vertex total area mismatch")
        require(maxJump < 1e-7, "Unexpected jump when front passes through vertex")
    }

    // (3) Regression from one edge of a square (plus delayed expose(edge:at:)): exact area match.
    do {
        let width = 1.2
        let speed = 0.3
        let mesh = makeGridMesh(width: width, height: width, nx: 8, ny: 8, flipDiagonal: false)
        var front = BurnFront(
            triangles: mesh,
            exposedEdges: [(SIMD2(0, 0), SIMD2(0, width))],
            mode: .regression(speed: speed)
        )

        let timesBefore = [0.0, 0.5, 1.0, 2.0, 4.0, 5.0]
        var maxErrSingle = 0.0
        for t in timesBefore {
            let expectedRemaining = width * max(0.0, width - speed * t)
            let actualRemaining = totalRemainingArea(front, at: t)
            maxErrSingle = max(maxErrSingle, abs(actualRemaining - expectedRemaining))
        }

        // Expose opposite edge at t = 1.0
        let exposeTime = 1.0
        front.expose(edge: (SIMD2(width, 0), SIMD2(width, width)), at: exposeTime)
        let timesAfter = [0.5, 1.0, 1.5, 2.0, 2.5, 3.0]
        var maxErrDouble = 0.0
        for t in timesAfter {
            let leftBurn = speed * max(0.0, t)
            let rightBurn = speed * max(0.0, t - exposeTime)
            let expectedRemaining = width * max(0.0, width - leftBurn - rightBurn)
            let actualRemaining = totalRemainingArea(front, at: t)
            maxErrDouble = max(maxErrDouble, abs(actualRemaining - expectedRemaining))
        }

        print(String(format: "BurnFront (3) square regression: maxErrSingle=%.2e, maxErrDelayedSecond=%.2e",
                     maxErrSingle, maxErrDouble))
        require(maxErrSingle < 1e-12 && maxErrDouble < 1e-12, "Square regression area mismatch")
    }

    // (4) Monotonic non-increasing for 200 time samples.
    do {
        let width = 1.0
        let mesh = makeGridMesh(width: width, height: width, nx: 6, ny: 6, flipDiagonal: true)
        var front = BurnFront(
            triangles: mesh,
            exposedEdges: [(SIMD2(0, 0), SIMD2(0, width)), (SIMD2(0, 0), SIMD2(width, 0))],
            mode: .regression(speed: 0.4)
        )
        front.expose(edge: (SIMD2(width, 0), SIMD2(width, width)), at: 0.5)

        let sampleCount = 200
        let tStart = -0.1
        let tEnd = 2.5
        var prev = (0..<front.triangleCount).map { front.remainingFraction(triangle: $0, at: tStart) }
        for tri in 0..<front.triangleCount {
            require(prev[tri] == 1.0, "Triangle should be unburned before front arrives")
        }

        var maxIncrease = -Double.infinity
        for s in 1..<sampleCount {
            let t = tStart + (tEnd - tStart) * Double(s) / Double(sampleCount - 1)
            for tri in 0..<front.triangleCount {
                let curr = front.remainingFraction(triangle: tri, at: t)
                require(curr >= 0.0 && curr <= 1.0, "Remaining fraction out of [0, 1]")
                let delta = curr - prev[tri]
                maxIncrease = max(maxIncrease, delta)
                require(curr <= prev[tri], "Remaining fraction increased at t=\(t), tri=\(tri), delta=\(delta)")
                prev[tri] = curr
            }
        }
        for tri in 0..<front.triangleCount {
            require(prev[tri] == 0.0, "Triangle should be completely burned after front has passed")
        }
        print(String(format: "BurnFront (4) monotonicity: %d samples x %d triangles, maxDelta=%.2e",
                     sampleCount, front.triangleCount, maxIncrease))
    }
}
