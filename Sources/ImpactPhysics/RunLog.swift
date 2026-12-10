import Foundation

/// Permanent run history (Joseph, 2026-12-09): one line per run in a plain file he owns, so that when it is time to
/// speed things up we read what every run cost instead of rerunning tests to find out.
///
/// The file is JSON lines (one JSON object per line, readable in any text editor) at
/// ~/Documents/Impact Lab/Run history/run-log.jsonl, with a plain-text summary next to it. Local only: nothing is sent
/// anywhere. Runs that were cancelled or stopped early are logged too.
///
/// Reporting only. The log reads the timers the run already keeps (`AssemblyWork`) and the scene's settings after the
/// run is over; nothing here is read by the solver, so results are unchanged. A failure to write is ignored.
///
/// What is measured and what is not: wall-clock seconds per phase come from the solver's own step timers. "slowest
/// step" is one accepted step from its start to its commit (it does not include drawing or saving). The phases are
/// exclusive, so they add up to the run's computing time, apart from a little loop overhead.
public struct RunLogRecord: Codable, Sendable, Equatable {
    public var format = "impactlab-run-log/1"
    /// Who started the run: "app" (Joseph's own run in the app), "impactcheck-run" or "impactcheck-profile".
    public var source: String
    public var scene: String
    public var startedUTC: String
    public var build: String
    public var mesh: String
    public var bodies: Int
    public var triangles: Int
    public var dtSeconds: Double
    public var simulatedSeconds: Double
    public var durationSeconds: Double
    public var wallSeconds: Double
    public var steps: Int
    /// "finished", "cancelled", "energy-stop", "stopped" (another solver stop) or "timeout".
    public var ending: String
    public var endingDetail: String?
    /// Some of: "cracking", "heating", "tearing", "gas-pocket", "gas-flow", "charges".
    public var physics: [String]
    /// Wall seconds per phase (this run, or this stretch of it if it was resumed).
    public var phases: [String: Double]
    /// The phase with the most wall time.
    public var rateLimiting: String
    public var slowestStepMilliseconds: Double
    public var slowestStepAtSimulatedSeconds: Double
    public var cpuCount: Int
    public var os: String
    /// True for a calculation that continued an earlier one (phases and steps count only the new stretch).
    public var resumed: Bool
}

public enum RunLog {
    public static let phaseNames = ["forces", "contact", "fracture", "gas", "heating", "integration", "checks", "drawing_saving"]

    /// The log file, or nil when logging is off. `IMPACT_LAB_RUN_LOG=off` turns it off; `IMPACT_LAB_RUN_LOG=/path/file.jsonl`
    /// moves it. Headless tools (ImpactCheck) log only on a person's own machine: on CI runners they stay silent
    /// unless the variable names a file.
    public static func location(forTool: Bool = false) -> URL? {
        let environment = ProcessInfo.processInfo.environment
        if let setting = environment["IMPACT_LAB_RUN_LOG"], !setting.isEmpty {
            return setting.lowercased() == "off" ? nil : URL(fileURLWithPath: setting)
        }
        if forTool && (environment["GITHUB_ACTIONS"] != nil || environment["CI"] != nil) { return nil }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/Impact Lab/Run history/run-log.jsonl")
    }

    public static func summaryLocation(for log: URL) -> URL {
        log.deletingLastPathComponent().appendingPathComponent("run-log-summary.txt")
    }

    /// Wall seconds per phase from the solver's timers, minus an earlier reading when the run is a resumed one.
    package static func phases(_ work: AssemblyWork, since: AssemblyWork?) -> [String: Double] {
        func sec(_ now: UInt64, _ before: UInt64) -> Double { Double(now - min(now, before)) * 1e-9 }
        let b = since ?? AssemblyWork()
        return [
            "forces": sec(work.drift + work.fem + work.reduction + work.parallelPreparation,
                          b.drift + b.fem + b.reduction + b.parallelPreparation),
            "contact": sec(work.contact + work.selfContact, b.contact + b.selfContact),
            "fracture": sec(work.fracture + work.rebuild, b.fracture + b.rebuild),
            "gas": sec(work.gas, b.gas),
            "heating": sec(work.heat, b.heat),
            "integration": sec(work.integration, b.integration),
            "checks": sec(work.energy + work.commit, b.energy + b.commit),
            "drawing_saving": sec(work.output, b.output),
        ]
    }

