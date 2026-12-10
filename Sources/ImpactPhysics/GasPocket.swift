import Foundation
import simd

/// A sealed gas pocket: one hole of an outline body treated as a closed cavity full of ideal gas.
///
/// What is modelled (all in 2D plane strain, per metre of depth):
///  - The gas is ideal, uniform and adiabatic: p V^γ stays constant while the walls move, so squeezing the
///    pocket raises its pressure and temperature exactly as the ideal-gas law says.
///  - The gas pushes on the cavity wall with (p - outside air) on every wall node, through the real solver.
///  - Optional "simplified release": once triggered, a stored energy (J/kg times the fill mass) is added over
///    a set time. A share goes into the gas (raising p and T), the rest is booked as heat passed to the
///    surrounding material. No reaction chemistry, no shock fronts, no gas flow.
///    The fill can name an energetic row of the materials sheet (`fill`), so the energy per kilogram and density are that
///    material's own sheet values, and `fillFraction` says how much of the pocket it fills. Gas made per kilogram and the
///    gas share are typical values per fill (`PocketFill`), not from the sheet.
///  - While the walls move the gas follows its adiabat, so it warms when squeezed and cools as it expands.
///
///  - Gas in cracks: fully opened crack faces joined to the pocket wall (through other opened faces) become part of
///    the gas space. Each such crack slot adds its area to the gas volume and the gas pushes its two faces apart with
///    (p - outside air), so pressure helps drive a crack before it breaks through. Forces are the exact derivative of
///    the volume, so the ledger stays closed. (`crackLoading`, on by default.)
///  - Breach (venting): when a continuous chain of fully opened crack faces joins the pocket wall to any other
///    surface of the body, the pocket is "breached". The experimental opening model tracks material sides.
///    A source-free pocket can discharge through one cleared, stationary straight outlet. Unsupported
///    boundaries stop the step. The default "timed" rule: the gas energy above the
///    outside level shrinks by exp(-dt / ventTime) (a labelled guess, 20 µs).
///  - Uniform-gas check: the reading reports how fast the pocket changes compared with the time sound needs to cross
///    it. Above 0.5 the app shows a note: real pressure would not be uniform; treat the pocket pressure as an average.
///
/// What is not modelled: gas flow or waves inside the pocket or the crack, flow along the crack (the gap is treated
/// as a short nozzle), parallel crack paths adding up, outside air flowing back in, heat flow from the gas into the
/// walls, real-gas effects.
/// Off by default: a part without `gasPocket` (or with `enabled: false`) runs bit-identically to before.
public struct GasPocket: Codable, Equatable, Sendable {
    /// Check-only (`ImpactCheck --breakup-audit part=replay`): when set, every uniform pocket's pressure (absolute, Pa) is
    /// forced to this function of time after each step, whatever the wall does, and the timed vent is skipped. The energy
    /// needed to hold that pressure is booked as released energy, so the energy books still close. Always nil in the app.
    package nonisolated(unsafe) static var prescribedPressure: ((Double) -> Double)? = nil

    public enum Trigger: String, Codable, Sendable {
        /// Start the release at `triggerValue` seconds.
        case time
        /// Start the release when the equivalent stress in any element touching the pocket wall first reaches
        /// `triggerValue` pascals (an impact or squeeze "sets it off").
        case wallStress
        /// Start the release when the gas in the pocket, or the hottest element touching its wall (for bodies that
        /// track temperature), first reaches `triggerValue` kelvin. Compression heats the gas, so squeezing a pocket
        /// hard enough sets it off ("heat"). With a named fill the default is the sheet's decomposition temperature.
        case temperature
        /// Start the release when the pressure in any element touching the pocket wall first reaches `triggerValue`
        /// pascals, squeezing (a "hard hit"). The value is a labelled typical for the fill, not a measured sensitivity.
        case shock
        /// Start the release once another charge has gone off within `triggerValue` metres (centre to centre) and the
        /// signal, travelling at `neighborSignalSpeed`, has had time to cross the gap. A distance rule, not a shock-wave model.
        case neighbor
    }

    /// Simplified energy release into the pocket. Illustrative cause, real energy accounting.
    public struct Release: Codable, Equatable, Sendable {
        /// Typical placeholder for stored energy per kilogram of fill, J/kg. Not a measured value for any
        /// material: replace from the materials sheet.
        public static let typicalEnergyPerKilogram = 1.0e6
        public static let typicalFillDensity = 1000.0
        /// Typical placeholder for gas made per kilogram of fill, mol/kg. Without it a small pocket of air
        /// would reach absurd temperatures. Not a measured value.
        public static let typicalGasPerKilogram = 30.0
        /// How fast one charge going off reaches its neighbours (m/s). Typical of the few km/s a shock runs through solids and
        /// fast charges; illustrative and unchecked.
        public static let neighborSignalSpeed = 3000.0
        /// Default reach of the "nearby charge" trigger (m).
        public static let defaultNeighborRange = 0.05

        public var trigger: Trigger = .time
        public var triggerValue = 0.0
        /// Which energetic material from the materials sheet fills the pocket (its id, e.g. "tnt", "thermite"), or nil.
        /// When set, the fill's energy per kilogram and density come from the sheet, and its gas made per kilogram and
        /// gas share from `PocketFill.typical` (labelled typical values), unless the scene gives them explicitly.
        public var fill: String?
        /// Share of the pocket's starting area packed with fill (0-1]; the rest is air. 1 = fully packed.
        public var fillFraction = 1.0
        /// Stored energy of the fill, J/kg. Defaults to the typical placeholder.
        public var energyPerKilogram: Double = typicalEnergyPerKilogram
        /// Density of the fill (kg/m³); fill mass is this times the pocket's starting area, per metre of depth.
        public var fillDensity: Double = typicalFillDensity
        /// Gas made per kilogram of fill (mol/kg), added at the same steady rate as the energy.
        public var gasPerKilogram: Double = typicalGasPerKilogram
        /// Share of the released energy that goes into the gas; the rest is heat for the surrounding material.
        public var gasShare = 0.3
        /// Time over which the energy is released at a steady rate (s). Keeps it gentle: no shock front.
        public var duration = 20e-6

        public init() {}

