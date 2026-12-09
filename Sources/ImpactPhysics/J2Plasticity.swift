import Foundation
import simd

// Plane strain preserves the xy/zz block structure of these 3D tensors.
private struct Symmetric3: Sendable {
    var xx, yy, zz, xy: Double
    static let identity = Self(xx: 1, yy: 1, zz: 1, xy: 0)

    func applied(to p: Point) -> Point {
        Point(xx * p.x + xy * p.y, xy * p.x + yy * p.y)
    }

    func pushed(x: Point, y: Point) -> Self {
        let firstRow = Point(x.x, y.x)
        let secondRow = Point(x.y, y.y)
        let a = applied(to: firstRow)
        let b = applied(to: secondRow)
        return Self(xx: simd_dot(firstRow, a), yy: simd_dot(secondRow, b),
                    zz: zz, xy: simd_dot(firstRow, b))
    }
}

/// Speed audit benchmark switches (research/perf-profile/J2_SPEEDUP.md). All off in every normal run, so then nothing changes.
package enum J2Variant {
    /// a: one log of the product; b: log1p for the radius; c: exp(a+h), exp(a-h) for the return; d: sqrt for hypot;
    /// e: skip the hardening-table walk whose answer the heat path overwrites (exactly the same results).
    /// Set from the environment for a whole process: IMPACT_J2=abcd (any letters) switches those on, e.g. to run the
    /// existing checks against a variant.
    private static let letters = ProcessInfo.processInfo.environment["IMPACT_J2"] ?? ""
    nonisolated(unsafe) package static var a = letters.contains("a"), b = letters.contains("b"), c = letters.contains("c")
    nonisolated(unsafe) package static var d = letters.contains("d"), e = letters.contains("e")
    nonisolated(unsafe) package static var recordEvery = 0
    nonisolated(unsafe) package static var calls = 0
    nonisolated(unsafe) package static var samples: [Sample] = []
    nonisolated(unsafe) package static let lock = NSLock()
    package struct Sample {
        package let model: J2Model
        package let x, y: Point
        package let history: J2History
        package let thermal: ThermalPoint?
        package let dt, size: Double
    }
}

package struct J2History: Sendable {
    package var metric: SIMD4<Double> { SIMD4(inversePlasticMetric.xx, inversePlasticMetric.yy, inversePlasticMetric.zz, inversePlasticMetric.xy) }
    fileprivate var inversePlasticMetric = Symmetric3.identity
    package fileprivate(set) var equivalentStrain = 0.0
    package init() {}
}

package struct J2Response {
    package let history: J2History
    package let piolaX, piolaY: Point
    package let cauchyZZ, equivalentStress: Double
    package let elasticEnergy: Double
    package var hardeningEnergy, dissipation: Double
    /// New thermal state when heat softening is on for this model, else nil.
    package var thermal: ThermalPoint? = nil
}

