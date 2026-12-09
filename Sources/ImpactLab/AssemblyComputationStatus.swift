import Darwin
import ImpactPhysics
import SwiftUI

struct AssemblyProcessSample: Sendable {
    let time: Double
    let cpu: Double?
    let resident, peakResident: UInt64?

    init() {
        time = ProcessInfo.processInfo.systemUptime
        var usage = rusage()
        if getrusage(RUSAGE_SELF, &usage) == 0 {
            cpu = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
                + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
            peakResident = UInt64(usage.ru_maxrss)
        } else {
            cpu = nil
            peakResident = nil
        }
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        resident = result == KERN_SUCCESS ? info.resident_size : nil
    }

    func utilization(since earlier: Self) -> Double? {
        guard let cpu, let previous = earlier.cpu, time > earlier.time else { return nil }
        return 100 * (cpu - previous) / (time - earlier.time)
    }
}

struct AssemblyComputation: Sendable {
    enum State: String, Sendable {
        case calculating = "Calculating"
        case paused = "Calculation paused"
        case completed = "Calculation complete"
        case failed = "Calculation stopped"
    }

    let state: State
    let time, duration, dt, elapsed: Double
    let work: AssemblyWork
    let elements, frames: Int
    let solverBytes, replayBytes: Int
    let process: AssemblyProcessSample
    let cpuUtilization: Double?

    var fraction: Double { state == .completed ? 1 : min(1, time / duration) }
}

struct AssemblyComputationStatus: View {
    let experiment: AssemblyExperiment
    @State private var details = false