        /// A release for the sheet's energetic row `id` (the editor's "Fill" choice): that row's energy and density, the
        /// fill's typical gas numbers, the trigger's default value, and `fillFraction` of the pocket packed. nil for an unknown id.
        public init?(fill id: String, trigger: Trigger = .time, fillFraction: Double = 0.05) {
            guard let known = PocketFill(id: id) else { return nil }
            self.init()
            fill = id
            self.fillFraction = fillFraction
            if let e = known.energyPerKilogram { energyPerKilogram = e }
            if let d = known.density { fillDensity = d }
            gasPerKilogram = known.gasPerKilogram
            gasShare = known.gasShare
            if let burn = known.burnTime { duration = burn }
            setTrigger(trigger)
        }

        /// Change what sets the release off and move the value to that trigger's default (time: at the start;
        /// stress: 150 MPa, as in the granite example; heat and hard hit: the fill's own typical value).
        public mutating func setTrigger(_ next: Trigger) {
            trigger = next
            triggerValue = Self.typicalTriggerValue(next, fill: fill) ?? (next == .wallStress ? 1.5e8 : 0)
        }

        private enum CodingKeys: String, CodingKey { case trigger, triggerValue, fill, fillFraction, energyPerKilogram, fillDensity, gasPerKilogram, gasShare, duration }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            trigger = try c.decodeIfPresent(Trigger.self, forKey: .trigger) ?? trigger
            let givenTrigger = try c.decodeIfPresent(Double.self, forKey: .triggerValue)
            fill = try c.decodeIfPresent(String.self, forKey: .fill)
            fillFraction = try c.decodeIfPresent(Double.self, forKey: .fillFraction) ?? fillFraction
            // A named fill sets the defaults; explicit keys below still win.
            if let fill, let typical = PocketFill(id: fill) {
                if let e = typical.energyPerKilogram { energyPerKilogram = e }
                if let d = typical.density { fillDensity = d }
                gasPerKilogram = typical.gasPerKilogram
                gasShare = typical.gasShare
                if let burn = typical.burnTime { duration = burn }   // categories carry their own burn time; sheet rows keep the old default
            }
            triggerValue = givenTrigger ?? Self.typicalTriggerValue(trigger, fill: fill) ?? triggerValue
            energyPerKilogram = try c.decodeIfPresent(Double.self, forKey: .energyPerKilogram) ?? energyPerKilogram
            fillDensity = try c.decodeIfPresent(Double.self, forKey: .fillDensity) ?? fillDensity
            gasPerKilogram = try c.decodeIfPresent(Double.self, forKey: .gasPerKilogram) ?? gasPerKilogram
            gasShare = try c.decodeIfPresent(Double.self, forKey: .gasShare) ?? gasShare
            duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? duration
        }

        /// The trigger value used when a scene or the editor gives none: the fill's decomposition temperature (sheet) or
        /// its typical shock sensitivity for the heat and hard-hit triggers, else nil (time and stress keep their own default).
        public static func typicalTriggerValue(_ trigger: Trigger, fill: String?) -> Double? {
            switch trigger {
            case .temperature: return fill.flatMap { PocketFill(id: $0)?.ignitionTemperature } ?? PocketFill.defaultIgnitionTemperature
            case .shock: return fill.flatMap { PocketFill(id: $0)?.shockPressure } ?? PocketFill.defaultShockPressure
            case .neighbor: return defaultNeighborRange
            case .time, .wallStress: return nil
            }
        }

        /// What sets the release off, in plain words, for the readout, e.g. "heat: gas or wall reaches 190 °C".
        public var triggerDescription: String {
            switch trigger {
            case .time: return triggerValue <= 0 ? "at the start" : String(format: "after %.3g ms", triggerValue * 1e3)
            case .wallStress: return String(format: "when wall stress reaches %.3g MPa", triggerValue / 1e6)
            case .temperature: return String(format: "when the gas or wall reaches %.0f °C (%@)", triggerValue - 273.15, thresholdSource)
            case .shock: return String(format: "when wall pressure reaches %.2g GPa (%@)", triggerValue / 1e9, thresholdSource)
            case .neighbor: return String(format: "when a cavity fill within %.3g cm goes off (signal %.0f m/s, typical)", triggerValue * 100, Self.neighborSignalSpeed)
            }
        }

        /// Where the heat or hard-hit threshold comes from, for labels.
        public var thresholdSource: String {
            guard let fill, let record = PocketFill(id: fill) else { return "typical placeholder" }
            switch trigger {
            case .temperature:
                if record.record.decompositionTemp == triggerValue { return record.isCategory ? "category preset, unchecked" : "materials sheet decomposition temperature" }
                return triggerValue == PocketFill.defaultIgnitionTemperature || triggerValue == record.ignitionTemperature ? "category preset, unchecked" : "custom (edited)"
            case .shock:
                return triggerValue == record.shockPressure ? "category preset, unchecked" : "custom (edited)"
            case .neighbor: return "typical, unchecked"
            case .time, .wallStress: return "custom (edited)"
            }
        }

        /// Where the energy per kilogram comes from, in plain words, for the readout and notes.
        public var energySource: String {
            if let fill, let record = PocketFill(id: fill) {
                if let e = record.energyPerKilogram, e == energyPerKilogram, record.isCategory { return "category preset, unchecked" }
                if let e = record.energyPerKilogram, e == energyPerKilogram { return "materials sheet (\(record.record.status.lowercased()))" }
                return "custom (edited)"
            }
            return energyPerKilogram == Self.typicalEnergyPerKilogram ? "typical placeholder" : "custom (edited)"
        }

        /// One line for the readout, e.g. "Fast charge, cast type, 4.18 MJ/kg (materials sheet), 5% of the pocket".
        public var fillDescription: String {
            let name = fill.flatMap { PocketFill(id: $0)?.displayName } ?? "Unnamed fill"
            var text = String(format: "%@, %.2f MJ/kg (%@)", name, energyPerKilogram / 1e6, energySource)
            if fillFraction < 1 { text += String(format: ", %.1f%% of the pocket", 100 * fillFraction) }
            return text
        }

