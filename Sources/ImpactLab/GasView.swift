import ImpactPhysics
import SwiftUI

/// What the flowing-gas picture shows. Only offered when the run used the 2D gas model.
enum GasView: String, CaseIterable {
    case off = "Off"
    case pressure = "Gas pressure"
    case temperature = "Gas temperature"
    case density = "Gas density"

    var definition: String {
        switch self {
        case .off: "No gas picture."
        case .pressure: "How hard the gas is pushing, compared with the air outside (bright means higher than outside, blue means below it). Waves and jets show as bright fronts."
        case .temperature: "How hot the gas is, compared with room temperature. Gas cools as it expands and heats where it is squeezed. The wall is not heated by the gas, so this is the gas only."
        case .density: "How packed the gas is, compared with the air outside (bright means denser)."
        }
    }

    static let provenance = "Solver output: the 2D gas model's own state, averaged over blocks of cells to keep the replay small. Not interpolated in time."

    func value(_ g: GasFieldSnapshot, _ k: Int) -> Double {
        switch self {
        case .off, .pressure: Double(g.pressure[k])
        case .temperature: Double(g.temperature[k])
        case .density: Double(g.density[k])
        }
    }
    func ambient(_ g: GasFieldSnapshot) -> Double {
        switch self {
        case .off, .pressure: g.ambientPressure
        case .temperature: g.ambientTemperature
        case .density: g.ambientDensity
        }
    }
    func peak(_ g: GasFieldSnapshot) -> Double {
        switch self {
        case .off, .pressure: g.peakPressure
        case .temperature: g.peakTemperature
        case .density: g.peakDensity
        }
    }

    /// Plain-unit text for a reading.
    func text(_ v: Double) -> String {
        switch self {
        case .off: ""
        case .pressure: v >= 1e6 ? String(format: "%.3g MPa", v / 1e6) : String(format: "%.3g kPa", v / 1e3)
        case .temperature: String(format: "%.0f °C", v - 273.15)
        case .density: String(format: "%.3g kg/m³", v)
        }
    }

    /// Position on the scale: 0 at the outside value, 1 at the run's peak, negative (to -1) below the outside value.
    static func tone(_ v: Double, ambient a: Double, peak: Double) -> Double {
        v >= a ? (peak > a ? min(1, (v - a) / (peak - a)) : 0) : max(-1, (v - a) / max(a, 1e-9))
    }

    static func colour(tone t: Double) -> Color {
        if t >= 0 {
            let c = FieldColormap.heat.color(0.15 + 0.85 * t)
            return Color(red: c.x, green: c.y, blue: c.z).opacity(min(0.9, 1.2 * t.squareRoot()))
        }
        return Color(red: 0.34, green: 0.67, blue: 0.98).opacity(min(0.85, 1.2 * (-t).squareRoot()))
    }
}

/// Colour bar for the gas picture, measured against the outside air, up to the largest value in the whole run.
struct GasLegend: View {
    let view: GasView
    let gas: GasFieldSnapshot
    let runPeak: Double

    var body: some View {
        let stops = (0...12).map { GasView.colour(tone: Double($0) / 12).opacity(1) }
        HStack(spacing: 6) {
            Text("Gas: \(view.text(view.ambient(gas))) outside").fixedSize()
            LinearGradient(colors: stops, startPoint: .leading, endPoint: .trailing)
                .frame(width: 100, height: 8).clipShape(.capsule)
            Text("\(view.text(runPeak)) run peak").fixedSize()
        }
        .font(.caption.monospacedDigit())
        .help(view.definition + " " + GasView.provenance)
    }
}