    /// Which settings the run had on, read from the scene.
    public static func physicsTags(_ scene: AssemblyScene, gasFlow: Bool) -> [String] {
        var tags: [String] = []
        if scene.parts.contains(where: { $0.fracture != nil }) { tags.append("cracking") }
        if scene.heatSofteningOn { tags.append("heating") }
        if scene.ductileTearingOn { tags.append("tearing") }
        let pockets = scene.parts.compactMap { $0.gasPocket }.filter(\.enabled)
        if !pockets.isEmpty { tags.append(gasFlow ? "gas-flow" : "gas-pocket") }
        if pockets.contains(where: { $0.release != nil }) { tags.append("charges") }
        return tags
    }

    /// Builds the record for a run that has just stopped. `since` is the timer reading when this stretch began
    /// (nil for a run that began here).
    package static func record(run: AssemblyRun, name: String, source: String, build: String, started: Date,
                               wall: Double, ending: String, detail: String? = nil, since: AssemblyWork? = nil,
                               stepsBefore: Int = 0) -> RunLogRecord {
        let simulation = run.simulation
        var triangles = 0
        for i in 0..<simulation.bodyCount { triangles += simulation.body(i).mesh.elements.count }
        let work = run.work ?? AssemblyWork()
        let phases = phases(work, since: since)
        let slowest = phases.max { $0.value < $1.value }
        return RunLogRecord(
            source: source, scene: name, startedUTC: ISO8601DateFormatter().string(from: started), build: build,
            mesh: simulation.scene.resolution.label, bodies: simulation.bodyCount, triangles: triangles,
            dtSeconds: simulation.dt, simulatedSeconds: simulation.time, durationSeconds: simulation.scene.duration,
            wallSeconds: wall, steps: max(0, work.steps - stepsBefore), ending: ending, endingDetail: detail,
            physics: physicsTags(simulation.scene, gasFlow: !simulation.gasGridSizes.isEmpty),
            phases: phases, rateLimiting: (slowest?.value ?? 0) > 0 ? slowest!.key : "unknown",
            slowestStepMilliseconds: Double(work.slowestStep) * 1e-6, slowestStepAtSimulatedSeconds: work.slowestStepTime,
            cpuCount: ProcessInfo.processInfo.activeProcessorCount,
            os: ProcessInfo.processInfo.operatingSystemVersionString, resumed: since != nil)
    }

    /// How a stopped run ended, from the solver's own state.
    package static func ending(of run: AssemblyRun, cancelled: Bool) -> (String, String?) {
        if let failure = run.simulation.failure {
            return (failure.lowercased().contains("energy") ? "energy-stop" : "stopped", failure)
        }
        if run.finished { return ("finished", nil) }
        return (cancelled ? "cancelled" : "stopped", nil)
    }

    /// Appends one line, then refreshes the summary next to it. Never throws: history must not disturb a run.
    @discardableResult public static func append(_ record: RunLogRecord, to file: URL) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard var line = try? encoder.encode(record) else { return false }
        line.append(0x0A)
        let directory = file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // One write() call on an O_APPEND descriptor: lines from the app and a headless run cannot interleave.
        let descriptor = open(file.path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        let written = line.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
        guard written == line.count else { return false }
        if let text = try? summary(of: records(at: file)) {
            try? text.write(to: summaryLocation(for: file), atomically: true, encoding: .utf8)
        }
        return true
    }

    /// Every readable record in the file; lines that do not parse (a half-written line) are skipped.
    public static func records(at file: URL) throws -> [RunLogRecord] {
        let text = try String(contentsOf: file, encoding: .utf8)
        let decoder = JSONDecoder()
        return text.split(separator: "\n").compactMap { try? decoder.decode(RunLogRecord.self, from: Data($0.utf8)) }
    }