        package var isValid: Bool {
            (fill.map { PocketFill(id: $0) != nil } ?? true) && fillFraction > 0 && fillFraction <= 1
                && triggerValue >= 0 && triggerValue.isFinite && (0...1e9).contains(energyPerKilogram)
                && (0...30000).contains(fillDensity) && (0...1000).contains(gasPerKilogram) && (0...1).contains(gasShare) && (1e-7...1).contains(duration)
        }
    }

    public static let ambientPressure = 101_325.0
    public static let gasConstant = 8.314_462_618

    public var enabled = true
    /// Which hole of the outline holds the gas (0 = first).
    public var hole = 0
    /// Starting absolute gas pressure, Pa.
    public var pressure = ambientPressure
    /// Starting gas temperature, K.
    public var temperature = 293.15
    /// Ratio of specific heats; 1.4 is air.
    public var gamma = 1.4
    /// Absolute pressure of the air outside the body, Pa. The wall feels the difference.
    public var outsidePressure = ambientPressure
    public var release: Release?
    /// Time scale for the pressure to fall to the outside level once a crack breaks through the wall, s.
    /// A labelled GUESS (20 µs): a real escape rate depends on the size of the opening and the gas.
    public static let typicalVentTime = 20e-6
    public var ventTime = typicalVentTime

    public enum VentModel: String, Codable, Sendable {
        /// Experimental material-wall ownership and orifice discharge through a verified stationary outlet.
        /// Unsupported torn boundaries stop at the last accepted state.
        case opening
        /// Pressure falls to outside air over `ventTime` (a labelled guess). Default: runs every example cleanly.
        case timed
    }
    public var ventModel: VentModel = .timed
    /// Discharge coefficient of the crack gap: 0.6 is the textbook value for a sharp-edged orifice. A ragged crack
    /// differs; TYPICAL, not measured for cracks.
    public static let typicalDischargeCoefficient = 0.6
    public var dischargeCoefficient = typicalDischargeCoefficient
    /// Molar mass of the gas, kg/mol (0.029 is air; hot products of a fill are typically 0.024-0.030). Only the escape
    /// rate and the sound speed use it.
    public var molarMass = 0.029
    /// Let the gas push on opened crack faces joined to the pocket, while the pocket is still sealed. OFF by default:
    /// in the full suite (2026-12-06) it multiplied cracking in the granite block (250 pieces instead of 43) and made the
    /// steel tank's crack faces collapse at breakthrough. Experimental until that feedback is understood.
    public var crackLoading = false
    /// EXPERIMENTAL second gas model: solve the pocket gas and the outside air as real 2D gas flow on a grid (waves,
    /// a different pressure on each piece of wall, gas finding its own way out through a torn wall). nil (the default) keeps
    /// the lumped model above, bit-identically. See GasFlowModel.swift.
    public var flow: GasFlow?
    /// Historical threshold retained for API compatibility.
    public static let wideOpenShare = 0.1

    public init() {}

    private enum CodingKeys: String, CodingKey { case enabled, hole, pressure, temperature, gamma, outsidePressure, release, ventTime, ventModel, dischargeCoefficient, molarMass, crackLoading, flow }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        hole = try c.decodeIfPresent(Int.self, forKey: .hole) ?? hole
        pressure = try c.decodeIfPresent(Double.self, forKey: .pressure) ?? pressure
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature) ?? temperature
        gamma = try c.decodeIfPresent(Double.self, forKey: .gamma) ?? gamma
        outsidePressure = try c.decodeIfPresent(Double.self, forKey: .outsidePressure) ?? outsidePressure
        release = try c.decodeIfPresent(Release.self, forKey: .release)
        ventTime = try c.decodeIfPresent(Double.self, forKey: .ventTime) ?? ventTime
        ventModel = try c.decodeIfPresent(VentModel.self, forKey: .ventModel) ?? ventModel
        dischargeCoefficient = try c.decodeIfPresent(Double.self, forKey: .dischargeCoefficient) ?? dischargeCoefficient
        molarMass = try c.decodeIfPresent(Double.self, forKey: .molarMass) ?? molarMass
        crackLoading = try c.decodeIfPresent(Bool.self, forKey: .crackLoading) ?? crackLoading
        flow = try c.decodeIfPresent(GasFlow.self, forKey: .flow)
    }

    var isValid: Bool {
        hole >= 0 && (1...1e10).contains(pressure) && (1...10_000).contains(temperature)
            && (1.01...1.7).contains(gamma) && (0...1e8).contains(outsidePressure) && (release?.isValid ?? true)
            && (1e-8...1).contains(ventTime) && (0.05...1).contains(dischargeCoefficient) && (0.002...0.3).contains(molarMass)
            && (flow?.isValid ?? true)
    }
}

extension GasPocket {
    /// Pressure decay toward the outside air over `time` (the timed vent, and the wide-open crack vent), at fixed volume.
    /// The gas left inside expands isentropically as the rest leaves, so at fixed volume p ∝ n^γ: the amount left is
    /// n (p'/p)^(1/γ) and the energy left U (n'/n)^γ. (Before 2026-12-06 the amount was worked out from the new energy
    /// and the old amount, which made the reported amount RISE as gas left; pressure and wall forces were not affected.)
    package static func decayStep(internalEnergy: Double, amount: Double, volume: Double, dt: Double, time: Double,
                                  settings: GasPocket) -> (internalEnergy: Double, amount: Double) {
        let ambient = settings.outsidePressure * volume / (settings.gamma - 1)
        guard !time.isNaN else { return (internalEnergy, amount) }
        let next = ambient + (internalEnergy - ambient) * exp(-dt / time)
        guard next > 0 else { return (0, 0) }  // emptied into vacuum (exp underflow)
        // Below outside pressure the vessel is open, so outside air flows IN until pressures match. It arrives with
        // room-temperature enthalpy cp·T: each joule gained brings 1/(cp·293.15 K) mol (filling a rigid tank).
        if next > internalEnergy {
            return (next, amount + (next - internalEnergy) / (settings.gamma * gasConstant / (settings.gamma - 1) * 293.15))
        }
        guard internalEnergy > 0 else { return (next, amount) }
        return (next, amount * pow(next / internalEnergy, 1 / settings.gamma))
    }

    /// One step of gas escaping through a gap `width` wide (per metre of depth) by the orifice formula: choked (sonic)
    /// flow while outside/inside pressure is below (2/(γ+1))^(γ/(γ-1)), subsonic above. The gas left inside expands
    /// isentropically at fixed volume (U and p scale as (n'/n)^γ), never below the outside pressure (no inflow).
    package static func ventStep(internalEnergy: Double, amount: Double, volume: Double, width: Double, dt: Double,
                                 settings: GasPocket) -> (internalEnergy: Double, amount: Double, molesPerSecond: Double) {
        let g = settings.gamma
        let p = (g - 1) * internalEnergy / volume
        let outside = settings.outsidePressure
        guard width > 0, p > outside, amount > 0 else { return (internalEnergy, amount, 0) }
        let temperature = internalEnergy / (amount * gasConstant / (g - 1))
        let ratio = outside / p
        let critical = pow(2 / (g + 1), g / (g - 1))
        let psi = ratio <= critical
            ? g.squareRoot() * pow(2 / (g + 1), (g + 1) / (2 * (g - 1)))
            : (2 * g / (g - 1) * (pow(ratio, 2 / g) - pow(ratio, (g + 1) / g))).squareRoot()
        let molesPerSecond = settings.dischargeCoefficient * width * p * psi / (settings.molarMass * gasConstant * temperature).squareRoot()
        let keep = max(1 - molesPerSecond * dt / amount, pow(ratio, 1 / g))
        return (internalEnergy * pow(keep, g), amount * keep, molesPerSecond)
    }
}

