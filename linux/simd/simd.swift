// Linux stand-in for the small part of Apple's `simd` module that Impact Lab's headless targets use.
// Package.swift adds it as a module named `simd` on Linux only; macOS builds use Apple's simd and never see this file.
// It lets the physics checks run on Linux CI runners. Whether a check's numbers match macOS digit for digit is
// measured, not assumed: see research/linux-ci/LINUX_CI.md.

@_exported import Glibc

public typealias simd_double2 = SIMD2<Double>
public typealias simd_double3 = SIMD3<Double>

@inlinable @inline(__always) public func simd_dot(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double { a.x * b.x + a.y * b.y }
@inlinable @inline(__always) public func simd_dot(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }
@inlinable @inline(__always) public func simd_length_squared(_ a: SIMD2<Double>) -> Double { simd_dot(a, a) }
@inlinable @inline(__always) public func simd_length_squared(_ a: SIMD3<Double>) -> Double { simd_dot(a, a) }
@inlinable @inline(__always) public func simd_length(_ a: SIMD2<Double>) -> Double { simd_dot(a, a).squareRoot() }
@inlinable @inline(__always) public func simd_length(_ a: SIMD3<Double>) -> Double { simd_dot(a, a).squareRoot() }
@inlinable @inline(__always) public func simd_distance(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double { simd_length(a - b) }
@inlinable @inline(__always) public func simd_distance(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { simd_length(a - b) }
@inlinable @inline(__always) public func simd_distance_squared(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double { simd_length_squared(a - b) }
@inlinable @inline(__always) public func simd_normalize(_ a: SIMD2<Double>) -> SIMD2<Double> { a / simd_length(a) }
@inlinable @inline(__always) public func simd_normalize(_ a: SIMD3<Double>) -> SIMD3<Double> { a / simd_length(a) }
@inlinable @inline(__always) public func simd_min<V: SIMD>(_ a: V, _ b: V) -> V where V.Scalar: Comparable { pointwiseMin(a, b) }
@inlinable @inline(__always) public func simd_max<V: SIMD>(_ a: V, _ b: V) -> V where V.Scalar: Comparable { pointwiseMax(a, b) }
@inlinable @inline(__always) public func min<V: SIMD>(_ a: V, _ b: V) -> V where V.Scalar: Comparable { pointwiseMin(a, b) }
@inlinable @inline(__always) public func max<V: SIMD>(_ a: V, _ b: V) -> V where V.Scalar: Comparable { pointwiseMax(a, b) }
@inlinable @inline(__always) public func simd_min(_ a: Double, _ b: Double) -> Double { Swift.min(a, b) }
@inlinable @inline(__always) public func simd_max(_ a: Double, _ b: Double) -> Double { Swift.max(a, b) }
@inlinable @inline(__always) public func simd_cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
    SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}

/// Column-major 2x2 matrix.
public struct simd_double2x2: Equatable, Sendable {
    public var columns: (SIMD2<Double>, SIMD2<Double>)
    @inlinable public init(_ scalar: Double) { columns = (SIMD2(scalar, 0), SIMD2(0, scalar)) }
    @inlinable public init(columns: (SIMD2<Double>, SIMD2<Double>)) { self.columns = columns }
    @inlinable public init(_ c0: SIMD2<Double>, _ c1: SIMD2<Double>) { columns = (c0, c1) }
    @inlinable public init(rows: [SIMD2<Double>]) { columns = (SIMD2(rows[0].x, rows[1].x), SIMD2(rows[0].y, rows[1].y)) }
    @inlinable public subscript(_ c: Int) -> SIMD2<Double> {
        get { c == 0 ? columns.0 : columns.1 }
        set { if c == 0 { columns.0 = newValue } else { columns.1 = newValue } }
    }
    @inlinable public subscript(_ c: Int, _ r: Int) -> Double { get { self[c][r] } set { self[c][r] = newValue } }
    @inlinable public var transpose: simd_double2x2 {
        simd_double2x2(columns: (SIMD2(columns.0.x, columns.1.x), SIMD2(columns.0.y, columns.1.y)))
    }
    @inlinable public var determinant: Double { columns.0.x * columns.1.y - columns.1.x * columns.0.y }
    @inlinable public var inverse: simd_double2x2 {
        let d = determinant
        return simd_double2x2(columns: (SIMD2(columns.1.y, -columns.0.y) / d, SIMD2(-columns.1.x, columns.0.x) / d))
    }
    public static func == (l: Self, r: Self) -> Bool { l.columns.0 == r.columns.0 && l.columns.1 == r.columns.1 }
    @inlinable public static func + (l: Self, r: Self) -> Self { Self(columns: (l.columns.0 + r.columns.0, l.columns.1 + r.columns.1)) }
    @inlinable public static func - (l: Self, r: Self) -> Self { Self(columns: (l.columns.0 - r.columns.0, l.columns.1 - r.columns.1)) }
    @inlinable public static func += (l: inout Self, r: Self) { l = l + r }
    @inlinable public static func * (s: Double, m: Self) -> Self { Self(columns: (s * m.columns.0, s * m.columns.1)) }
    @inlinable public static func * (m: Self, s: Double) -> Self { s * m }
    @inlinable public static func * (m: Self, v: SIMD2<Double>) -> SIMD2<Double> { m.columns.0 * v.x + m.columns.1 * v.y }
    @inlinable public static func * (l: Self, r: Self) -> Self { Self(columns: (l * r.columns.0, l * r.columns.1)) }
}
public let matrix_identity_double2x2 = simd_double2x2(1)
@inlinable public func simd_determinant(_ m: simd_double2x2) -> Double { m.determinant }
@inlinable public func simd_transpose(_ m: simd_double2x2) -> simd_double2x2 { m.transpose }
@inlinable public func simd_inverse(_ m: simd_double2x2) -> simd_double2x2 { m.inverse }

/// Column-major 3x3 matrix (only what MaterialFracture needs).
public struct simd_double3x3: Sendable {
    public var columns: (SIMD3<Double>, SIMD3<Double>, SIMD3<Double>)
    @inlinable public init(_ scalar: Double) { columns = (SIMD3(scalar, 0, 0), SIMD3(0, scalar, 0), SIMD3(0, 0, scalar)) }
    @inlinable public init(columns: (SIMD3<Double>, SIMD3<Double>, SIMD3<Double>)) { self.columns = columns }
    @inlinable public init(rows: [SIMD3<Double>]) {
        columns = (SIMD3(rows[0].x, rows[1].x, rows[2].x), SIMD3(rows[0].y, rows[1].y, rows[2].y),
                   SIMD3(rows[0].z, rows[1].z, rows[2].z))
    }
    @inlinable public var transpose: simd_double3x3 { simd_double3x3(rows: [columns.0, columns.1, columns.2]) }
    @inlinable public var determinant: Double { simd_dot(columns.0, simd_cross(columns.1, columns.2)) }
    @inlinable public var inverse: simd_double3x3 {
        let (a, b, c) = columns
        let r0 = simd_cross(b, c), r1 = simd_cross(c, a), r2 = simd_cross(a, b)
        let det = simd_dot(a, r0)
        return simd_double3x3(rows: [r0 / det, r1 / det, r2 / det])
    }
    @inlinable public static func + (l: Self, r: Self) -> Self {
        Self(columns: (l.columns.0 + r.columns.0, l.columns.1 + r.columns.1, l.columns.2 + r.columns.2))
    }
    @inlinable public static func += (l: inout Self, r: Self) { l = l + r }
    @inlinable public static func * (m: Self, v: SIMD3<Double>) -> SIMD3<Double> {
        m.columns.0 * v.x + m.columns.1 * v.y + m.columns.2 * v.z
    }
}
