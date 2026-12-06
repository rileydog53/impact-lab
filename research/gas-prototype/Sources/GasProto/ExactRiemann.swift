import Foundation

// Exact Riemann solver for the 1D Euler equations, ideal gas.
// Follows Toro, "Riemann Solvers and Numerical Methods for Fluid Dynamics", ch. 4
// (pressure function, Newton iteration for p*, then sampling). Written from the textbook
// equations; no code was copied. Vacuum generation is detected and reported, not handled.

struct PrimState { var rho: Double; var u: Double; var p: Double }

struct ExactRiemann {
    let left: PrimState
    let right: PrimState
    let gamma: Double
    private(set) var pStar = 0.0
    private(set) var uStar = 0.0
    private(set) var iterations = 0

    init(left: PrimState, right: PrimState, gamma: Double = 1.4) {
        self.left = left; self.right = right; self.gamma = gamma
        let cL = (gamma * left.p / left.rho).squareRoot()
        let cR = (gamma * right.p / right.rho).squareRoot()
        precondition(2 / (gamma - 1) * (cL + cR) > right.u - left.u,
                     "initial data generate vacuum; exact solver does not handle it")
        // Initial guess: primitive-variable (PVRS) estimate, floored.
        let ppv = 0.5 * (left.p + right.p) - 0.125 * (right.u - left.u) * (left.rho + right.rho) * (cL + cR)
        var p = max(1e-8, ppv)
        var it = 0
        while it < 100 {
            let (fL, dL) = Self.f(p, left, gamma)
            let (fR, dR) = Self.f(p, right, gamma)
            let pNew = max(1e-12, p - (fL + fR + right.u - left.u) / (dL + dR))
            it += 1
            let change = 2 * abs(pNew - p) / (pNew + p)
            p = pNew
            if change < 1e-14 { break }
        }
        pStar = p
        uStar = 0.5 * (left.u + right.u) + 0.5 * (Self.f(p, right, gamma).0 - Self.f(p, left, gamma).0)
        iterations = it
    }

    /// Toro's pressure function f_K(p) and its derivative.
    static func f(_ p: Double, _ s: PrimState, _ g: Double) -> (Double, Double) {
        let c = (g * s.p / s.rho).squareRoot()
        if p > s.p {   // shock
            let a = 2 / ((g + 1) * s.rho), b = (g - 1) / (g + 1) * s.p
            let q = (a / (p + b)).squareRoot()
            return ((p - s.p) * q, q * (1 - 0.5 * (p - s.p) / (b + p)))
        } else {       // rarefaction
            let pr = p / s.p
            let val = 2 * c / (g - 1) * (pow(pr, (g - 1) / (2 * g)) - 1)
            let d = 1 / (s.rho * c) * pow(pr, -(g + 1) / (2 * g))
            return (val, d)
        }
    }

    /// Exact solution at similarity coordinate xi = (x - x0) / t.
    func sample(_ xi: Double) -> PrimState {
        let g = gamma
        if xi <= uStar {
            let s = left
            let c = (g * s.p / s.rho).squareRoot()
            if pStar > s.p {
                let sh = s.u - c * ((g + 1) / (2 * g) * pStar / s.p + (g - 1) / (2 * g)).squareRoot()
                if xi <= sh { return s }
                let r = pStar / s.p, q = (g - 1) / (g + 1)
                return PrimState(rho: s.rho * (r + q) / (q * r + 1), u: uStar, p: pStar)
            } else {
                let head = s.u - c
                if xi <= head { return s }
                let cS = c * pow(pStar / s.p, (g - 1) / (2 * g))
                let tail = uStar - cS
                if xi >= tail { return PrimState(rho: s.rho * pow(pStar / s.p, 1 / g), u: uStar, p: pStar) }
                let k = 2 / (g + 1) + (g - 1) / ((g + 1) * c) * (s.u - xi)
                return PrimState(rho: s.rho * pow(k, 2 / (g - 1)),
                                 u: 2 / (g + 1) * (c + (g - 1) / 2 * s.u + xi),
                                 p: s.p * pow(k, 2 * g / (g - 1)))
            }
        } else {
            let s = right
            let c = (g * s.p / s.rho).squareRoot()
            if pStar > s.p {
                let sh = s.u + c * ((g + 1) / (2 * g) * pStar / s.p + (g - 1) / (2 * g)).squareRoot()
                if xi >= sh { return s }
                let r = pStar / s.p, q = (g - 1) / (g + 1)
                return PrimState(rho: s.rho * (r + q) / (q * r + 1), u: uStar, p: pStar)
            } else {
                let head = s.u + c
                if xi >= head { return s }
                let cS = c * pow(pStar / s.p, (g - 1) / (2 * g))
                let tail = uStar + cS
                if xi <= tail { return PrimState(rho: s.rho * pow(pStar / s.p, 1 / g), u: uStar, p: pStar) }
                let k = 2 / (g + 1) - (g - 1) / ((g + 1) * c) * (s.u - xi)
                return PrimState(rho: s.rho * pow(k, 2 / (g - 1)),
                                 u: 2 / (g + 1) * (-c + (g - 1) / 2 * s.u + xi),
                                 p: s.p * pow(k, 2 * g / (g - 1)))
            }
        }
    }
}

/// Reflected-shock state from the Rankine-Hugoniot jump conditions alone (independent of the
/// Riemann solver): gas in state `s` (moving toward a wall on the right, s.u > 0) is brought to rest
/// by a shock moving left with lab speed W < 0. Solved by bisection on W.
func reflectedShock(_ s: PrimState, gamma g: Double) -> (speed: Double, pressure: Double, density: Double) {
    let c = (g * s.p / s.rho).squareRoot()
    // Downstream lab velocity for trial shock speed W: W + w2, with w1 = u - W (relative inflow).
    func downstreamU(_ w: Double) -> Double {
        let w1 = s.u - w
        let m2 = (w1 / c) * (w1 / c)
        let w2 = w1 * ((g - 1) * m2 + 2) / ((g + 1) * m2)
        return w + w2
    }
    // Need relative Mach > 1: w1 > c  ->  W < u - c. Bracket.
    var hi = s.u - c * (1 + 1e-12)   // weak-shock limit: downstream u -> u (> 0)
    var lo = s.u - 50 * c            // very strong shock: downstream u < 0
    precondition(downstreamU(hi) > 0 && downstreamU(lo) < 0, "bracket failed")
    for _ in 0..<200 {
        let mid = 0.5 * (lo + hi)
        if downstreamU(mid) > 0 { hi = mid } else { lo = mid }
    }
    let w = 0.5 * (lo + hi)
    let m1sq = ((s.u - w) / c) * ((s.u - w) / c)
    let p5 = s.p * (1 + 2 * g / (g + 1) * (m1sq - 1))
    let r5 = s.rho * (g + 1) * m1sq / ((g - 1) * m1sq + 2)
    return (w, p5, r5)
}