/// An energetic fill for a gas pocket: the materials-sheet row plus the two numbers the sheet does not give.
///
/// From the sheet (snapshot 2026-12-05, loaded as given): energy released per kilogram and density.
/// TYPICAL, NOT IN THE SHEET, UNCHECKED (recalled handbook-level values, rounded; to be sourced): gas made per kilogram
/// and the share of the energy that ends up in the gas rather than as heat passed to the walls. The gas share also stands
/// in for what an ideal gas with γ = 1.4 cannot hold (real hot products have a lower γ and dissociate): with share 0.6
/// the products of a high-energy fill come out near 3000-4000 K, the right order for such gases.
/// Thermite makes almost no gas (its products are molten iron and alumina), so nearly all of its energy is heat.
public struct PocketFill: Sendable {
    public let record: EnergeticRecord
    public let gasPerKilogram: Double
    public let gasShare: Double
    /// Typical time to burn through (s) for the plain categories; nil for the older sheet rows (they keep the 20 µs default).
    /// Used by the cavity fill's timed release. A consumed charge (a body made of the fill) uses `frontSpeed` instead.
    public let burnTime: Double?
    /// How fast the burning front moves through a consumed charge (m/s), for the plain categories; nil for the older sheet
    /// rows (they fall back to `typicalFrontSpeed`). Its own setting: it does not depend on the burn time or the charge size.
    public let frontSpeed: Double?

    /// True when this fill's front sweeps straight across a charge ("fast high-pressure pulse"); else it burns inward
    /// from every exposed edge. Fast means a burn time of 0.1 ms or less, as in J6.
    public var sweepsAcross: Bool { (burnTime ?? 2e-5) <= 1e-4 }
    /// The front speed a consumed charge of this fill uses (m/s): `frontSpeed`, else the fast or slow category's value.
    public var typicalFrontSpeed: Double {
        frontSpeed ?? (sweepsAcross ? Self.categoryTable["fast-charge"]!.front : Self.categoryTable["slow-propellant"]!.front)
    }

    /// True for the five plain categories, false for the older sheet rows kept so saved scenes still load.
    public var isCategory: Bool { Self.categoryTable[record.id] != nil }

    public var energyPerKilogram: Double? { record.energyReleased.map { $0 * 1e6 } }
    public var density: Double? { record.density }

    /// The neutral name shown in the app (Joseph, 2026-12-08: no product or weapon names on screen). The sheet row and its
    /// source stay underneath (`record`), and the checks and the Credits area still name the sheet rows.
    public var displayName: String { isCategory ? record.name : (Self.neutralNames[record.id] ?? "Energetic fill") }
    static let neutralNames: [String: String] = [
        "tnt": "Fast charge, cast type", "c4": "Fast charge, moldable type", "comp-b": "Fast charge, mixed type",
        "nitrocellulose-propellant": "Slow-burn propellant", "thermite": "Thermite-type mix", "li-ion-pack": "Battery pack",
    ]

    /// Starting guesses for the heat and hard-hit triggers when a fill names no number of its own.
    public static let defaultIgnitionTemperature = 600.0
    public static let defaultShockPressure = 2e9
    /// Temperature (K) at which this fill sets itself off: the sheet's decomposition temperature when it has one
    /// (loaded as given), else a typical value (thermite ignites well above 1000 K; unchecked).
    public var ignitionTemperature: Double { record.decompositionTemp ?? Self.typicalIgnition[record.id] ?? Self.defaultIgnitionTemperature }
    /// Pressure (Pa) at which a hard hit sets this fill off. TYPICAL, NOT IN THE SHEET, UNCHECKED, rounded: of the order of
    /// the few-GPa shock pressures that start cast and pressed explosives, lower for a propellant that burns when crushed,
    /// lower still for a cell pack crushed into an internal short, high for thermite. Illustrative sensitivity, not a
    /// measured initiation threshold (real initiation depends on shock duration and hot spots, which this does not model).
    public var shockPressure: Double { Self.typicalShock[record.id] ?? Self.defaultShockPressure }
    static let typicalIgnition: [String: Double] = ["thermite": 1300, "thermite-type": 1300]
    static let typicalShock: [String: Double] = [
        "tnt": 5e9, "c4": 3e9, "comp-b": 3e9, "nitrocellulose-propellant": 1e9, "thermite": 5e9, "li-ion-pack": 3e8,
        "fast-charge": 3e9, "slow-propellant": 1e9, "thermite-type": 5e9, "battery-pack": 3e8, "gas-generator": 2e9,
    ]

