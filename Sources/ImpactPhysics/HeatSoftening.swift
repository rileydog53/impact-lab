import Foundation

/// Heating plan stage H3 (copper, steel, 6061 aluminium): heat softening plus rate hardening, applied as ONE multiplier on the
/// shipped stress table. The table is the room-temperature curve at the reference strain rate, so with the
/// switch off (no `HeatSoftening` on the model) nothing here runs and every result is unchanged to the bit.
///
///     factor = (1 − T*^m) × max(1, 1 + C ln(rate / referenceRate))      T* = (T − T0) / (Tm − T0), clamped to 0…1
///
/// The form is Johnson and Cook 1983; copper constants are repeated by Banerjee 2005 (T0 = 294 K, Tm = 1356 K).
/// Past melting a small strength floor stays (the run never stops); the element is flagged "past melting".
package struct HeatSoftening: Equatable, Sendable {
    package let referenceTemperature: Double   // T0, K
    package let meltingTemperature: Double     // Tm of the fit, K (Johnson-Cook used 1356 K for copper)
    package let exponent: Double               // m
    package let rateConstant: Double           // C
    /// Strain rate (1/s) at which the shipped table applies. A GUESS: the tables carry no rate; 1/s is the
    /// usual quasi-static reference. Changing it only changes how much faster loading strengthens the metal.
    package let referenceRate: Double
    /// Where the Library says melting starts (K); at or above it an element is flagged "past melting".
    package let libraryMelting: Double
    package let density: Double                // reference density, kg/m³
    package let specificHeat: Double           // J/(kg·K)
    /// Share of the table stress that always remains (guess, 3%), so a melted element is weak but the run goes on.
    package let strengthFloor: Double
    /// Ductile tearing criterion (damage from plastic strain), or nil: then no damage is counted, to the bit.
    package var ductile: DuctileDamage? = nil
    /// Taylor-Quinney heat share: the part of each step's plastic work that turns into heat; the rest stays in the
    /// metal as stored (cold-work) energy. From the Library (usually the assumed 0.9).
    package var heatShare = MaterialHeat.assumedHeatFraction.number ?? 0.9

    /// Homologous temperature T* of the fit, clamped to 0…1.
    package func homologous(_ temperature: Double) -> Double {
        min(1, max(0, (temperature - referenceTemperature) / (meltingTemperature - referenceTemperature)))
    }

    /// The same law with a ductile tearing criterion added (nil leaves it unchanged).
    package func tearing(_ damage: DuctileDamage?) -> HeatSoftening {
        var copy = self
        copy.ductile = damage
        return copy
    }

    /// Check-only A/B switch: true uses the previous step's plastic strain rate for rate hardening (the rule before
    /// 2026-12-09), false (the app) solves for this step's own rate. See J2Model.update.
    package nonisolated(unsafe) static var laggedRate = false

    package static let defaultReferenceRate = 1.0
    package static let defaultFloor = 0.03

    /// Strength multiplier at a temperature (K) and equivalent plastic strain rate (1/s).
    package func factor(temperature: Double, rate: Double) -> Double {
        let span = meltingTemperature - referenceTemperature
        let ratio = min(1, max(0, (temperature - referenceTemperature) / span))
        let thermal = 1 - pow(ratio, exponent)
        let rateTerm = rate > 0 ? max(1, 1 + rateConstant * log(rate / referenceRate)) : 1
        return max(strengthFloor, thermal * rateTerm)
    }

    package func isPastMelting(_ temperature: Double) -> Bool { temperature >= libraryMelting }
}

