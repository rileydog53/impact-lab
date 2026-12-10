import Dispatch

package struct AssemblyWork: Sendable {
    package var steps = 0
    package var fem: UInt64 = 0
    package var drift: UInt64 = 0
    package var fracture: UInt64 = 0
    package var contact: UInt64 = 0
    package var integration: UInt64 = 0
    package var output: UInt64 = 0
    package var kernel = ElementKernelTiming()
    package var parallelPreparation: UInt64 = 0
    package var parallelSteps = 0
    // Finer exclusive phases (research/perf-profile). Each nanosecond is in exactly one phase.
    /// Single-thread joining of shared-node forces and energy terms after the element threads (only measured
    /// when bodies are not split across lanes; with lanes it stays inside `parallelPreparation`).
    package var reduction: UInt64 = 0
    /// Splitting nodes and rebuilding arrays when a crack opens (`fracture` is the search and the cohesive forces).
    package var rebuild: UInt64 = 0
    package var selfContact: UInt64 = 0
    package var gas: UInt64 = 0
    /// Friction work booking and contact heating. Plastic heating is part of the element loop.
    package var heat: UInt64 = 0
    /// Kinetic energy sum and the energy-books check.
    package var energy: UInt64 = 0
    package var commit: UInt64 = 0
    // Counts.
    package var triangleSteps = 0
    package var splitSteps = 0
    var last: UInt64 = 0
    /// Slowest single accepted step so far (wall nanoseconds, from the start of the step to its commit) and the
    /// simulated time it was at. Reporting only, for the run log.
    package var slowestStep: UInt64 = 0
    package var slowestStepTime = 0.0
    var stepStarted: UInt64 = 0

    package init() {}

    mutating func start() { last = Self.now; stepStarted = last }
    /// Call once per accepted step, after the commit phase has been ended.
    mutating func noteStep(at time: Double) {
        let took = last - stepStarted
        if took > slowestStep { slowestStep = took; slowestStepTime = time }
    }
    mutating func end(_ phase: WritableKeyPath<Self, UInt64>) {
        let time = Self.now
        self[keyPath: phase] += time - last
        last = time
    }

    static var now: UInt64 { DispatchTime.now().uptimeNanoseconds }
}

/// Time spent joining thread results, for the phase profile. Written only while `enabled`, which a measured run
/// sets only when bodies are stepped one after another, so one thread writes it. One profiled run at a time.
enum ElementReductionClock {
    nonisolated(unsafe) static var enabled = false
    nonisolated(unsafe) static var nanoseconds: UInt64 = 0
    static func take() -> UInt64 {
        defer { nanoseconds = 0 }
        return nanoseconds
    }
}

// The production kernel specializes with no per-element timing branches.
protocol ElementKernelClock {
    func mark() -> UInt64
    mutating func record(started: UInt64, kinematicsEnd: UInt64, constitutiveEnd: UInt64)
}

struct UnmeasuredElementKernel: ElementKernelClock {
    func mark() -> UInt64 { 0 }
    mutating func record(started: UInt64, kinematicsEnd: UInt64, constitutiveEnd: UInt64) {}
}

package struct ElementKernelTiming: Sendable, ElementKernelClock {
    package var kinematics: UInt64 = 0
    package var constitutive: UInt64 = 0
    package var scatter: UInt64 = 0
    package var elements = 0

    func mark() -> UInt64 { AssemblyWork.now }

    mutating func record(started: UInt64, kinematicsEnd: UInt64, constitutiveEnd: UInt64) {
        let end = mark()
        kinematics += kinematicsEnd - started
        constitutive += constitutiveEnd - kinematicsEnd
        scatter += end - constitutiveEnd
        elements += 1
    }
}

package struct AssemblyStatePayload: Sendable {
    package var elasticElements = 0
    package var plasticElements = 0
    package var tractionElements = 0
    package var bytes = 0
}

extension BodyStep {
    var statePayload: AssemblyStatePayload {
        let n = body.position.count
        let elements = strain.count
        let stored = history?.current.count ?? 0
        let plastic = history?.plasticCount ?? 0
        let traction = trialPiola.count
        // Nominal live/trial numerical buffer payload before sharing or capacity,
        // excluding immutable mesh data, contact/topology and retained replay.
        let bytes = 8 * n * MemoryLayout<Point>.stride
            + 2 * elements * MemoryLayout<Double>.stride
            + 2 * stored * MemoryLayout<J2History>.stride
            + traction * MemoryLayout<ElementPiola>.stride
        return AssemblyStatePayload(elasticElements: elements - plastic, plasticElements: plastic,
                                    tractionElements: traction, bytes: bytes)
    }
}