    /// The five plain categories shown in the editor (Joseph, 2026-12-08: general categories with a few knobs, not named
    /// compounds). Each row: density kg/m³, energy MJ/kg, decomposition/ignition K (nil: use the typical table), gas mol/kg,
    /// gas share, burn time s, front speed m/s. ROUNDED, TYPICAL, UNCHECKED: the first four are rounded from the project
    /// materials sheet (public handbook figures, not re-sourced against Wikipedia or a textbook); the gas generator is an
    /// order-of-magnitude guess (azide-type airbag fuels make a lot of gas and store little energy). The knobs stay editable.
    ///
    /// Front speed (J7):
    /// - Fast high-pressure pulse: 4,000 m/s, a LARGE CHARGE's speed. Checked 2026-12-10 against V. Bohanek,
    ///   B. Štimac Tumara, C. H. Y. Serene and M. Sućeska, "Shock Initiation and Propagation of Detonation in ANFO",
    ///   Energies 16 (2023) 1744, https://doi.org/10.3390/en16041744 (open access, CC BY), a civilian mining-engineering
    ///   study of a commercial rock-blasting agent at 0.8 g/cm³:
    ///     * ideal (calculated, no size limit) speed 4.78 to 4.94 km/s (introduction; Table 1, D = 4.78 km/s);
    ///     * measured steady speed (Table 2) 2.85 km/s at 104 mm diameter, 3.15 at 119 mm, 3.68 at 154 mm;
    ///     * calculated steady speed (Table 2) 4.01 to 4.59 km/s at 250 mm and 4.56 to 4.85 at 1000 mm.
    ///   So 4,000 m/s sits between the widest measured charge and the ideal value: it stands for a charge about a
    ///   quarter of a metre or more across. Real small charges run slower: the paper's speed falls steeply as the charge
    ///   gets narrower, and at 71 mm the calculated front had still not reached a steady speed after 550 mm of travel
    ///   (the paper cites a failure diameter of about 63 to 75 mm, below which it does not sustain a front at all). This
    ///   model keeps one speed whatever the charge's size, so a centimetre-sized charge here sweeps faster than a real one
    ///   would. The older note (roughly 3,000 to 6,000 m/s in mining texts such as Persson, Holmberg and Lee, "Rock
    ///   Blasting and Explosives Engineering", CRC Press 1994) was from memory and is not re-checked.
    /// - The four slower fills: ILLUSTRATIVE, SPED UP. Real surface burn rates of gas-making fills are of the order of
    ///   millimetres to a few centimetres per second and rise with pressure (general combustion texts; not checked here).
    ///   At real speed a centimetre-sized charge would take seconds to burn, far beyond what a run can step through, so
    ///   these are set so a charge about a centimetre across burns in about the category's burn time.
    static let categoryTable: [String: (record: EnergeticRecord, gas: Double, share: Double, burn: Double, front: Double)] = {
        func row(_ id: String, _ name: String, _ density: Double, _ energy: Double, _ ignition: Double?, _ gas: Double, _ share: Double,
                 _ burn: Double, _ front: Double) -> (record: EnergeticRecord, gas: Double, share: Double, burn: Double, front: Double) {
            (EnergeticRecord(id: id, name: name, density: density, energyReleased: energy, specificHeat: nil, meltingPoint: nil,
                             decompositionTemp: ignition, thermalConductivity: nil, status: "Typical (category)",
                             sourceNote: "Typical for the category, rounded; not re-sourced. Edit the knobs to suit."), gas, share, burn, front)
        }
        let rows = [
            row("fast-charge", "Fast high-pressure pulse", 1650, 4.5, 470, 33, 0.6, 2e-5, 4000),
            row("slow-propellant", "Sustained gas push", 1600, 4.0, 443, 38, 0.6, 5e-4, 10),
            row("thermite-type", "High-heat, low-gas fill", 2500, 4.0, nil, 0.5, 0.05, 1e-3, 5),
            row("battery-pack", "Thermal-runaway cell pack", 2200, 1.5, 413, 4, 0.2, 2e-3, 2.5),
            row("gas-generator", "Rapid gas inflator", 1800, 1.0, 573, 20, 0.8, 2e-3, 2.5),
        ]
        return Dictionary(uniqueKeysWithValues: rows.map { ($0.record.id, $0) })
    }()
    /// The category ids in display order.
    public static let categoryIDs = ["fast-charge", "slow-propellant", "thermite-type", "battery-pack", "gas-generator"]
    public static var categories: [PocketFill] { categoryIDs.compactMap { PocketFill(id: $0) } }

    /// Typical gas made per kilogram (mol/kg) and gas share, by sheet id. Unchecked typical values.
    static let typical: [String: (gas: Double, share: Double)] = [
        "tnt": (30, 0.6),                        // products about 0.7 m³/kg at normal conditions
        "c4": (38, 0.6),                         // RDX-based, about 0.85 m³/kg
        "comp-b": (35, 0.6),
        "nitrocellulose-propellant": (38, 0.6),  // smokeless powder, about 0.85-0.9 m³/kg
        "thermite": (0.5, 0.05),                 // nearly gasless; a little metal vapour
        "li-ion-pack": (4, 0.2),                 // vent gas during thermal runaway; most energy stays as heat
    ]

    public init?(id: String) {
        if let c = Self.categoryTable[id] {
            record = c.record; gasPerKilogram = c.gas; gasShare = c.share; burnTime = c.burn; frontSpeed = c.front
            return
        }
        guard let record = MaterialProfile.energeticData.first(where: { $0.id == id }) else { return nil }
        self.record = record
        burnTime = nil
        frontSpeed = nil
        let t = Self.typical[id] ?? (GasPocket.Release.typicalGasPerKilogram, 0.3)
        gasPerKilogram = t.gas
        gasShare = t.share
    }

    public static var all: [PocketFill] { MaterialProfile.energeticData.compactMap { PocketFill(id: $0.id) } }
}

/// What the pocket is doing at the current time.
public struct GasPocketReading: Sendable {
    public let part: Int
    /// Gas volume per metre of depth (m³/m, which is the cavity area in m²).
    public let volume: Double
    /// Absolute gas pressure, Pa.
    public let pressure: Double
    public let temperature: Double
    /// Amount of gas, mol per metre of depth.
    public let amount: Double
    public let startVolume, startPressure: Double
    public let gamma: Double
    /// Energy released so far (J/m), how much went into the gas, and how much went to the surroundings as heat.
    public let released, releasedToGas, releasedAsHeat: Double
    /// When the release started, or nil if it has not.
    public let releaseStart: Double?
    /// When a crack first broke through the wall, or nil while the pocket is sealed.
    public let breachTime: Double?
    /// Gas energy carried out through the breach so far (J/m). Negative would mean outside air drawn in.
    public let vented: Double
    /// Pressure at the moment of breach, Pa (nil while sealed).
    public let breachPressure: Double?
    /// Gas volume held in opened crack slots joined to the pocket (m²), included in `volume`.
    public let crackVolume: Double
    /// Width of the verified outlet section, m (nil while sealed or with the timed rule).
    public let ventWidth: Double?
    /// Largest ratio so far of (time sound needs to cross the pocket) to (time over which the pocket changes).
    /// Above about 0.5 a single uniform pressure is a rough average.
    public let peakNonUniformity: Double
    /// Flow model only (else defaults): true for the 2D gas flow model, the spread of pressure across the pocket gas
    /// ((highest - lowest) / mean), the grid size and any notes on it (e.g. cells too coarse for the wall).
    public var isFlowModel = false
    public var pressureSpread = 0.0
    public var gridCells = 0
    public var cellSize = 0.0
    public var flowNotes: [String] = []
    /// Gas flow model only: when the original pocket wall first tore open at a corner (nil while whole).
    public var wallTornTime: Double? = nil
    public var isNonUniform: Bool { peakNonUniformity > 0.5 }
    /// Pressure an ideal adiabatic gas would have at this volume with nothing released: p0 (V0/V)^γ.
    /// Only meaningful before any release.
    public var adiabaticPressure: Double { startPressure * pow(startVolume / volume, gamma) }
}