/// Per-element temperature state (only allocated when heat softening is on).
package struct ThermalPoint: Equatable, Sendable {
    package var temperature: Double
    /// Equivalent plastic strain rate of the previous step, 1/s (the rate used is lagged by one step).
    package var rate = 0.0
    /// Plastic strain rate (1/s) of the last step that flowed, kept through elastic steps: the rate hardening an
    /// element must exceed to flow again (see J2Model.update). 0 until it first flows.
    package var plasticRate = 0.0
    /// Strength multiplier used in the last step.
    package var factor = 1.0
    /// Equivalent stress at the end of the previous step (Pa), used for the work of the next step.
    package var stress = 0.0
    /// Plastic work kept in the metal (hardening) and turned into heat, per reference volume, J/m³.
    package var storedWork = 0.0
    package var heatWork = 0.0
    /// Ductile damage (0 = sound, 1 = torn), counted only when the law has a tearing criterion.
    package var damage = 0.0
    /// Damage softening (Dec 2026, `DuctileDamage` "Softening"): opening of the crack band after onset (plastic strain
    /// past D = 1 times the element size, m), the equivalent stress at onset (Pa), the stiffness loss w used in the last
    /// step (0 = sound, `DuctileDamage.maximumSoftening` = torn), the elastic energy the element would hold with no
    /// loss (J/m³, used to book what a rise in w releases), and the work of tearing done in the band: plastic work after
    /// onset plus the released elastic energy (J/m³). All stay 0 until damage reaches 1.
    package var tearStretch = 0.0
    package var onsetStress = 0.0
    package var softening = 0.0
    package var intactEnergy = 0.0
    package var tearWork = 0.0
    /// Stress triaxiality of the last step (mean / equivalent stress), kept only while nonlocal damage is on.
    package var triaxiality = 0.0
    package init(temperature: Double) { self.temperature = temperature }
    /// What the crack machinery reads as "torn" (≥ 1 opens faces): with damage softening on, a band element counts as
    /// torn once it has lost its strength; with it off (check A/B only), as soon as damage reaches 1, as before.
    package var tearMeasure: Double {
        DuctileDamage.softeningOff ? damage : (softening >= DuctileDamage.maximumSoftening ? 1 : 0)
    }
}

extension HeatSoftening {
    /// The law for a material, or nil when heat softening has no effect on it yet (every metal that bends has one).
    package static func law(for material: Material) -> HeatSoftening? {
        guard let profile = MaterialProfile.libraryProfile(for: material.provenance), let heat = profile.heat,
              let fit = heat.softening, fit.isEnabled, let cp = heat.specificHeat.number,
              let melting = heat.melting.number, material.density > 0 else { return nil }
        var law = HeatSoftening(referenceTemperature: fit.referenceTemperature, meltingTemperature: fit.meltingTemperature,
                                exponent: fit.exponent, rateConstant: fit.rateConstant, referenceRate: fit.referenceRate ?? defaultReferenceRate,
                                libraryMelting: melting, density: material.density, specificHeat: cp, strengthFloor: defaultFloor)
        if let share = heat.heatFraction.number, (0...1).contains(share) { law.heatShare = share }
        return law
    }

    /// True when the Library has heat-softening constants for this material but they are not switched on yet.
    package static func isNotYetEnabled(_ material: Material) -> Bool {
        guard let fit = MaterialProfile.libraryProfile(for: material.provenance)?.heat?.softening else { return true }
        return !fit.isEnabled
    }
}

extension HeatSoftening {
    /// Check-only: a law with every constant given (one-element tests in ImpactCheck --heat-audit).
    package static func check(referenceTemperature: Double, meltingTemperature: Double, exponent: Double, rateConstant: Double,
                              referenceRate: Double, libraryMelting: Double, density: Double, specificHeat: Double,
                              strengthFloor: Double, heatShare: Double) -> HeatSoftening {
        var law = HeatSoftening(referenceTemperature: referenceTemperature, meltingTemperature: meltingTemperature, exponent: exponent,
                                rateConstant: rateConstant, referenceRate: referenceRate, libraryMelting: libraryMelting,
                                density: density, specificHeat: specificHeat, strengthFloor: strengthFloor)
        law.heatShare = heatShare
        return law
    }
}
