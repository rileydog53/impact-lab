import simd

/// The flowing gas (`GasPocket.flow`) at one recorded frame, block-averaged onto a coarse grid so a replay keeps it
/// cheaply. Display only: nothing here feeds back into the physics, and a run records the same solver states with or
/// without it. Values are the solver's own gas state (pressure, density, temperature, velocity) averaged over blocks
/// of grid cells; the averaging is a storage choice, not extra resolution. Cells with too little gas in them (inside
/// solid, or covered by a body) hold NaN and are not drawn.
public struct GasFieldSnapshot: Sendable {
    /// Body that owns the pocket.
    public let part: Int
    /// Lower-left corner of coarse cell (0, 0) and the coarse cell width (m).
    public let origin: Point
    public let cell: Double
    public let nx, ny: Int
    /// Fine grid cells averaged into one coarse cell along each axis.
    public let block: Int
    /// Pressure (Pa), density (kg/m³), temperature (K) and velocity (m/s), row by row from the lower-left cell.
    public let pressure, density, temperature, velocityX, velocityY: [Float]
    /// Outside air the colours are measured against.
    public let ambientPressure: Double
    public let ambientTemperature: Double

    /// Most coarse cells kept per frame (about 80 kB a frame at five fields).
    public static let maxStoredCells = 4_000

    public var bytes: Int { 5 * nx * ny * MemoryLayout<Float>.stride }

    public let ambientDensity: Double
    /// Largest value in this frame's picture (NaN cells ignored): pressure (Pa), density, temperature (K), speed (m/s).
    public let peakPressure, peakDensity, peakTemperature, peakSpeed: Double

    init(part: Int, grid g: GasFlowGrid, gasConstant R: Double, ambientPressure: Double, ambientTemperature: Double, ambientDensity: Double) {
        var f = 1
        while ((g.nx + f - 1) / f) * ((g.ny + f - 1) / f) > Self.maxStoredCells { f += 1 }
        block = f
        nx = (g.nx + f - 1) / f
        ny = (g.ny + f - 1) / f
        cell = g.h * Double(f)
        origin = g.origin
        self.part = part
        self.ambientPressure = ambientPressure
        self.ambientTemperature = ambientTemperature
        self.ambientDensity = ambientDensity
        var p = [Float](repeating: .nan, count: nx * ny), d = p, t = p, u = p, v = p
        for J in 0..<ny { for I in 0..<nx {
            var vol = 0.0, mass = 0.0, pv = 0.0, mx = 0.0, my = 0.0, tm = 0.0, cells = 0
            for j in (J * f)..<min(g.ny, (J + 1) * f) { for i in (I * f)..<min(g.nx, (I + 1) * f) {
                let k = i + g.nx * j
                cells += 1
                let w = g.kappa[k]
                guard w > 0.5, g.rho[k] > GasFlowGrid.rhoFloor else { continue }
                let pr = max(g.pressure(k), GasFlowGrid.pFloor)
                vol += w; mass += w * g.rho[k]; pv += w * pr
                mx += w * g.mx[k]; my += w * g.my[k]
                tm += w * pr / R   // mass x T, since T = p / (rho R)
            } }
            guard vol >= 0.25 * Double(cells), mass > 0 else { continue }
            let k = I + nx * J
            let rho = mass / vol, pm = pv / vol
            p[k] = Float(pm); d[k] = Float(rho)
            t[k] = Float(tm / mass)
            u[k] = Float(mx / mass); v[k] = Float(my / mass)
        } }
        pressure = p; density = d; temperature = t; velocityX = u; velocityY = v
        var pp: Float = 0, pd: Float = 0, pt: Float = 0, ps: Float = 0
        for k in p.indices where !p[k].isNaN {
            pp = max(pp, p[k]); pd = max(pd, d[k]); pt = max(pt, t[k])
            ps = max(ps, (u[k] * u[k] + v[k] * v[k]).squareRoot())
        }
        peakPressure = Double(pp); peakDensity = Double(pd); peakTemperature = Double(pt); peakSpeed = Double(ps)
    }
}