/// Runtime state of one pocket inside `AssemblySimulation`.
struct GasPocketState: Sendable {
    let part: Int
    let settings: GasPocket
    /// Wall nodes in loop order.
    let loop: [Int]
    /// Allocated only for the experimental opening model, carried with each trial pocket.
    var boundary: PocketBoundary?
    var boundaryFailure: String?
    /// +1 or -1 so that `sign * signedArea` is the positive cavity area.
    let sign: Double
    /// Elements that touch the wall, for the wall-stress trigger.
    let wallElements: [Int]
    let startAmount: Double
    var amount: Double
    let startVolume: Double
    let fillEnergy: Double
    let fillGas: Double
    var volume: Double
    var internalEnergy: Double
    var released = 0.0
    var releasedToGas = 0.0
    var releaseStart: Double?
    /// Breach bookkeeping. `originalCorners[3e + k]` is the starting-mesh node at corner k of element e (node ids of
    /// the starting mesh survive crack splits); `wallNodes` and `otherNodes` are the starting-mesh nodes on the pocket
    /// wall and on every other surface of the body.
    let originalCorners: [Int]
    let wallNodes: Set<Int>
    let otherNodes: Set<Int>
    var breachTime: Double?
    var breachPressure: Double?
    var vented = 0.0
    /// True once the gas has fully escaped (or the wall loop stopped making sense after breach): no more force.
    var spent = false
    var checkedFailedFaces = 0
    /// Opened crack faces joined to the pocket wall (current node ids), refreshed when the number of opened faces grows.
    var slots: [OpenCrackFace] = []
    /// Element-corner keys of the joined faces (stable while node ids change as cracks split nodes).
    var slotKeys: Set<SIMD2<Int>> = []
    var slotFaceCount = 0
    var crackVolume = 0.0
    var ventWidth: Double?
    var peakNonUniformity = 0.0
    /// Largest distance across the pocket at the start (m), for the sound-crossing time.
    let span: Double
    /// Longest wall-loop edge at the start (m). After a breach, a loop edge many times this long means the wall has
    /// flown apart and the loop no longer encloses the gas (see `wallFlewApart`).
    let loopEdge: Double

    var cv: Double { GasPocket.gasConstant / (settings.gamma - 1) }
    var temperature: Double { internalEnergy / (amount * cv) }
    var pressure: Double { (settings.gamma - 1) * internalEnergy / volume }
    /// Ledger entry: gas internal energy plus work done against the outside air, U + p_out V (J/m).
    var storedEnergy: Double { spent ? 0 : internalEnergy + settings.outsidePressure * volume }

    init(part: Int, settings: GasPocket, mesh: Mesh, reference hole: [Point], position: [Point]) throws {
        self.part = part
        self.settings = settings
        guard let loop = Self.wallLoop(mesh: mesh, hole: hole) else {
            throw AssemblyError.outline("gas pocket", "its hole wall could not be found in the mesh.")
        }
        self.loop = loop
        let area = settings.ventModel == .opening ? PocketBoundary.signedArea(loop, mesh.reference) : Self.signedArea(loop, mesh.reference)
        sign = area < 0 ? -1 : 1
        if settings.ventModel == .opening {
            boundary = try PocketBoundary(loop: loop, mesh: mesh, orientation: sign)
            try boundary?.validate(loop, position: position)
        }
        let nodes = Set(loop)
        wallElements = mesh.elements.indices.filter { e in
            let t = mesh.elements[e]
            return nodes.contains(t.a) || nodes.contains(t.b) || nodes.contains(t.c)
        }
        let volume = sign * (settings.ventModel == .opening ? PocketBoundary.signedArea(loop, position) : Self.signedArea(loop, position))
        self.volume = volume
        startVolume = volume
        amount = settings.pressure * volume / (GasPocket.gasConstant * settings.temperature)
        startAmount = amount
        fillGas = settings.release.map { $0.gasPerKilogram * $0.fillDensity * $0.fillFraction * volume } ?? 0
        internalEnergy = settings.pressure * volume / (settings.gamma - 1)
        fillEnergy = settings.release.map { $0.energyPerKilogram * $0.fillDensity * $0.fillFraction * volume } ?? 0
        originalCorners = mesh.elements.flatMap { [$0.a, $0.b, $0.c] }
        var span = 0.0
        for i in loop.indices { for j in loop.indices where j > i { span = max(span, simd_distance(position[loop[i]], position[loop[j]])) } }
        self.span = span
        var longest = 0.0
        for k in loop.indices { longest = max(longest, simd_distance(position[loop[k]], position[loop[(k + 1) % loop.count]])) }
        loopEdge = longest
        wallNodes = nodes
        otherNodes = Set(mesh.boundary.flatMap { [$0.a, $0.b] }).subtracting(nodes)
    }

    /// Mark the pocket breached if fully opened crack faces (given as element-corner pairs) form a continuous chain
    /// from the pocket wall to any other surface. Returns true on the step the breach is found.
    mutating func checkBreach(failedFaces: [Edge], time: Double) -> Bool {
        guard breachTime == nil, failedFaces.count > checkedFailedFaces else { return false }
        checkedFailedFaces = failedFaces.count
        let chain = failedFaces.map { (originalCorners[$0.a], originalCorners[$0.b]) }
        guard GasPocket.chainJoins(chain, from: wallNodes, to: otherNodes) else { return false }
        breachTime = time
        breachPressure = pressure
        return true
    }

    static func signedArea(_ loop: [Int], _ x: [Point]) -> Double {
        var sum = 0.0
        for k in loop.indices {
            let a = x[loop[k]], b = x[loop[(k + 1) % loop.count]]
            sum += a.x * b.y - b.x * a.y
        }
        return 0.5 * sum
    }