    var body: some View {
        if let run = experiment.computation {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(run.state.rawValue).fontWeight(.semibold)
                    if experiment.solving {
                        ProgressView(value: run.fraction)
                            .accessibilityLabel("Calculation progress")
                            .accessibilityValue(run.fraction.formatted(.percent.precision(.fractionLength(1))))
                            .frame(minWidth: 40, maxWidth: 180)
                        Text(run.fraction.formatted(.percent.precision(.fractionLength(1))))
                    }
                    Text("\(replayTime(run.time)) / \(replayTime(run.duration))")
                    Spacer(minLength: 4)
                    if experiment.solving {
                        Button(experiment.cancelling ? "Cancelling…" : "Cancel Calculation") {
                            experiment.cancelCalculation()
                        }.disabled(experiment.cancelling)
                    }
                    Button("Compute Details", systemImage: "gauge.with.dots.needle.33percent") { details = true }
                        .labelStyle(.iconOnly)
                        .popover(isPresented: $details) { breakdown(run) }
                }
                Text("\(run.work.steps.formatted()) steps · \(run.elapsed, specifier: "%.2f") s elapsed · CPU \(cpu(run)) · RAM \(memory(run.process.resident))")
                    .foregroundStyle(.secondary)
                if !experiment.solving, let why = endReason(run) {
                    Text(why).foregroundStyle(run.state == .failed ? assemblyAmber : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if experiment.solving {
                    Toggle("Watch the run while it calculates", isOn: Binding(get: { experiment.livePreview },
                                                                             set: { experiment.livePreview = $0 }))
                        .toggleStyle(.checkbox)
                        .hoverHelp("Shows the newest calculated picture about twice a second, so you do not have to cancel to look. It is the same calculation, only displayed: switching it off does not change what is recorded or how fast it runs.")
                    if experiment.livePreview, experiment.liveFrame != nil {
                        Text("Live picture from the calculation so far (updates about twice a second; the full replay and the timeline appear when it ends).")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if experiment.solving, let remaining = experiment.remainingWallTime(run) {
                    Text("Time left: \(RunCostEstimate.range(remaining, spread: 1.5)), judged from the last few seconds. It moves as the run goes, and touching or cracking bodies slow it down.\(experiment.simulation.timestep.cause == .material ? "" : " Step size is limited by \(experiment.simulation.timestep.cause.rawValue).")")
                        .foregroundStyle(remaining > RuntimeWarnings.thresholds.long ? assemblyAmber : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .monospacedDigit()
            .font(.caption)
            .controlSize(.small)
        }
    }

    /// Why the calculation is not running: the run reached the length that was set, it hit a problem, or it was stopped.
    private func endReason(_ run: AssemblyComputation) -> String? {
        switch run.state {
        case .completed:
            return "Ended because the run length you set (\(replayTime(run.duration))) was reached. If what you wanted to see had not happened yet, make Run length longer in Simulation settings and calculate again."
        case .failed:
            let why = experiment.simulation.failure.map { " " + $0 } ?? ""
            return "Stopped early at \(replayTime(run.time)) of \(replayTime(run.duration)) because the calculation hit a problem.\(why)"
        case .paused:
            return "Stopped at \(replayTime(run.time)) of \(replayTime(run.duration)) before the run length was reached (cancelled or paused). The replay covers what was calculated."
        case .calculating:
            return nil
        }
    }

    private func wallPerStep(_ microseconds: Double) -> String {
        microseconds >= 1000 ? String(format: "%.3g ms", microseconds / 1000) : String(format: "%.1f µs", microseconds)
    }

    private func cpu(_ run: AssemblyComputation) -> String {
        guard let value = run.cpuUtilization else { return "—" }
        return String(format: "%.0f%%", value)
    }

    private func memory(_ bytes: UInt64?) -> String {
        guard let bytes else { return "—" }
        return String(format: "%.1f MiB", Double(bytes) / 1_048_576)
    }

    private func breakdown(_ run: AssemblyComputation) -> some View {
        let preparation = run.work.parallelSteps > 0
            ? [("Position and FEM updates · 2 CPU lanes", run.work.parallelPreparation)]
            : [("Position update", run.work.drift), ("Element update and force assembly", run.work.fem)]
        let stages = preparation + [
            ("Fracture and topology", run.work.fracture + run.work.rebuild),
            ("Contact search and forces", run.work.contact + run.work.selfContact),
            ("Links, velocity update and acceptance", run.work.integration + run.work.gas + run.work.heat
                + run.work.energy + run.work.commit),
            ("Trace and replay recording", run.work.output)
        ]
        return VStack(alignment: .leading, spacing: 9) {
            Text("Calculation details").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 5) {
                GridRow { Text("Triangles"); Text(run.elements.formatted()) }
                GridRow { Text("Time step (simulated time per step)"); Text(TimestepDiagnosis.format(run.dt)) }
                GridRow(alignment: .top) {
                    Text("Step size limited by")
                    Text("\(experiment.simulation.timestep.cause.rawValue), in \(experiment.simulation.timestep.bodyName)")
                        .fixedSize(horizontal: false, vertical: true)
                }
                GridRow {
                    Text("Computing time per step, whole run so far")
                    if run.work.steps > 0 { Text(wallPerStep(run.elapsed * 1e6 / Double(run.work.steps))) } else { Text("—") }
                }
                GridRow {
                    Text("Computing time per step, last 5 s")
                    if let recent = experiment.recentMicrosecondsPerStep(run) { Text(wallPerStep(recent)) } else { Text("—") }
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                GridRow { Text("Where the computing time went (total so far, all steps)").foregroundStyle(.secondary).gridCellColumns(2) }
                ForEach(stages, id: \.0) { label, time in
                    GridRow(alignment: .top) {
                        Text(label).fixedSize(horizontal: false, vertical: true)
                        Text("\(Double(time) / 1e9, specifier: "%.3f") s")
                    }
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                GridRow { Text("Process peak resident memory"); Text(memory(run.process.peakResident)) }
                GridRow { Text("Solver state payload"); Text(memory(UInt64(run.solverBytes))) }
                GridRow {
                    Text("Replay payload · \(run.frames.formatted()) frames")
                    Text(memory(UInt64(run.replayBytes)))
                }
            }.monospacedDigit()
            Text("CPU is the app process average over the latest measurement interval. 100% is one fully used logical core. RAM is current process resident memory. Payloads count solver state and replay fields. Shared mesh data, allocator overhead and contact workspaces are included only in process RAM.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption).padding(14).frame(width: 430)
    }
}

/// Joseph's approved defaults (Google Doc section 23): show an estimate above 30 s,
/// ask for confirmation above 2 minutes, give an explicit long-run warning above 10 minutes.
enum RuntimeWarnings {
    static let showKey = "runtimeWarnings.showEstimateSeconds"
    static let confirmKey = "runtimeWarnings.confirmSeconds"
    static let longKey = "runtimeWarnings.longRunSeconds"
    static let rateKey = "runtimeWarnings.measuredRate"
    static let defaultShow = 30.0
    static let defaultConfirm = 120.0
    static let defaultLong = 600.0

    static var thresholds: (show: Double, confirm: Double, long: Double) {
        let d = UserDefaults.standard
        return (d.object(forKey: showKey) as? Double ?? defaultShow,
                d.object(forKey: confirmKey) as? Double ?? defaultConfirm,
                d.object(forKey: longKey) as? Double ?? defaultLong)
    }

    /// Element-weight updates per second measured on this Mac, smoothed over completed runs.
    static var measuredRate: Double? {
        let value = UserDefaults.standard.double(forKey: rateKey)
        return value > 0 ? value : nil
    }

    static func record(rate: Double) {
        guard rate.isFinite, rate > 1e5, rate < 1e10 else { return }
        let next = measuredRate.map { 0.5 * $0 + 0.5 * rate } ?? rate
        UserDefaults.standard.set(next, forKey: rateKey)
    }
}