    /// Plain-text summary: where wall time goes across all runs, the phase that limits each scene, the slowest single
    /// steps, and the latest runs.
    public static func summary(of records: [RunLogRecord]) -> String {
        guard !records.isEmpty else { return "No runs logged yet.\n" }
        func fmt(_ seconds: Double) -> String {
            seconds >= 3600 ? String(format: "%.1f h", seconds / 3600) : seconds >= 60 ? String(format: "%.1f min", seconds / 60) : String(format: "%.1f s", seconds)
        }
        var lines = ["Impact Lab run history: \(records.count) runs, \(fmt(records.reduce(0) { $0 + $1.wallSeconds })) of calculating.", ""]
        let endings = Dictionary(grouping: records, by: \.ending).mapValues(\.count).sorted { $0.key < $1.key }
        lines.append("How runs ended: " + endings.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        let sources = Dictionary(grouping: records, by: \.source).mapValues(\.count).sorted { $0.key < $1.key }
        lines.append("Who started them: " + sources.map { "\($0.key) \($0.value)" }.joined(separator: ", "))

        var total: [String: Double] = [:]
        for record in records { for (k, v) in record.phases { total[k, default: 0] += v } }
        let all = total.values.reduce(0, +)
        lines += ["", "Where the time goes (all runs added up, slowest first):"]
        for (name, value) in total.sorted(by: { $0.value > $1.value }) {
            let pad = String(repeating: " ", count: max(0, 15 - name.count))
            lines.append("  \(name)\(pad) \(fmt(value))  " + String(format: "%.1f%%", all > 0 ? 100 * value / all : 0))
        }

        lines += ["", "What limits each scene (phase with the most time, per scene; scenes with the most computing first):"]
        let byScene = Dictionary(grouping: records, by: \.scene)
        for (scene, runs) in byScene.sorted(by: { $0.value.reduce(0) { $0 + $1.wallSeconds } > $1.value.reduce(0) { $0 + $1.wallSeconds } }).prefix(25) {
            var sums: [String: Double] = [:]
            for run in runs { for (k, v) in run.phases { sums[k, default: 0] += v } }
            let sum = sums.values.reduce(0, +)
            let top = sums.max { $0.value < $1.value }
            let share = String(format: "%.0f%%", sum > 0 ? 100 * (top?.value ?? 0) / sum : 0)
            lines.append("  \(scene): \(runs.count) run\(runs.count == 1 ? "" : "s"), \(fmt(runs.reduce(0) { $0 + $1.wallSeconds })), mostly \(top?.key ?? "?") (\(share))")
        }

        lines += ["", "Slowest single steps:"]
        for r in records.sorted(by: { $0.slowestStepMilliseconds > $1.slowestStepMilliseconds }).prefix(5) {
            lines.append(String(format: "  %.1f ms  ", r.slowestStepMilliseconds) + "\(r.scene) at "
                         + String(format: "%.3g ms", r.slowestStepAtSimulatedSeconds * 1e3) + " of simulated time (\(r.startedUTC))")
        }

        lines += ["", "Slowest to compute (wall seconds per simulated microsecond, runs over 5 s):"]
        let paced = records.filter { $0.wallSeconds > 5 && $0.simulatedSeconds > 0 }
        for r in paced.sorted(by: { $0.wallSeconds / $0.simulatedSeconds > $1.wallSeconds / $1.simulatedSeconds }).prefix(5) {
            lines.append(String(format: "  %.3g s/µs  ", r.wallSeconds / (r.simulatedSeconds * 1e6)) + "\(r.scene) (\(r.mesh), \(r.triangles) triangles, \(r.ending))")
        }

        lines += ["", "Latest 10 runs:"]
        for r in records.suffix(10).reversed() {
            lines.append("  \(r.startedUTC)  \(r.scene)  \(fmt(r.wallSeconds))  \(r.ending)  [\(r.physics.joined(separator: ", "))]  \(r.source)")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