    /// The closed boundary loop of the mesh whose centroid lies closest to the hole polygon's centroid.
    static func wallLoop(mesh: Mesh, hole: [Point]) -> [Int]? {
        var next: [Int: Int] = [:]
        for edge in mesh.boundary { next[edge.a] = edge.b }
        var seen = Set<Int>()
        var loops: [[Int]] = []
        for start in next.keys.sorted() where !seen.contains(start) {
            var loop: [Int] = []
            var node = start
            while !seen.contains(node), let following = next[node] {
                seen.insert(node)
                loop.append(node)
                node = following
            }
            if node == start, loop.count >= 3 { loops.append(loop) }
        }
        guard !hole.isEmpty else { return nil }
        // Score each loop by how far its centroid is from the hole's and how different its area is, so the outer
        // boundary never wins just because it shares the hole's centroid.
        let target = hole.reduce(Point.zero, +) / Double(hole.count)
        var holeArea = 0.0
        for k in hole.indices { let a = hole[k], b = hole[(k + 1) % hole.count]; holeArea += 0.5 * (a.x * b.y - b.x * a.y) }
        let holeSize = abs(holeArea).squareRoot()
        func score(_ loop: [Int]) -> Double {
            simd_distance(centroid(loop, mesh.reference), target)
                + abs(abs(signedArea(loop, mesh.reference)) - abs(holeArea)).squareRoot()
        }
        guard let best = loops.min(by: { score($0) < score($1) }), score(best) < 0.5 * holeSize else { return nil }
        return best
    }

    private static func centroid(_ loop: [Int], _ x: [Point]) -> Point {
        loop.reduce(Point.zero) { $0 + x[$1] } / Double(loop.count)
    }

    /// Release energy (J/m) delivered during [t, t + dt].
    func releaseDuring(_ t: Double, _ dt: Double) -> Double {
        guard let release = settings.release, let start = releaseStart else { return 0 }
        let overlap = min(t + dt, start + release.duration) - max(t, start)
        return overlap > 0 ? fillEnergy * overlap / release.duration : 0
    }

    /// Signed area of the slot between the two faces of an opened crack (left.a, left.b, right.b, right.a).
    static func slotArea(_ f: OpenCrackFace, _ x: [Point]) -> Double {
        let p = [x[f.left.a], x[f.left.b], x[f.right.b], x[f.right.a]]
        var sum = 0.0
        for k in 0..<4 { let a = p[k], b = p[(k + 1) % 4]; sum += a.x * b.y - b.x * a.y }
        return 0.5 * sum
    }

    /// Opened faces whose starting-mesh nodes join the pocket wall through other opened faces.
    mutating func refreshSlots(_ open: [OpenCrackFace]) {
        // Gas in cracks only while sealed: after breakthrough the crack is the escape path, and fragments moving apart
        // would make the "slot" between their faces meaningless.
        guard settings.crackLoading, breachTime == nil else { slots = []; slotKeys = []; return }
        defer { slots = slotKeys.isEmpty ? [] : open.filter { slotKeys.contains(SIMD2($0.corners.a, $0.corners.b)) } }
        guard open.count != slotFaceCount else { return }
        slotFaceCount = open.count
        var parent: [Int: Int] = [:]
        func root(_ x: Int) -> Int {
            var r = x
            while let p = parent[r], p != r { r = p }
            return r
        }
        for f in open {
            let a = root(originalCorners[f.corners.a]), b = root(originalCorners[f.corners.b])
            if parent[a] == nil { parent[a] = a }
            if parent[b] == nil { parent[b] = b }
            if a != b { parent[a] = b }
        }
        var wallRoots = Set<Int>()
        for node in wallNodes where parent[node] != nil { wallRoots.insert(root(node)) }
        slotKeys = Set(open.filter { wallRoots.contains(root(originalCorners[$0.corners.a])) }.map { SIMD2($0.corners.a, $0.corners.b) })
    }

    func totalVolume(_ position: [Point]) -> (cavity: Double, cracks: Double) {
        let area = boundary.map { PocketBoundary.signedArea($0.nodes, position) } ?? Self.signedArea(loop, position)
        let cavity = sign * area
        let cracks = slots.reduce(0.0) { $0 + abs(Self.slotArea($1, position)) }
        return (cavity, cracks)
    }

    /// An emptied pocket (no gas left) has no temperature; use 1 K so the sound-crossing time stays finite.
    var soundSpeed: Double {
        let t = temperature.isFinite ? max(temperature, 1) : 1
        return (settings.gamma * GasPocket.gasConstant * t / settings.molarMass).squareRoot()
    }

    /// Move the gas to the new wall positions (exact adiabat), add any released energy, let gas escape after a breach,
    /// and add the wall and crack-face forces (p - p_out) dV/dx to `force`.
    mutating func advance(position: [Point], openFaces: [OpenCrackFace] = [], time: Double, dt: Double, force: inout [Point]) -> Bool {
        if spent { return true }
        let joinedBefore = slotKeys
        refreshSlots(openFaces)
        if boundary != nil && !slots.isEmpty {
            boundaryFailure = "connected crack slots do not define a verified closed wall"
            return false
        }
        let parts = totalVolume(position)
        let newVolume = parts.cavity + parts.cracks
        guard parts.cavity > 0, newVolume.isFinite else {
            if boundary != nil { return false }
            // After a breach the wall may fly apart and the loop stop enclosing anything: the gas is gone.
            if breachTime != nil { vent(all: true); return true }
            return false
        }
        // Slots that just joined are a free expansion (the gas does no work filling them): add their area first, so
        // only wall and face motion goes through the adiabat.
        if slotKeys.count > joinedBefore.count {
            volume += slots.filter { !joinedBefore.contains(SIMD2($0.corners.a, $0.corners.b)) }
                .reduce(0.0) { $0 + abs(Self.slotArea($1, position)) }
        }
        internalEnergy *= pow(volume / newVolume, settings.gamma - 1)
        volume = newVolume
        crackVolume = parts.cracks
        let crossing = span / soundSpeed
        let delivered = releaseDuring(time, dt)
        if delivered > 0 {
            let share = settings.release?.gasShare ?? 0
            released += delivered
            releasedToGas += share * delivered
            internalEnergy += share * delivered
            if fillEnergy > 0 { amount += fillGas * delivered / fillEnergy }
            if let duration = settings.release?.duration { peakNonUniformity = max(peakNonUniformity, crossing / duration) }
        }
        if let target = GasPocket.prescribedPressure.map({ $0(time + dt) }) {
            let energy = target * volume / (settings.gamma - 1)
            released += energy - internalEnergy
            releasedToGas += energy - internalEnergy
            internalEnergy = energy
        } else if let start = breachPressure {
            let outside = settings.outsidePressure
            switch settings.ventModel {
            case .timed:
                let step = GasPocket.decayStep(internalEnergy: internalEnergy, amount: amount, volume: volume,
                                               dt: dt, time: settings.ventTime, settings: settings)
                vented += internalEnergy - step.internalEnergy
                internalEnergy = step.internalEnergy
                amount = step.amount
                peakNonUniformity = max(peakNonUniformity, crossing / settings.ventTime)
            case .opening:
                guard let outlet = boundary?.outlet else { return false }
                let width = simd_distance(position[outlet.a], position[outlet.b])
                ventWidth = width
                let step = GasPocket.ventStep(internalEnergy: internalEnergy, amount: amount, volume: volume, width: width,
                                              dt: dt, settings: settings)
                guard step.amount > 0, step.amount.isFinite, step.internalEnergy > 0, step.internalEnergy.isFinite else {
                    boundaryFailure = "Experimental gas discharge exhausted the reservoir in one step."
                    return false
                }
                vented += internalEnergy - step.internalEnergy
                internalEnergy = step.internalEnergy
                amount = step.amount
                if step.molesPerSecond > 0 { peakNonUniformity = max(peakNonUniformity, crossing * step.molesPerSecond / amount) }
            }
            let drive = max(abs(start - outside), 1)
            if settings.ventModel == .timed, abs(pressure - outside) < 1e-3 * drive, releaseDuring(time + dt, dt) == 0 {
                vent(all: true)
                return true
            }
        }
        // After a breach the torn wall pieces fly apart, but the loop still joins their nodes: the shoelace force is
        // gauge x the chord between each node's loop neighbours, so it grows with the distance the pieces have flown.
        // On a thin torn piece it can reach thousands of m/s (tank at 1.0 mm with the 600 us ramp, 2026-12-07). Once a
        // loop edge is far beyond its starting length the loop encloses nothing real: the gas is gone, as in the
        // branch above (remaining energy is booked as vented, so the energy books stay closed).
        if breachTime != nil, boundary == nil, wallFlewApart(position) {
            vent(all: true)
            return true
        }
        applyForces(position: position, to: &force)
        return internalEnergy.isFinite
    }

