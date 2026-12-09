import Foundation
import ImpactPhysics

/// Plain-words timing for a cavity fill's reaction (IL-09, Joseph 2026-12-09): the delay, the burn time and the run
/// length in ONE unit, whether the reaction falls inside the run, and (after a run) when it actually started.
/// Every number comes from the scene's own settings or the run's own result; nothing here is calculated physics.
enum ReactionTiming {
    /// Microseconds for runs under a millisecond-scale reaction, milliseconds for longer runs; one unit for all values.
    static func unit(forRunLength seconds: Double) -> (name: String, scale: Double) {
        seconds < 5e-3 ? ("µs", 1e6) : ("ms", 1e3)
    }

    static func text(_ seconds: Double, in unit: (name: String, scale: Double)) -> String {
        String(format: "%.3g %@", seconds * unit.scale, unit.name)
    }

    /// Before the run: what the settings say about when the reaction can happen.
    static func plan(_ release: GasPocket.Release, runLength: Double) -> (text: String, warning: Bool) {
        let unit = unit(forRunLength: runLength)
        let run = text(runLength, in: unit)
        let burn = text(release.duration, in: unit)
        guard release.trigger == .time else {
            return ("Starts when its condition is met, so the start time is not known before the run. Burns over \(burn). Run length \(run). The result says whether and when it went off.", false)
        }
        let start = release.triggerValue
        let end = start + release.duration
        let startText = text(start, in: unit), endText = text(end, in: unit)
        if start >= runLength {
            return ("Starts at \(startText), but the run is only \(run) long, so it will NOT go off. Lengthen the run or shorten the delay.", true)
        }
        if end > runLength {
            return ("Starts at \(startText) and burns until \(endText), but the run stops at \(run), so only part of it happens.", true)
        }
        return ("Starts at \(startText), burns until \(endText); the run is \(run) long, so the whole reaction falls inside it.", false)
    }

    /// After the run: whether and when the reaction actually started.
    static func outcome(started: Double?, runLength: Double) -> String {
        let unit = unit(forRunLength: runLength)
        guard let started else { return "never went off during the \(text(runLength, in: unit)) run" }
        return "started at \(text(started, in: unit)) of a \(text(runLength, in: unit)) run"
    }
}