package struct J2Model: Sendable {
    let shear, bulk: Double
    package var shearModulus: Double { shear }
    let yieldStress: Double?
    let hardening: Double
    private var table: HardeningTable?
    /// Heat softening and rate hardening (heating plan stage H3), or nil: then nothing below changes, to the bit.
    package let softening: HeatSoftening?
    /// True for a valid table (first row at zero strain, stresses never falling). Then a trial stress at or
    /// below the first row can never yield and an element that never yielded stores no hardening energy, so
    /// both are answered without walking the table. Same results to the bit, only fewer operations.
    private let tableShortcuts: Bool

    package init(material: Material, yieldStress: Double? = nil, hardening: Double = 0) {
        shear = material.shear
        bulk = material.lambda + 2 * shear / 3
        self.yieldStress = yieldStress
        self.hardening = hardening
        table = nil
        tableShortcuts = false
        softening = nil
    }

    package init(material: Material, table: HardeningTable) {
        shear = material.shear
        bulk = material.lambda + 2 * shear / 3
        yieldStress = table.points[0].stress
        hardening = 0
        self.table = table
        tableShortcuts = table.isValid
        softening = nil
    }

    private init(copying other: J2Model, softening: HeatSoftening?) {
        shear = other.shear; bulk = other.bulk; yieldStress = other.yieldStress; hardening = other.hardening
        table = other.table; tableShortcuts = other.tableShortcuts; self.softening = softening
    }

    /// The same model with its hardening table and tearing note in fresh storage, so threads that each use their own
    /// copy never update one shared reference count (faster-runs step 3 prototype). Same numbers, to the bit.
    package func threadPrivateCopy() -> J2Model {
        var law = softening
        if let ductile = law?.ductile {
            law!.ductile = DuctileDamage(d1: ductile.d1, d2: ductile.d2, d3: ductile.d3, d4: ductile.d4, d5: ductile.d5,
                                         source: String(decoding: Array(ductile.source.utf8), as: UTF8.self),
                                         isBorrowed: ductile.isBorrowed, tearEnergy: ductile.tearEnergy,
                                         tearEnergySource: String(decoding: Array(ductile.tearEnergySource.utf8), as: UTF8.self))
        }
        var copy = J2Model(copying: self, softening: law)
        copy.table = table.map { HardeningTable(points: $0.points.map { $0 }) }
        return copy
    }

    /// The same model with heat softening switched on. Only a model with a hardening table can use it;
    /// any other model comes back unchanged.
    package func softened(_ law: HeatSoftening?) -> J2Model {
        guard let law, table != nil else { return self }
        return J2Model(copying: self, softening: law)
    }

    /// Plastic work per reference volume (J/m³) at accumulated equivalent plastic strain `alpha`, using the
    /// solver's own energy convention: initial yield × alpha (modelled dissipation) plus the stored hardening
    /// energy. Read-only display helper; the time step never calls it.
    package func plasticWork(at alpha: Double) -> Double {
        (yieldStress ?? 0) * alpha + (table?.storedEnergy(at: alpha) ?? 0.5 * hardening * alpha * alpha)
    }

    /// Flow stress (Pa) at accumulated equivalent plastic strain `alpha`, at room temperature and the reference rate.
    package func flowStress(at alpha: Double) -> Double {
        table?.flowStress(at: alpha) ?? ((yieldStress ?? 0) + hardening * alpha)
    }

    /// Modelled dissipation per reference volume (J/m³): initial yield × alpha, exactly the `dissipation` the
    /// time step books. Read-only display helper.
    package func dissipation(at alpha: Double) -> Double { (yieldStress ?? 0) * alpha }

    /// True when both models give the same response (used to share one model per bonded region).
    package func sameParameters(as other: J2Model) -> Bool {
        shear == other.shear && bulk == other.bulk && yieldStress == other.yieldStress && hardening == other.hardening
            && table == other.table
            && softening == other.softening
    }

    private func plasticIncrement(trial: Double, strain: Double) -> Double {
        if let table {
            if tableShortcuts && trial <= table.points[0].stress { return 0 }
            return table.plasticIncrement(trial: trial, oldStrain: strain, threeShear: 3 * shear)
        }
        guard let yieldStress, trial > yieldStress + hardening * strain else { return 0 }
        return (trial - yieldStress - hardening * strain) / (3 * shear + hardening)
    }

    package func update(x: Point, y: Point, from old: J2History) -> J2Response? {
        update(x: x, y: y, from: old, thermal: nil, dt: 0)
    }

    /// `thermal` is the element's temperature state and `dt` the step length; both are used only when this
    /// model has heat softening. The flow stress is the table stress times a factor taken from the temperature
    /// and plastic strain rate at the START of the step (staggered), so the return map stays a scalar radial return.
    /// `size` is the element's length (m), used only by damage softening for its crack band; 0 means no softening.
    package func update(x: Point, y: Point, from old: J2History, thermal: ThermalPoint?, dt: Double, size: Double = 0) -> J2Response? {
        let jacobian = cross2D(x, y)
        guard jacobian > 0 && jacobian.isFinite else { return nil }
        if J2Variant.recordEvery > 0 {
            J2Variant.lock.lock()
            J2Variant.calls += 1
            if J2Variant.calls % J2Variant.recordEvery == 0 && J2Variant.samples.count < 400_000 {
                J2Variant.samples.append(.init(model: self, x: x, y: y, history: old, thermal: thermal, dt: dt, size: size))
            }
            J2Variant.lock.unlock()
        }
        let trial = old.inversePlasticMetric.pushed(x: x, y: y)
        let center = (trial.xx + trial.yy) / 2
        let difference = (trial.xx - trial.yy) / 2
        let radius = J2Variant.d ? (difference * difference + trial.xy * trial.xy).squareRoot() : hypot(difference, trial.xy)
        guard center - radius > 0, trial.zz > 0 else { return nil }

        // Principal elastic Hencky strains are half the logarithms of b_e.
        let logCenter = J2Variant.a ? 0.25 * log((center + radius) * (center - radius))
                                    : 0.25 * (log(center + radius) + log(center - radius))
        let logRadius = J2Variant.b ? 0.25 * log1p(2 * radius / (center - radius)) : 0.5 * atanh(radius / center)
        let logZZ = 0.5 * log(trial.zz)
        let mean = (2 * logCenter + logZZ) / 3
        let centeredXY = logCenter - mean
        let centeredZZ = logZZ - mean
        let normSquared = 2 * (centeredXY * centeredXY + logRadius * logRadius) + centeredZZ * centeredZZ
        let trialStress = 2 * shear * sqrt(1.5 * normSquared)
        let logJ = log(jacobian)
        let pressure = bulk * logJ
        let inverseX = Point(y.y, -x.y) / jacobian
        let inverseY = Point(-y.x, x.x) / jacobian

        var history = old
        var scale = 1.0
        // The Hencky law returns Kirchhoff stress. Cauchy stress is tau/J;
        // these tabulated flow stresses are interpreted as Kirchhoff values.
        var factor = 1.0
        var increment: Double
        if let softening, let thermal, let table {
            factor = softening.factor(temperature: thermal.temperature, rate: thermal.rate)
            // table stress x factor = trial - 3G d_alpha  is the plain table equation with trial/factor and 3G/factor.
            let scaled = trialStress / factor
            if tableShortcuts && scaled <= table.points[0].stress { increment = 0 } else {
                increment = table.plasticIncrement(trial: scaled, oldStrain: old.equivalentStrain, threeShear: 3 * shear / factor)
            }
        } else {
            increment = plasticIncrement(trial: trialStress, strain: old.equivalentStrain)
        }
        if increment > 0 {
            history.equivalentStrain += increment
            scale = max(0, 1 - 3 * shear * increment / trialStress)

            // Exponentiate the returned elastic strains and pull b_e back
            // to the reference configuration to retain an objective history.
            let halfSpan = 2 * scale * logRadius
            var midpoint: Double, spread: Double, returnedZZ: Double
            if J2Variant.c {
                // 2 centeredXY + centeredZZ = 0 and det b_e = J^2, so zz = J^2 / (the two in-plane eigenvalues' product).
                let a = 2 * (logJ / 3 + scale * centeredXY)
                let sinhPart: Double
                if abs(halfSpan) < 1e-4 {
                    let h2 = halfSpan * halfSpan, s = exp(a)
                    midpoint = s * (1 + h2 * (0.5 + h2 / 24))
                    sinhPart = s * halfSpan * (1 + h2 * (1.0 / 6 + h2 / 120))
                    returnedZZ = jacobian * jacobian / (s * s)
                } else {
                    let high = exp(a + halfSpan), low = exp(a - halfSpan)
                    midpoint = 0.5 * (high + low)
                    sinhPart = 0.5 * (high - low)
                    returnedZZ = jacobian * jacobian / (high * low)
                }
                spread = radius > 0 ? sinhPart / radius : 0
            } else {
                let stretch = exp(2 * (logJ / 3 + scale * centeredXY))
                midpoint = stretch * cosh(halfSpan)
                spread = radius > 0 ? stretch * sinh(halfSpan) / radius : 0
                returnedZZ = exp(2 * (logJ / 3 + scale * centeredZZ))
            }
            let returned = Symmetric3(xx: midpoint + spread * difference, yy: midpoint - spread * difference,
                                      zz: returnedZZ, xy: spread * trial.xy)
            history.inversePlasticMetric = returned.pushed(x: inverseX, y: inverseY)
        }

        // Damage softening (see `DuctileDamage.maximumSoftening`): the stiffness loss w is set from the band opening at
        // the START of the step (staggered, like temperature). It scales the deviatoric stress and a tensile pressure;
        // a compressive pressure is kept whole. With w = 0 every product below is exact, so results are unchanged.
        var loss = 0.0
        if let ductile = softening?.ductile, let thermal, thermal.tearStretch > 0, !DuctileDamage.softeningOff {
            let full = 2 * ductile.resolvedTearEnergy / max(thermal.onsetStress, 1)
            loss = max(thermal.softening, min(DuctileDamage.maximumSoftening, thermal.tearStretch / full))
        }
        // Squeezed shut, a torn band carries shear again (crack closure): the loss on the shear part is w × s, with s
        // going smoothly from 1 (volume growing) to 0 (volume squeezed by `closureStrain`). Without this, torn triangles
        // under the striker were crushed flat and the run stopped. The pressure picks up −w s' × (shear energy) so the
        // stress stays the slope of the energy and the ledger closes.
        let shearEnergy = shear * scale * scale * normSquared
        var closure = 1.0, closureSlope = 0.0
        if logJ < 0 && softening?.ductile != nil {
            let t = max(0, 1 + logJ / DuctileDamage.closureStrain)
            closure = t * t * (3 - 2 * t)
            closureSlope = 6 * t * (1 - t) / DuctileDamage.closureStrain
        }
        let kept = 1 - loss * closure
        let nominalPressure = loss > 0 ? (logJ > 0 ? (1 - loss) * pressure : pressure - loss * closureSlope * shearEnergy) : pressure
        // Flow includes the zz deviator even though the total Fzz is one.
        let amplitude = loss > 0 ? 2 * shear * scale * kept : 2 * shear * scale
        let meanXYStress = nominalPressure + amplitude * centeredXY
        let direction = radius > 0 ? amplitude * logRadius / radius : 0
        let tau = Symmetric3(xx: meanXYStress + direction * difference, yy: meanXYStress - direction * difference,
                             zz: nominalPressure + amplitude * centeredZZ, xy: direction * trial.xy)
        var elastic = 0.5 * bulk * logJ * logJ + shear * scale * scale * normSquared
        // Elastic energy the element would hold with no loss in the parts that soften (shear, and volume in tension).
        let intact = closure * shearEnergy + (logJ > 0 ? 0.5 * bulk * logJ * logJ : 0)
        if loss > 0 { elastic -= loss * intact }
        let nominalStress = loss > 0 ? kept * scale * trialStress : scale * trialStress
        let alpha = history.equivalentStrain
        let columnX = tau.applied(to: Point(inverseX.x, inverseY.x))
        let columnY = tau.applied(to: Point(inverseX.y, inverseY.y))
        var newThermal: ThermalPoint?
        if let softening, var point = thermal, let table {
            point.rate = dt > 0 ? increment / dt : 0
            point.factor = factor
            if DuctileDamage.nonlocalRadius > 0 {
                // Read by nonlocal damage (check-only "gate=stress"): the element's own stress state this step.
                let equivalent = scale * trialStress
                point.triaxiality = equivalent > 0 ? pressure / equivalent : 0
            }
            if increment > 0 {
                // Plastic work of this step: mean of the stress at the start and at the end of the step times the
                // strain increment. This is the number that closes the energy ledger (work of the internal forces
                // less the change in elastic energy). The Taylor-Quinney heat share of it heats the metal; the rest
                // stays as stored cold-work energy. (Before 2026-12-06 the whole hardening part was kept as stored,
                // which left only about 40% of copper's work as heat.)
                let work = 0.5 * (point.stress + nominalStress) * increment
                let heat = softening.heatShare * work
                let stored = work - heat
                point.storedWork += stored
                point.heatWork += heat
                point.temperature += heat / (softening.density * softening.specificHeat)
                if let ductile = softening.ductile {
                    // Triaxiality from the returned (Kirchhoff) stress: mean stress over equivalent stress.
                    let equivalent = scale * trialStress
                    let triaxiality = equivalent > 0 ? pressure / equivalent : 0
                    let before = point.damage
                    point.damage += ductile.increment(increment, triaxiality: triaxiality, rate: point.rate,
                                                      referenceRate: softening.referenceRate,
                                                      homologous: softening.homologous(point.temperature))
                    // With nonlocal damage the averaged damage is written after every element has been updated, so
                    // onset is read from the start of the step (the local sum here is replaced by the average).
                    let onset = DuctileDamage.nonlocalRadius > 0 ? before >= 1 : point.damage >= 1
                    if onset && size > 0 && !DuctileDamage.softeningOff && triaxiality > DuctileDamage.bandTriaxiality {
                        // Past onset: the share of this increment after D crossed 1 opens the crack band.
                        let share = before >= 1 ? 1 : (point.damage - 1) / (point.damage - before)
                        if before < 1 { point.onsetStress = equivalent }
                        point.tearStretch += size * share * increment
                        // Work of tearing counts only while the band is still softening; once it has lost all the
                        // strength it can before its faces open, further flow is ordinary plastic work.
                        if point.softening < DuctileDamage.maximumSoftening { point.tearWork += share * work }
                    }
                }
            }
            if point.damage >= 1 && size > 0 && !DuctileDamage.softeningOff, softening.ductile != nil {
                // Elastic energy released by this step's rise in w (booked against the energy the element held with
                // no loss at the end of the last step), so the ledger closes. It turns into heat with the rest.
                let released = (loss - point.softening) * point.intactEnergy
                if released > 0 {
                    point.heatWork += released
                    point.tearWork += released
                    point.temperature += released / (softening.density * softening.specificHeat)
                }
                point.softening = loss
                point.intactEnergy = intact
            }
            point.stress = nominalStress
            newThermal = point
        }
        guard (elastic + alpha + tau.zz + columnX.x + columnX.y + columnY.x + columnY.y).isFinite
        else { return nil }
        var response = J2Response(history: history, piolaX: columnX, piolaY: columnY, cauchyZZ: tau.zz / jacobian,
                          equivalentStress: nominalStress, elasticEnergy: elastic,
                          hardeningEnergy: (J2Variant.e && newThermal != nil) ? 0
                              : table.map { tableShortcuts && alpha == 0 ? 0 : $0.storedEnergy(at: alpha) }
                              ?? 0.5 * hardening * alpha * alpha,
                          dissipation: (yieldStress ?? 0) * alpha)
        if let newThermal {
            response.thermal = newThermal
            response.hardeningEnergy = newThermal.storedWork
            response.dissipation = newThermal.heatWork
        }
        return response
    }
}