    /// True when some wall-loop edge is more than `Self.flownApartFactor` times its longest starting length.
    func wallFlewApart(_ position: [Point]) -> Bool {
        let limit = Self.flownApartFactor * loopEdge
        for k in loop.indices where simd_distance(position[loop[k]], position[loop[(k + 1) % loop.count]]) > limit { return true }
        return false
    }

    /// 6: about a 10 mm opening on the 1.9 mm loop edges of the pressure tank; a breached wall opening wider than
    /// that has let its gas out. A judgement value, not from a paper.
    static let flownApartFactor = 6.0

    /// Book everything still stored as vented and stop the pocket (no more wall force).
    mutating func vent(all: Bool) {
        vented += storedEnergy
        spent = true
    }

    /// Check-only: the wall load for a gauge pressure of 1 Pa on the pocket wall loop at `position`: loop nodes, wall
    /// length (perimeter, m), enclosed area (m²), Σ|nodal force| and |Σ nodal force| (N per metre of depth). For the
    /// exact area-derivative load, Σ|F| equals the perimeter for a convex loop and the net force is zero, whatever the mesh.
    func loadAudit(position: [Point]) -> (nodes: Int, perimeter: Double, area: Double, forceSum: Double, net: Double) {
        let n = loop.count
        var perimeter = 0.0, sum = 0.0, net = Point.zero
        for k in 0..<n {
            let before = position[loop[(k + n - 1) % n]], after = position[loop[(k + 1) % n]]
            perimeter += simd_distance(position[loop[k]], after)
            let f = sign * 0.5 * Point(after.y - before.y, before.x - after.x)
            sum += simd_length(f); net += f
        }
        return (n, perimeter, abs(Self.signedArea(loop, position)), sum, simd_length(net))
    }

    func applyForces(position: [Point], to force: inout [Point]) {
        if spent { return }
        let gauge = pressure - settings.outsidePressure
        let load = gauge * sign * 0.5
        if let boundary {
            for side in boundary.materialSides {
                let d = position[side.b] - position[side.a]
                let nodal = load * Point(d.y, -d.x)
                force[side.a] += nodal
                force[side.b] += nodal
            }
            return
        }
        let n = loop.count
        for k in 0..<n {
            let before = position[loop[(k + n - 1) % n]], after = position[loop[(k + 1) % n]]
            force[loop[k]] += load * Point(after.y - before.y, before.x - after.x)
        }
        // Crack slots: force = gauge pressure x derivative of |slot area|.
        for f in slots {
            let nodes = [f.left.a, f.left.b, f.right.b, f.right.a]
            let s = Self.slotArea(f, position) < 0 ? -1.0 : 1.0
            for k in 0..<4 {
                let before = position[nodes[(k + 3) % 4]], after = position[nodes[(k + 1) % 4]]
                force[nodes[k]] += gauge * s * 0.5 * Point(after.y - before.y, before.x - after.x)
            }
        }
    }

    func reading(time: Double) -> GasPocketReading {
        GasPocketReading(part: part, volume: volume, pressure: spent ? settings.outsidePressure : pressure, temperature: temperature, amount: amount,
                         startVolume: startVolume, startPressure: settings.pressure, gamma: settings.gamma,
                         released: released, releasedToGas: releasedToGas, releasedAsHeat: released - releasedToGas,
                         releaseStart: releaseStart, breachTime: breachTime, vented: vented, breachPressure: breachPressure,
                         crackVolume: crackVolume, ventWidth: ventWidth, peakNonUniformity: peakNonUniformity)
    }
}

extension GasPocket {
    /// True when the node pairs (starting-mesh nodes at the two ends of each fully opened crack face) form a continuous
    /// chain from a node in `from` (the pocket wall) to a node in `to` (any other surface). Every node a face touches is
    /// marked, the root of each union included: before 2026-12-07 the timed vent left the root unmarked, so a chain whose
    /// last union ended on the outside (or on the wall) was missed until some later face happened to join it again
    /// (outside review; PR 136 had fixed only the opening vent).
    package static func chainJoins(_ pairs: [(Int, Int)], from: Set<Int>, to: Set<Int>) -> Bool {
        var parent: [Int: Int] = [:]
        func root(_ x: Int) -> Int {
            var r = x
            while let p = parent[r], p != r { r = p }
            var y = x
            while let p = parent[y], p != r { parent[y] = r; y = p }
            return r
        }
        for (u, v) in pairs {
            let a = root(u), b = root(v)
            parent[b] = b
            if a != b { parent[a] = b }
        }
        var fromRoots = Set<Int>()
        for node in from where parent[node] != nil { fromRoots.insert(root(node)) }
        guard !fromRoots.isEmpty else { return false }
        for node in to where parent[node] != nil && fromRoots.contains(root(node)) { return true }
        return false
    }
}
